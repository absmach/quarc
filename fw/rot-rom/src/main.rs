// SPDX-License-Identifier: Apache-2.0
//! Immutable-ROM evaluation image. The integration must freeze all inputs
//! for one attempt and isolate the response aperture from mutable software.
#![no_std]
#![no_main]

use core::{arch::global_asm, panic::PanicInfo, ptr::write_volatile};
use ed25519_dalek::{Signature, VerifyingKey};
use sha2::{Digest, Sha256};

#[cfg(feature = "handoff")]
global_asm!(include_str!("handoff.S"));

#[cfg(not(feature = "handoff"))]
global_asm!(
    ".section .entry,\"ax\"",
    ".global _start",
    "_start:",
    "li sp,0x20004000",
    "call boot",
    "1: j 1b",
);

const RESPONSE: *mut u32 = 0x40000000 as *mut u32;
const DOMAIN: &[u8] = b"Quarc RoT example v1\0";
// Fixed example target with a single executable window and entry at its base.
const TARGET: u32 = 1;

#[repr(C)]
struct Inputs {
    attempt: u32,
    source: u32,
    words: u32,
    floor: u32,
    roles: u32,
    revoked: u32,
    key: [u8; 32],
    measured: [u8; 32],
    descriptor: [u8; 16],
    signature: [u8; 64],
}

fn word(bytes: &[u8], i: usize) -> u32 {
    u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap())
}

fn verify(input: &Inputs, ram: &[u8; 16384]) -> Option<u32> {
    let descriptor = &input.descriptor;
    let mask = word(descriptor, 4);
    let version = word(descriptor, 12);
    if input.attempt == 0
        || input.source >= 3
        || input.revoked != 0
        || !(1..=7).contains(&input.roles)
        || !(1..=7).contains(&mask)
        || (input.roles & mask & (1 << input.source)) == 0
        || word(descriptor, 0) != TARGET
        || !(1..=4096).contains(&input.words)
        || word(descriptor, 8) != input.words
        || input.floor == 0
        || version < input.floor
        || input.measured == [0; 32]
    {
        return None;
    }
    let payload = &ram[..input.words as usize * 4];
    if Sha256::digest(payload)[..] != input.measured {
        return None;
    }
    let key = VerifyingKey::from_bytes(&input.key).ok()?;
    let signature = Signature::from_bytes(&input.signature);
    let mut message = [0u8; DOMAIN.len() + 48];
    message[..DOMAIN.len()].copy_from_slice(DOMAIN);
    message[DOMAIN.len()..DOMAIN.len() + 16].copy_from_slice(descriptor);
    message[DOMAIN.len() + 16..].copy_from_slice(&input.measured);
    key.verify_strict(&message, &signature).ok()?;
    Some(version)
}

// SAFETY: port must be the private, aligned response aperture for this source.
#[inline(always)]
unsafe fn report(port: *mut u32, input: &Inputs, version: Option<u32>) {
    write_volatile(port.add(1), input.attempt);
    write_volatile(port.add(2), input.source);
    write_volatile(port.add(3), version.unwrap_or(0));
    for i in 0..8 {
        write_volatile(port.add(4 + i), word(&input.measured, 4 * i));
    }
    // Only a final success marker may enable a positive verdict.
    core::arch::asm!("fence iorw, iorw");
    write_volatile(port, if version.is_some() { 1 } else { 2 });
}

#[no_mangle]
extern "C" fn boot() -> ! {
    // SAFETY: the evaluation map supplies aligned, immutable, non-overlapping
    // snapshot and RAM windows. The adapter clears the response on reset.
    unsafe {
        #[cfg(feature = "handoff")]
        if core::ptr::read_volatile(0x300000fc as *const u32) != 0 {
            // Verify an independent source before opening the candidate.
            let backup = &*(0x30030000 as *const Inputs);
            let image = &*(0x30040000 as *const [u8; 16384]);
            let version = verify(backup, image);
            report(0x40000040 as *mut u32, backup, version);
            if version.is_none() {
                loop {
                    core::hint::spin_loop();
                }
            }
        }
        let input = &*(0x30000000 as *const Inputs);
        let ram = &*(0x30010000 as *const [u8; 16384]);
        let version = verify(input, ram);
        report(RESPONSE, input, version);
        #[cfg(feature = "handoff")]
        if version.is_some() {
            // The platform separately gates instruction delivery on trial approval.
            extern "C" {
                fn enter_user() -> !;
            }
            enter_user();
        }
    }
    loop {
        core::hint::spin_loop();
    }
}

#[panic_handler]
fn panic(_: &PanicInfo) -> ! {
    // No authorization on panic. The independent supervisor must time out.
    loop {
        core::hint::spin_loop();
    }
}
