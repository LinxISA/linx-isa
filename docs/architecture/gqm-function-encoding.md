# Linx GQM: upgrading the HL.Q queue instructions (development candidate)

The revised ABI upgrades HL.QPUSH and HL.QPOP at their original HL48 root, `0x007d000e`. PUSH and POP keep Func 1 and 2. INIT and RMNCNT are independent functions 4 and 5. Func 0 and all former QMT variants are retired in this version. Old binaries require their original ISA version. The same bytes can now select different operands, element width and memory order; opcode inspection alone cannot identify the ABI.

| Func[30:28] | Assembly | Architectural effect on success |
|---|---|---|
| 001 | `HL.QPUSH [base], low, high, ->status` | Capture three independent sources, enqueue one 16-byte element, return free slots |
| 010 | `HL.QPOP [base], ->status, low, high` | Remove one element and publish status, low and high in that order |
| 100 | `HL.QINIT [base], config, ->status` | Initialize the queue; return its capacity in bytes (16 times the slot count) |
| 101 | `HL.QRMNCNT [base], ->status, count` | Report remaining free slots without modifying the queue |

## Paired payload and atomic update

The historical Linx L.CASDP explicitly names both halves of a doubleword pair. Its pseudocode concatenates the second register above the first to form a 128-bit value. The queue operations reuse this data convention. Low occupies bits 63:0 at the slot address and high occupies bits 127:64 at slot address + 8. Each source can be a GPR or ClockHand independently. The queue operation has its own admission rule and result: available space admits PUSH, and both halves plus the tail transition publish together. CASDP's comparison operands and return of the old memory contents apply to CASDP. Atomically replacing only a payload would still leave the tail publication to be synchronized. [Linx L.CASDP pseudocode](../zh/isa/inst/misa_l/L.CASDP.md)

The 16-byte width is payload per FIFO element. Status is a separate XLEN result. The WSE example in issue 358 used an eight-byte request word; using the new pair to carry such requests requires agreement on the high word. Issue 437 does not assign a 16-byte qdat_size. The descriptor is a separate 64-byte object with 64-byte base alignment. [PTO proposal](https://github.com/PTO-ISA/pto-spec/issues/437) · [WSE request](https://github.com/LinxISA/Linx-TileOP-API/issues/358)

## Encoding

| Bits | Role |
|---|---|
| 47:44 | Fixed zero |
| 43 | W=0 selects 16-byte data; W=1 reserved for wide data |
| 42, 41 | aq, rl as in HL.CAS |
| 40:36 | PUSH low source, POP high destination, INIT configuration source; RMNCNT fixes zero |
| 35:31 | Base address source |
| 30:28 | Command function |
| 27:23 | Status destination |
| 22:16 | Fixed 0x7d |
| 15:11 | PUSH high source, POP low destination, RMNCNT count destination; INIT fixes zero |
| 10:0 | Fixed 0x00e |

The machine instruction is six bytes. The existing scalar shareability carrier adds a two-byte prefix: 0x081f for Private, 0x091f for IntraCore, 0x0a1f for InterCore. The scoped machine instruction occupies eight bytes and still operates on a 16-byte element. Use the same shareability domain at both ends, with `.rl` for producer release and `.aq` for consumer acquire. Both bits may be requested together; the bare form sets both to zero. A Tile store retains its own `B.CATR rl` control.

For example, `HL.QPUSH.inter.rl [R2], T#1, U#1, ->u` encodes as `0x03811f7de00e0a1f`. Both data words are taken from the pre-instruction queues. The returned status then becomes the newest U word. `isa/candidates/gqm-func-v1/opcodes/lx_hl48.opc`

## Operand capture, writeback and faults

Reg5 sources 0–23 read R0–R23, with R0 returning zero. Sources 24–27 read T#1–T#4 and 28–31 read U#1–U#4. Destination 0 discards; 1–23 write the named GPR; 24–29 discard; 30 pushes U and 31 pushes T. Check every source before any effect. PUSH snapshots both words even if a source aliases the status destination. For POP, three writes to the same GPR leave high in that register. Three writes to T leave high in T#1, low in T#2 and status in T#3. `isa/sail/model/execute/scoped_scalar_queues.sail`

The status code occupies bits 63:62 (success=0, applicable full/empty=1, missing/corrupt=2, reserved=3). Bits 12:0 hold initialized capacity in bytes, free slots after PUSH, occupied slots after POP, or free slots for RMNCNT. Full and empty are completed queue outcomes. On empty POP both data outputs receive zero. A memory fault preserves both halves of the slot, the descriptor and all destinations. Preflight descriptor, low and high accesses before publication. Contention for the final slot allows only one successful insertion of a complete pair.

## Sail and verification

The candidate captures Reg5 operands once, propagates scope and ordering to its backend, and retires on completion. The addressed-memory fixture checks independent halves, FIFO wraparound, all-or-nothing publication and queue isolation. Fixture offsets and INIT config do not freeze a guest descriptor ABI. A 64-byte payload still requires eight data words plus separate status binding. Sequential Sail execution covers functional effects and ordering attributes; concurrent memory-system visibility requires a platform test. `isa/candidates/gqm-func-v1/README.md`

```sh
python3 tools/isa/build_gqm_func_candidate.py --check
python3 tools/isa/test_gqm_func_candidate.py
python3 tools/isa/check_gqm_func_candidate_sail.py
```
