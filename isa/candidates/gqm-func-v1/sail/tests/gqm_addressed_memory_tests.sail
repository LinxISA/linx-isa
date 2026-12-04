$include "../model/linxisa_gqm_candidate.sail"
$include "gqm_fixture_memory.sail"

// Complete exactly one InterCore request from an encoded instruction.
function fixture_execute_word(w : bits(64), core : int) -> gqm_request = {
  match prepare_gqm64(w, core, 0, 1) { ScopedPrepared => (), _ => assert(false) };
  match issue_gqm(true, core, 0, 1) {
    Some(req) => {
      match req.shareability { ScalarInterCore => (), _ => assert(false) };
      assert(req.core == core & req.instruction_bytes == 8);
      assert(gqm_fixture_complete(req));
      req
    },
    None() => { assert(false); undefined }
  }
}

// Check all 32 raw selectors as both a data source and a status destination.
function fixture_reg5_matrix() -> unit = {
  let empty : vector(4, option(bits(64))) = vector_init(4, None());
  var ts = empty;
  var us = empty;
  foreach (i from 0 to 3) {
    ts = vector_update(ts, i, Some(0x0000_0000_0000_0100 + i));
    us = vector_update(us, i, Some(0x0000_0000_0000_0200 + i))
  };
  foreach (i from 0 to 31) {
    assert(bind_scoped_scalar_queues(0, 0, 1, ts, us));
    let sel : bits(5) = sail_zeros(5) + i;
    if i > 0 & i < 24 then write_reg5(sel, 0x0000_0000_0000_0300 + i);
    write_reg5(0b00011, 0x0000_0000_0000_8000);
    let expected : bits(64) = if i == 0 then sail_zeros(64)
      else if i == 3 then 0x0000_0000_0000_8000
      else if i < 24 then 0x0000_0000_0000_0300 + i
      else if i < 28 then 0x0000_0000_0000_0100 + (i - 24)
      else 0x0000_0000_0000_0200 + (i - 28);
    var inst = 0x0201907D000E;
    inst[40..36] = sel;
    inst[15..11] = sel;
    inst[27..23] = sel;
    match prepare_gqm48(inst, 0, 0, 1) { ScopedPrepared => (), _ => assert(false) };
    match issue_gqm(true, 0, 0, 1) {
      Some(req) => {
        assert(req.low_operand == expected & req.high_operand == expected);
        assert(complete_gqm(0, 0, 1, req.token, ScopedMemoryCommitted, req.address,
          0x0000_0000_0000_0007, sail_zeros(64), sail_zeros(64)))
      },
      None() => assert(false)
    };
    if i == 0 then assert(read_reg5(sel) == 0x0000_0000_0000_0000)
    else if i < 24 then assert(read_reg5(sel) == 0x0000_0000_0000_0007);
    assert(read_scoped_reg5(0b11000) ==
      (if i == 31 then 0x0000_0000_0000_0007 else 0x0000_0000_0000_0100));
    assert(read_scoped_reg5(0b11100) ==
      (if i == 30 then 0x0000_0000_0000_0007 else 0x0000_0000_0000_0200))
  }
}

