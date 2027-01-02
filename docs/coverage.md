# Coverage

`make coverage` runs the unit, component and random tests and counts the lines
and branches of the design that they reach. The small scripts in
`scripts/coverage` stand in for the simulators, so the tests themselves do not
change. A branch counts as covered if any test reached it in any instance.

```sh
make -j4 coverage
python3 scripts/coverage_report.py build/coverage --missed rtl/lifecycle.sv
```

The second command lists the branches of one file that no test reached.

Coverage shows what never ran. It does not show that a result was checked, so
it complements [bug injection](random-tests.md#bug-injection).

## State

A first run was stopped before all tests had finished. Most
blocks were already above 90% of their branches. Lower numbers so far:

| File | Branches | Likely reason |
|---|---|---|
| `quarc_rot_provision.sv`, `quarc_rot_retire.sv`, `quarc_rot_maintenance.sv`, `quarc_rot_freeze.sv`, `quarc_rot_storage.sv` | 56 to 71% | Their directed tests had not all run |
| `keccak_masked.sv`, `keccak.v` | 56 to 59% | To be examined |
| `kem_private.sv`, `bus.sv`, `lifecycle.sv` | 71 to 78% | To be examined |

Next: finish the run, explain or test each gap and set the targets.
