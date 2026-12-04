# GQM Func-Encoding Candidate

This opt-in candidate replaces the legacy HL.Q family on its original
`0x007d000e` root. It removes HL.QMT and replaces HL.QPUSH/HL.QPOP with the
lossless pair forms. Func 4 and 5 add HL.QINIT and HL.QRMNCNT. It does not
change the default v0.58 catalog or the published v0.59 and v0.59.2 catalogs.

The narrow `W=0` forms are PUSH=1, POP=2, INIT=4, and RMNCNT=5. PUSH names
independent low and high Reg5 sources; POP writes status, low, then high using
three independent Reg5 destinations. No adjacency rule is inferred. `aq` and
`rl` reuse the existing scalar-atomic ordering fields and meanings. Private,
IntraCore, and InterCore forms use the existing Scalar Shareability Carrier.
The `W=1` encodings are reserved until a separate decision assigns the
64-byte data register group and status destination.

Build and verify the complete candidate catalog with:

```sh
python3 tools/isa/build_gqm_func_candidate.py \
  --out out/gqm-func-v1/linxisa-gqm-func-v1.json
python3 tools/isa/test_gqm_func_candidate.py
python3 tools/isa/report_encoding_space.py \
  --spec out/gqm-func-v1/linxisa-gqm-func-v1.json --check
```

The build checks the complete v0.58 and published v0.59/v0.59.2 instruction
inventories, the published scoped 64-bit carriers, and PTO extension
reservations. It also verifies the immutable published-catalog hashes.

The source-level codec is useful for exact witnesses:

```sh
python3 tools/isa/gqm_func_codec.py encode HL.QPUSH \
  --base 31 --low u#1 --high u#4 --status u --rl --scope inter
python3 tools/isa/gqm_func_codec.py decode 0x03fd9f7df80e0a1f
```

The Sail candidate is composed outside the published `isa/sail` tree. It
captures Reg5 and T/U operands once, submits a typed backend request carrying
the existing scope and `aq`/`rl` fields, and publishes status before low/high
data or the remaining-count result only after completion. The production layer deliberately leaves the memory
descriptor layout to the backend. Directed tests use a private addressed-memory
fixture to exercise FIFO, full/empty, alignment/page faults and atomic commit.

```sh
python3 tools/isa/check_gqm_func_candidate_sail.py

# Retain the exact composed source tree for inspection or another Sail tool.
python3 tools/isa/check_gqm_func_candidate_sail.py \
    --export out/gqm-func-v1/sail
```

Both commands use the Sail version pinned in `isa/sail/toolchain.json`. The export destination must be a fresh directory. Candidate composition injects
one shared issue-slot guard into temporary copies of the scoped Scalar model,
so GQM, scoped AMO and T/U rebinding cannot overlap. Published Sail package
sources remain byte-identical to the baseline.
