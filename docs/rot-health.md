# Trial health watchdog

Add `rtl/rot/quarc_rot_health.f` to an integration of the [policy
core](rot.md) or [managed profile](rot-managed.md). The optional
[watchdog](../rtl/rot/quarc_rot_health.sv) turns an application progress
event and a separate supervisor decision into one attempt-tagged
health result. It has no processor or firmware dependencies.

## Contract

- Drive `trial_i` from the policy trial output. Supply the accepted
  attempt ID throughout trial. Use the same clock, resets and abort
  as the policy controller. Sample at least one inactive edge between
  trials. Flush outstanding supervisor replies on reset or abort.
- Pulse `progress_i` on an observed execution milestone. Treat this
  event as untrusted. It only opens the supervisor response window.
- The independent supervisor performs platform checks and supplies
  `check_valid_i`, `check_ok_i` and `check_attempt_i`. Reply once
  after `check_ready_o` rises. Isolate these signals from the
  application and other untrusted bus masters. Never reuse an attempt
  while responses from a prior attempt could still arrive.
- Connect the three health outputs to the matching policy inputs.
  A premature, negative or mismatched reply during trial fails it.
  A zero or changed attempt ID also fails. Inactive inputs cannot
  produce a result. The first result consumes the trial.
- The timer starts on the first sampled trial edge, including any
  trusted handoff work. At the all-ones count, expiry wins over an
  otherwise valid reply. With the default 17 bits, the result is
  sampled by edge 131,072 (about 5.24 ms at 25 MHz). Choose a positive
  width for the actual platform budget. This timer does not cover
  verification, the subsequent commit decision or storage.
- A successful result only permits the policy to enter Healthy.
  A separate commit request and [recovery evidence](rot-recovery.md)
  are required to advance the floor.

## Verification

Run `make test-rot-health` and `make formal-rot_health`. The unit
test and formal cover task use a three-bit counter to reach expiry quickly.
The proof checks progression, response binding, one-shot behavior,
inactive isolation and timeout priority. The proof and integration use
the default width. Selecting meaningful health checks and protecting the
supervisor remain platform responsibilities.
