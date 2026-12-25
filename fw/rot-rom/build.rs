// SPDX-License-Identifier: Apache-2.0
fn main() {
    println!("cargo:rerun-if-changed=rom.ld");
    println!(
        "cargo:rustc-link-arg=-T{}/rom.ld",
        env!("CARGO_MANIFEST_DIR")
    );
}