function main() : unit -> unit = {
  fixture_reg5_matrix();
  // All forms use R3 as base and R2 as status. PUSH and INIT read R4;
  // POP and RMNCNT write R4. Constants are independent decoder witnesses.
  let init = 0x0041C17D000E0A1F;
  let push = 0x0241917D280E0A1F;
  let pop = 0x0451A17D200E0A1F;
  let query = 0x0601D17D200E0A1F;
  let q = 0x0000_0000_0000_8000;
  let other = 0x0000_0000_0000_8080;
  let a = 0xFFFF_FFFF_0000_00A1;
  let ah = 0xAAAA_AAAA_0000_01A2;
  let b = 0xF00D_1234_0000_00B2;
  let bh = 0xBBBB_BBBB_0000_01B3;
  let c = 0xFEED_5678_0000_00C3;
  let ch = 0xCCCC_CCCC_0000_01C4;
  tpc = 0x0000_0000_0000_1000;
  write_reg5(0b00011, other);
  write_reg5(0b00100, 0x0000_0000_0000_0001);
  let _ = fixture_execute_word(init, 3);
  let other_header = fixture_read64(other);
  write_reg5(0b00011, q);
  write_reg5(0b00100, 0x0000_0000_0000_0002);
  let _ = fixture_execute_word(init, 0);
  assert(read_reg5(0b00010) == 0x0000_0000_0000_0020);
  write_reg5(0b00100, a);
  write_reg5(0b00101, ah);
  let first = fixture_execute_word(push, 0);
  assert(first.release & not_bool(first.acquire));
  write_reg5(0b00100, b);
  write_reg5(0b00101, bh);
  let _ = fixture_execute_word(push, 4);
  let full = fixture_read64(q);
  write_reg5(0b00100, c);
  write_reg5(0b00101, ch);
  let _ = fixture_execute_word(push, 4);
  assert(read_reg5(0b00010) == 0x4000_0000_0000_0000);
  assert(fixture_read64(q) == full & fixture_read64(q + 64) == a &
         fixture_read64(q + 72) == ah & fixture_read64(q + 80) == b &
         fixture_read64(q + 88) == bh);
  let first_pop = fixture_execute_word(pop, 5);
  assert(first_pop.acquire & not_bool(first_pop.release) &
         read_reg5(0b00100) == a & read_reg5(0b00101) == ah);
  write_reg5(0b00100, c);
  write_reg5(0b00101, ch);
  let _ = fixture_execute_word(push, 0);
  assert(fixture_read64(q + 64) == c & fixture_read64(q + 72) == ch);
  let _ = fixture_execute_word(pop, 6);
  assert(read_reg5(0b00100) == b & read_reg5(0b00101) == bh);
  let _ = fixture_execute_word(pop, 7);
  assert(read_reg5(0b00100) == c & read_reg5(0b00101) == ch);
  let empty = fixture_read64(q);
  let _ = fixture_execute_word(pop, 4);
  assert(read_reg5(0b00100) == 0x0000_0000_0000_0000 &
         read_reg5(0b00101) == 0x0000_0000_0000_0000 &
         read_reg5(0b00010)[63..62] == 0b01);
  let _ = fixture_execute_word(query, 1);
  assert(read_reg5(0b00100) == 0x0000_0000_0000_0002 & fixture_read64(q) == empty);
  assert(fixture_read64(other) == other_header);
  // The low half is mapped but an injected high-half fault prevents either
  // half, the descriptor and all three architectural destinations changing.
  write_reg5(0b00011, other);
  let edge_header = fixture_read64(other);
  let old_low = fixture_read64(other + 64);
  let old_high = fixture_read64(other + 72);
  gqm_fixture_fault_address = Some(other + 72);
  write_reg5(0b00100, a);
  write_reg5(0b00101, ah);
  write_reg5(0b00010, 0x7777_7777_7777_7777);
  let _ = fixture_execute_word(push, 1);
  gqm_fixture_fault_address = None();
  assert(last_trapnum == trapnum_data_page_fault() &
         last_traparg0 == other + 72);
  assert(fixture_read64(other) == edge_header &
         fixture_read64(other + 64) == old_low &
         fixture_read64(other + 72) == old_high &
         read_reg5(0b00010) == 0x7777_7777_7777_7777 &
         read_reg5(0b00100) == a & read_reg5(0b00101) == ah);
  let _ = fixture_execute_word(push, 1);
  assert(read_reg5(0b00010)[63..62] == 0b00 &
         fixture_read64(other + 64) == a &
         fixture_read64(other + 72) == ah);

  // Status, low, high are three ordered writes. Equal ordinary destinations
  // retain high. Equal ->u destinations retain high newest, low second and
  // status third in the existing ClockHands queue.
  let pop_r4 = 0x0441A27D200E0A1F;
  let _ = fixture_execute_word(pop_r4, 1);
  assert(read_reg5(0b00100) == ah);
  write_reg5(0b00100, a);
  write_reg5(0b00101, ah);
  let _ = fixture_execute_word(push, 0);
  let pop_u = 0x05E1AF7DF00E0A1F;
  let _ = fixture_execute_word(pop_u, 0);
  assert(read_scoped_reg5(0b11100) == ah &
         read_scoped_reg5(0b11101) == a &
         read_scoped_reg5(0b11110) == 0x0000_0000_0000_0000);

  // Missing and reserved descriptor modes report status 2 without mutation.
  let invalid = 0x0000_0000_0000_80C0;
  write_reg5(0b00011, invalid);
  let missing_before = fixture_read64(invalid);
  let _ = fixture_execute_word(query, 0);
  assert(read_reg5(0b00010)[63..62] == 0b10 &
         fixture_read64(invalid) == missing_before);
  // Issue 437 uses qdat=01 for an 8-byte slot; reject it in this fixture.
  var eight_byte_header = fixture_header(1, 0b10, 0, 0);
  eight_byte_header[21..20] = 0b01;
  fixture_write64(invalid, eight_byte_header);
  let _ = fixture_execute_word(query, 1);
  assert(read_reg5(0b00010)[63..62] == 0b10 & fixture_read64(invalid) == eight_byte_header);
  fixture_write64(invalid, fixture_header(1, 0b11, 0, 0));
  let reserved_before = fixture_read64(invalid);
  let _ = fixture_execute_word(query, 0);
  assert(read_reg5(0b00010)[63..62] == 0b10 &
         fixture_read64(invalid) == reserved_before)
}
