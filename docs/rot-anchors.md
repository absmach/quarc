# Protected signing anchors

One-time programmable (OTP) memory holds values that cannot be erased
and rewritten in normal operation. A device can seal two public signing-key
identifiers at provisioning and later retire either key by programming a
separate bit. Keep private signing keys off the device.

The optional [anchor reader](../rtl/rot/quarc_rot_anchors.sv) implements
the digital read interface for this arrangement. Add it alongside the
[four policy sources](../rtl/rot/quarc_rot_v1.f). The minimum profile
continues to accept an external trust policy. The [two-bank store](policy-store.md)
retains its own lifecycle and version record. It has no anchor fields.

## Protected adapter contract

Use the same clock, cold reset, warm reset and abort as the [policy
wrapper](rot.md). Signals are sampled on rising edges. Supply one coherent
snapshot from a protected adapter, with no software override.

1. Reset or abort drops the request and all grants. After release the reader
   waits for a sampled low on `sense_valid_i` so an old high cannot authorize
   a new attempt. Drain outstanding reads before responding again.
2. On `sense_req_o`, obtain fresh protected data. Keep `sense_valid_i` low
   until sensing and integrity checks complete. An independent supervisor
   must time out a hung adapter. Signal read failures with `sense_error_i`.
3. Supply distinct 256-bit identifiers on `primary_i` and `backup_i`.
   Both all-zero and all-one values are reserved. Assert `sealed_i` only
   after permanent write protection of both identifiers has been verified.
   Supply active-high retirement bits on `revoked_i` with primary in bit 0
   and backup in bit 1. Sealing the identities must leave the dedicated
   retirement mechanism available to its trusted authority.
4. Hold the request and valid snapshot throughout verification, execution
   and policy publication. The reader pins the first sealed pair until cold
   reset. A changed pair, dropped validity, error, changed retirement mask
   or unusable pair removes trust immediately. Sampled faults latch until
   reset or abort. Route `fault_o` to the supervisor, including during
   initial startup when the policy wrapper may simply wait for trust.

The reader accumulates retirement bits from valid, error-free, consistent
responses during a request. Warm reset and abort preserve these bits.
A subsequent response that clears an observed retirement fails closed.
Both bits set disable boot. Cold reset clears this local history. Physical
storage must preserve the true policy across power loss and prevent replay.
Keep the adapter isolated during programming and re-sense before release.

## Binding the verifier

Connect `trust_valid_o` to the wrapper's `trust_valid_i`. The trusted
verifier computes each identifier from the key it actually used, with a
fixed canonical encoding and algorithm binding. Never trust a key ID
claimed by a package. The reader compares IDs combinationally.

| Decision edge | Required input and gating |
| --- | --- |
| Verdict | Present the verified key ID on `signer_i`. AND `key_allowed_o` with the verifier's role and algorithm permissions to drive `key_allowed_i`. Supply the independent signature result. |
| Commit | Present the separately verified recovery key ID on `recovery_signer_i`. AND `recovery_key_allowed_o` with authenticated recovery eligibility to drive `recovery_ok_i`. Bind the recovery version to the same evidence. |

The two keys are alternatives. A deployment requiring independent release
and recovery signers must enforce that additional rule. Before retiring a
key, verify that a working release and recovery route remain eligible
under the future mask. The separate [factory sequencer](rot-provision.md) handles initial
identity programming and sealing. The [retirement controller](rot-retire.md)
checks eligibility and requests a single irreversible retirement.

## Verification and limits

Run `make test-rot-anchors` for lint and an [integrated simulation](../tb/tb_rot_anchors.sv)
with synthetic IDs and positive non-key verifier inputs. Run
`make formal-rot_anchors` for the [reader proof](../formal/rot_anchors.sby).
After one cold reset edge, external inputs are unconstrained. Assertions
check pinning, monotonic retention within a power cycle, sticky faults,
grant prerequisites and both key comparisons. Covers exercise distinct
signers, backup use and a fault with a cleared retirement input.

The model assumes synchronous signals. It provides no physical OTP,
manufacturing access control, programming sequence, error correction,
clock crossing or evidence of actual key provenance. The standalone
secure element board remains unchanged.
