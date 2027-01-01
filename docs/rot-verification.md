# RoT and boot review record

Phase 1 of the [production plan](production-plan.md). Every RoT and boot
source was read line by line against its guide. Each row names the checks
that fail when the requirement is broken. Names starting with `formal-` are
proofs, the others are simulations. Run all of them with `make check-rot`,
`make formal` and `make test`.

| Requirement | Checks |
|---|---|
| Nothing executes before a matching, accepted verdict | `formal-rot`, `test-rot`, `test-rot-combined` |
| Reset, abort or a fault closes every output at once | `formal-rot_managed`, `formal-rot_slots`, `formal-rot_recovery`, `test-rot-combined` |
| The firmware floor never decreases | `formal-rollback`, `formal-policy_store`, `formal-policy_counter`, `test-policy-otp` |
| Confirming the running version succeeds without wear | `formal-rollback`, `test-policy-counter` |
| An interrupted policy write keeps the old or the new record | `formal-policy_store`, `formal-policy_nvm`, `test-policy-fram` |
| Factory initialization needs blank media and runs once | `formal-policy_init`, `test-policy-init` |
| Only the inactive slot is written, and published after confirmation | `formal-rot_slots`, `formal-rot_flash`, `test-rot-powercut` |
| Loss of permission stops erase and program commands | `formal-rot_nor_storage`, `test-rot-nor` |
| Writes are acknowledged only when the device has finished | `formal-rot_spi_nor`, `formal-policy_fram`, `test-rot-nor` |
| Serial memories stay deselected for at least four clocks | `formal-rot_spi_nor`, `formal-policy_fram`, `test-key-fram` |
| A torn selector keeps one valid record | `formal-rot_nor`, `test-rot-nor` |
| The verified image is the executed image | `formal-rot_image`, `test-rot-image`, `test-mldsa-boot` |
| A new load after abort replaces the old image | `test-rot-combined` |
| One recovery attempt at most, from the protected source | `formal-rot_fallback`, `formal-rot_recovery`, `test-rot-fallback` |
| Repair preserves a valid slot | `formal-rot_repair`, `test-rot-powercut` |
| Health approval is independent, fresh and timed | `formal-rot_health`, `formal-rot_supervisor`, `test-rot-platform` |
| Signing anchors are sealed, pinned and never unretired | `formal-rot_anchors`, `formal-rot_storage`, `test-rot-storage` |
| Key retirement needs a signed job and a surviving key | `formal-rot_retire`, `formal-rot_maintenance`, `formal-rot_freeze`, `test-mldsa-rotation` |
| The ROM is measured completely before the SE runs | `formal-boot_guard`, `formal-boot_policy`, `test-boot-fail-soc` |

## Found and fixed

- **Serial memory timing above 25 MHz.** The NOR and both F-RAM masters
  deselected the device for two clocks. That is 40 ns at 50 MHz. The W25Q128JV
  needs 50 ns after a write and the FM25V02A needs 40 to 60 ns. They now
  hold four clocks.
- **Key F-RAM startup above 25 MHz.** The fixed delay was 164 µs at 50 MHz.
  The device needs 250 µs. It is now 328 µs at 50 MHz.
- **Proofs missing from CI.** Eleven existing proofs, eight of them for the
  RoT, were not part of `make formal`. They passed when run. `make check-formal`
  now fails if a proof is left out.
- **Blocks without a proof.** The NOR wrapper, which enforces revocation, the
  SPI NOR master and the policy F-RAM master had none.
- **Self-referencing proofs.** Several proofs tested outputs against the
  design's own reset term, so a fault in that term passed. They now use the pins.
- **Untested paths.** The combined bench never used abort, warm reset or a
  rejected request.

Bug injection on single-operator changes measured the result. Remaining misses
are reset values of registers that are always written before use, redundant
checks covered by a later state, and the `MinimumVersion` boundary above 1.

## Open

- **A torn OTP floor entry stops the device permanently.** Power loss while
  the floor is being burned leaves a partial entry, and the log scan then
  halts on every boot. This is safe against rollback but loses the device.
  The OTP macro must guarantee completion, or the log needs a resumable
  entry. Decide with the OTP selection in phase 5.
- **NOR erase model.** The journal argument assumes an interrupted erase only
  sets bits. Parts that program a sector before erasing it can leave other
  patterns. Measure this on the chosen part in phase 4.
- **No single RTL top joins boot, fallback and repair.** The benches connect
  them. The product integration must be one reviewed module.
- **The serial data return path is tight at 50 MHz.** The FM25V02A takes up to
  16 ns of a 20 ns half period below 2.7 V. Close this with pad timing.
- Published area and layout results predate the timing change.
