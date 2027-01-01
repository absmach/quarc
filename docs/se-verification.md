# SE and bus review record

Phase 1 of the [production plan](production-plan.md). It covers the SE host,
its peripherals, the bus, the timer and the UART. Ibex is used unmodified and
is not reviewed here. Every other source was read line by line. Each row names
the checks that fail when the requirement is broken. Names starting with
`formal-` are proofs, the others are simulations.

| Requirement | Checks |
|---|---|
| Each address selects one device or returns an error | `formal-bus_decoder`, `test-bus` |
| User code cannot reach protected memory or devices | `formal-pmp-map`, `formal-pmp-lock`, `test-policy-soc` |
| A processor fault closes the SE until a cold reset | `test-se-host` |
| A failure of any noise source closes the SE until a cold reset | `test-se-host`, `test-se-alert` |
| A fault, RMA or dirty client holds the processor, even before authorization | `test-se-alert`, `formal-se_alert` |
| A late or stale cleanup acknowledgement never reopens the SE | `test-se-alert`, `formal-se_alert` |
| Only an enrolled owner with a fresh proof opens a channel | `test-se-status`, `formal-se_enrollment`, `formal-se_admission` |
| RAM and NTT memory are erased and read back before release | `test-se-ram`, `test-se-peripheral-scrub` |
| SPI frames with a wrong length or type are dropped | `test-se-spi`, `test-se-status` |
| The watchdog cannot be paused or stopped and resets the whole SE | `test-timer`, `test-watchdog-soc` |
| A deliberate stop after an alarm is not undone by the watchdog | `test-crypto-random-soc`, `test-watchdog-soc` |

## Found and fixed

- **The watchdog could be paused, and its alarm did not reset the SE.** It now
  stays enabled, keeps its period and resets the whole system.
- **A UART read could return the wrong byte.** This happened when the next byte
  arrived on the same clock edge. Read data is now captured with the request.
- **A system reset left old data in the processor pipeline.** The SE now uses
  the `SecureIbex` configuration, which resets every register and compares two
  copies of the processor.
- **Untested behavior.** New checks cover each noise source, faults before
  authorization, and processor faults. A check of the F-RAM deselect time
  assumed a 25 MHz bench and now counts clocks.

Bug injection made 152 single-operator changes in the SE blocks, timer and
UART. The tests now catch 142. The 10 others are reset values and conditions
that are checked twice. None was found to change behavior.

## Open

- Memory and bus data have no end-to-end integrity. That is phase 3.
- `SecureIbex` doubles the processor, so the SKY130 layouts must be repeated.
- The F-RAM return path is tight at 50 MHz. Measure it on the board.
