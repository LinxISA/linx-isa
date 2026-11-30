$include "../model/linxisa_v0591.sail"

// PTO FenceData/FenceInstruction: exercise decoded masks, including both zero.
function main() : unit -> unit = {
  pc = 0x0000_0000_0000_1000;
  decode_execute32(0x0000_1081); // BSTART.SYS FALL
  assert(last_e == 0b0 & barg_valid);
  foreach (p from 0 to 15) {
    foreach (s from 0 to 15) {
      let pred : bits(4) = 0x0 + p;
      let succ : bits(4) = 0x0 + s;
      let epoch = instruction_cache_epoch;
      let events = data_fence_events;
      let addr = tpc;
      excl_set(0x0000_0000_0000_8000);
      decode_execute32(0x0 @ pred @ succ @ 0x0202b);
      assert(last_e == 0b0 & not_bool(excl_valid) & tpc == addr + 4);
      assert(last_fence_predecessor == pred & last_fence_successor == succ);
      assert(data_fence_events == events + 1);
      assert(instruction_cache_epoch == epoch + (if p >= 8 | s >= 8 then 1 else 0))
    }
  };
  let epoch = instruction_cache_epoch;
  let events = data_fence_events;
  let addr = tpc;
  excl_set(0x0000_0000_0000_8000);
  decode_execute32(0x1000_202b); // FENCE.I
  assert(last_e == 0b0 & not_bool(excl_valid) & tpc == addr + 4);
  assert(instruction_cache_epoch == epoch + 1 & data_fence_events == events);
  assert(last_fence_predecessor == 0xf & last_fence_successor == 0xf);
  // A following SC on the same line must report failure (so no store is issued).
  decode_execute32(0x0000_1001); // BSTART.STD FALL
  write_reg5(0b00010, 0x0000_0000_0000_8000);
  decode_execute32(0x1020_118b); // SC.W zero,[r2],->r3
  assert(last_e == 0b0 & read_reg5(0b00011) == 0x0000_0000_0000_0001);
  let fault_pc = tpc;
  excl_set(0x0000_0000_0000_8000);
  foreach (i from 0 to 1) {
    let word = if i == 0 then 0x0a50_202b else 0x1000_202b;
    last_e = 0b0;
    decode_execute32(word);
    assert(last_e == 0b1 & last_trapnum == trapnum_block_trap());
    assert(last_traparg0 == fault_pc & tpc == fault_pc & excl_valid);
    assert(instruction_cache_epoch == epoch + 1 & data_fence_events == events);
    assert(last_fence_predecessor == 0xf & last_fence_successor == 0xf)
  }
}
