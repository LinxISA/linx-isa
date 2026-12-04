$include "../model/linxisa_gqm_candidate.sail"

$include "gqm_fixture_memory.sail"

function is_gqm_command(actual : gqm_command, expected : bits(3)) -> bool = {
  match actual {
    GqmPush => expected == 0b001,
    GqmPop => expected == 0b010,
    GqmInit => expected == 0b100,
    GqmRemaining => expected == 0b101
  }
}

function is_inter_core(scope : scalar_shareability) -> bool = {
  match scope { ScalarInterCore => true, _ => false }
}

function is_scoped_start(actual : scoped_scalar_start, expected : bits(3)) -> bool = {
  match actual {
    ScopedPrepared => expected == 0b000,
    ScopedIllegal => expected == 0b001,
    ScopedBusy => expected == 0b010,
    ScopedUnimplemented => expected == 0b011,
    ScopedBundleFault => expected == 0b100
  }
}

function gqm_fixture_run() -> gqm_request = {
  match issue_gqm(true, 2, 1, 19) {
    Some(request) => {
      assert(gqm_fixture_complete(request));
      request
    },
    None() => { assert(false); undefined }
  }
}

function gqm_prepare_direct(func : bits(3), status : bits(5), address : bits(5),
    operand : bits(5), data : bits(5), aq : bits(1), rl : bits(1)) -> gqm_request = {
  match prepare_gqm16(func, status, address, operand, data, aq, rl,
                      2, 1, 19, ScalarPrivate, 6) {
    ScopedPrepared => gqm_fixture_run(),
    _ => { assert(false); undefined }
  }
}

function verify_gqm_candidate() -> unit = {
  let empty : vector(4, option(bits(64))) = vector_init(4, None());
  let t = vector_update(vector_update(empty, 0,
    Some(0x0000_0000_0000_00A1)), 1,
    Some(0x0000_0000_0000_01A2));
  let u = vector_update(empty, 0, Some(0x0000_0000_0000_0003));
  scoped_scalar_pending = None();
  scoped_queue_binding = None();
  gqm_pending = None();
  scalar_extension_pending = false;
  assert(bind_scoped_scalar_queues(2, 1, 19, t, u));

  // Scoped Scalar and GQM share one issue slot in both directions.
  tpc = 0x0000_0000_0000_3F00;
  match prepare_scoped_scalar(0x0000_0000_F90A_011F,
                              2, 1, 19, true) {
    ScopedPrepared => (),
    _ => assert(false)
  };
  assert(is_scoped_start(prepare_gqm16(0b101, 0b00010, 0b00011,
    0b00000, 0b00100, 0b0, 0b0, 2, 1, 19, ScalarPrivate, 6), 0b010));
  match issue_scoped_scalar(true) {
    Some(request) => assert(complete_scoped_scalar(request.token,
      ScopedMemoryCommitted, 0x0000_0000_0000_0011)),
    None() => assert(false)
  };
  assert(bind_scoped_scalar_queues(2, 1, 19, t, u));

  tpc = 0x0000_0000_0000_4000;
  write_reg5(0b00011, 0x0000_0000_0000_8000);

  // INIT snapshots U#1 as the configuration operand and preserves aq+rl.
  let init = gqm_prepare_direct(0b100, 0b00010, 0b00011, 0b11100,
    0b00000, 0b1, 0b1);
  assert(is_gqm_command(init.command, 0b100));
  assert(init.low_operand == 0x0000_0000_0000_0003);
  assert(init.high_operand == 0x0000_0000_0000_0000);
  assert(init.acquire);
  assert(init.release);
  assert(read_reg5(0b00010) == 0x0000_0000_0000_0030);
  assert(tpc == 0x0000_0000_0000_4006);

  // PUSH reads T#1 once. Full rejection is a committed status result.
  tpc = 0x0000_0000_0000_4100;
  let push_a = gqm_prepare_direct(0b001, 0b11111, 0b00011, 0b11000,
    0b11001, 0b0, 0b1);
  assert(is_gqm_command(push_a.command, 0b001));
  assert(push_a.low_operand == 0x0000_0000_0000_00A1);
  assert(push_a.high_operand == 0x0000_0000_0000_01A2);
  assert(not_bool(push_a.acquire));
  assert(push_a.release);
  assert(read_scoped_reg5(0b11000) == 0x0000_0000_0000_0002);
  scoped_t_queue = vector_update(scoped_t_queue, 0,
    Some(0x0000_0000_0000_00B2));
  scoped_t_queue = vector_update(scoped_t_queue, 1,
    Some(0x0000_0000_0000_01B3));
  tpc = 0x0000_0000_0000_4106;
  let _ = gqm_prepare_direct(0b001, 0b11000, 0b00011, 0b11000,
    0b11001, 0b0, 0b0);
  scoped_t_queue = vector_update(scoped_t_queue, 0,
    Some(0x0000_0000_0000_00C3));
  scoped_t_queue = vector_update(scoped_t_queue, 1,
    Some(0x0000_0000_0000_01C4));
  tpc = 0x0000_0000_0000_410C;
  let _ = gqm_prepare_direct(0b001, 0b11000, 0b00011, 0b11000,
    0b11001, 0b0, 0b0);
  scoped_t_queue = vector_update(scoped_t_queue, 0,
    Some(0x0000_0000_0000_00D4));
  scoped_t_queue = vector_update(scoped_t_queue, 1,
    Some(0x0000_0000_0000_01D5));
  tpc = 0x0000_0000_0000_4112;
  let _ = gqm_prepare_direct(0b001, 0b00010, 0b00011, 0b11000,
    0b11001, 0b0, 0b0);
  assert(read_reg5(0b00010)[63..62] == 0b01 & fixture_occupied(fixture_read64(0x0000_0000_0000_8000)) == 3);

  assert(fixture_read64(0x0000_0000_0000_8040) ==
         0x0000_0000_0000_00A1);
  assert(fixture_read64(0x0000_0000_0000_8048) ==
         0x0000_0000_0000_01A2);
  assert(fixture_read64(0x0000_0000_0000_8050) ==
         0x0000_0000_0000_00B2);
  assert(fixture_read64(0x0000_0000_0000_8058) ==
         0x0000_0000_0000_01B3);
  assert(fixture_read64(0x0000_0000_0000_8060) ==
         0x0000_0000_0000_00C3);
  assert(fixture_read64(0x0000_0000_0000_8068) ==
         0x0000_0000_0000_01C4);

  // POP publishes status then data. Aliased ->t destinations retain data as
  // newest and the preceding status as T#2.
  tpc = 0x0000_0000_0000_4200;
  let pop = gqm_prepare_direct(0b010, 0b11111, 0b00011, 0b11111,
    0b11111, 0b1, 0b0);
  assert(is_gqm_command(pop.command, 0b010));
  assert(pop.acquire);
  assert(not_bool(pop.release));
  assert(read_scoped_reg5(0b11000) == 0x0000_0000_0000_01A2);
  assert(read_scoped_reg5(0b11001) == 0x0000_0000_0000_00A1);
  assert(read_scoped_reg5(0b11010) == 0x0000_0000_0000_0002);

  // RMNCNT writes status then the free-entry count. Discarding status and
  // pushing the count to U uses the common Reg5 destination rules.
  tpc = 0x0000_0000_0000_4300;
  let remaining = gqm_prepare_direct(0b101, 0b11000, 0b00011, 0b00000,
    0b11110, 0b1, 0b1);
  assert(is_gqm_command(remaining.command, 0b101));
  assert(remaining.acquire);
  assert(remaining.release);
  assert(read_scoped_reg5(0b11100) == 0x0000_0000_0000_0001);

  // While GQM owns the issue slot, queue rebinding and scoped Scalar
  // preparation both reject. Reserved status encodings and high payload bits
  // cannot complete or clear that pending request.
  tpc = 0x0000_0000_0000_4340;
  match prepare_gqm16(0b101, 0b00010, 0b00011, 0b00000,
                      0b00100, 0b0, 0b0, 2, 1, 19,
                      ScalarPrivate, 6) {
    ScopedPrepared => (),
    _ => assert(false)
  };
  assert(not_bool(bind_scoped_scalar_queues(2, 1, 19, t, u)));
  assert(is_scoped_start(prepare_scoped_scalar(
    0x0000_0000_F90A_011F, 2, 1, 19, true), 0b010));
  match issue_gqm(true, 2, 1, 19) {
    Some(request) => {
      assert(not_bool(complete_gqm(2, 1, 19, request.token,
        ScopedMemoryCommitted, request.address,
        0xC000_0000_0000_0000, sail_zeros(64), sail_zeros(64))));
      assert(not_bool(complete_gqm(2, 1, 19, request.token,
        ScopedMemoryCommitted, request.address,
        0x0000_0000_0000_2000, sail_zeros(64), sail_zeros(64))));
      assert(scalar_extension_pending);
      assert(complete_gqm(2, 1, 19, request.token, ScopedMemoryCommitted,
        request.address, sail_zeros(64), 0x0000_0000_0000_0001,
        sail_zeros(64)));
      assert(not_bool(scalar_extension_pending))
    },
    None() => assert(false)
  };

  // The standard scoped carrier is independent of GQM W: length code 2 wraps
  // the 48-bit candidate, while scope 10 selects InterCore.
  tpc = 0x0000_0000_0000_4380;
  assert(is_scoped_start(
    prepare_gqm64(0x03C1_9FFD_000E_0A1F, 2, 1, 19), 0b000));
  match issue_gqm(true, 2, 1, 19) {
    Some(request) => {
      assert(is_gqm_command(request.command, 0b001));
      assert(is_inter_core(request.shareability));
      assert(request.instruction_bytes == 8);
      assert(complete_gqm(2, 1, 19, request.token, ScopedMemoryBlocked,
                          request.address, sail_zeros(64), sail_zeros(64),
                          sail_zeros(64)));
      match issue_gqm(true, 2, 1, 19) {
        Some(retry) => assert(complete_gqm(2, 1, 19, retry.token,
          ScopedMemoryCommitted, retry.address, gqm_test_status(0b00, 0),
          sail_zeros(64), sail_zeros(64))),
        None() => assert(false)
      }
    },
    None() => assert(false)
  };
  assert(tpc == 0x0000_0000_0000_4388);
  assert(is_scoped_start(
    prepare_gqm64(0x03C1_9FFD_000E_0B1F, 2, 1, 19), 0b001));

  // The bare form defaults to Private and advances by six bytes. A completion
  // from a different Core cannot consume the outstanding request.
  tpc = 0x0000_0000_0000_43A0;
  assert(is_scoped_start(
    prepare_gqm48(0x03C1_9FFD_000E, 2, 1, 19), 0b000));
  match issue_gqm(true, 7, 1, 19) { None() => (), _ => assert(false) };
  match issue_gqm(true, 2, 1, 19) {
    Some(request) => {
      assert(not_bool(is_inter_core(request.shareability)));
      assert(request.instruction_bytes == 6);
      assert(not_bool(complete_gqm(7, 1, 19, request.token,
        ScopedMemoryCommitted, request.address, sail_zeros(64),
        sail_zeros(64), sail_zeros(64))));
      assert(complete_gqm(2, 1, 19, request.token, ScopedMemoryCommitted,
        request.address, sail_zeros(64), sail_zeros(64), sail_zeros(64)));
      assert(not_bool(complete_gqm(2, 1, 19, request.token,
        ScopedMemoryCommitted, request.address, sail_zeros(64),
        sail_zeros(64), sail_zeros(64))))
    },
    None() => assert(false)
  };
  assert(tpc == 0x0000_0000_0000_43A6);

  // Unbound T/U operands report an explicit unsupported preparation outcome,
  // and non-writing destination selectors 24..29 remain legal.
  scoped_queue_binding = None();
  assert(is_scoped_start(
    prepare_gqm48(0x03C1_9FFD_000E, 2, 1, 19), 0b011));
  assert(is_scoped_start(prepare_gqm16(0b001, 0b00010, 0b00011,
    0b00100, 0b11000, 0b0, 0b0, 2, 1, 19, ScalarPrivate, 6), 0b011));
  assert(bind_scoped_scalar_queues(2, 1, 19, scoped_t_queue, scoped_u_queue));
  tpc = 0x0000_0000_0000_43B0;
  write_reg5(0b11000, 0xAAAA_AAAA_AAAA_AAAA);
  write_reg5(0b11001, 0xBBBB_BBBB_BBBB_BBBB);
  let _ = gqm_prepare_direct(0b101, 0b11000, 0b00011, 0b00000,
    0b11001, 0b0, 0b0);
  assert(read_reg5(0b11000) == 0xAAAA_AAAA_AAAA_AAAA);
  assert(read_reg5(0b11001) == 0xBBBB_BBBB_BBBB_BBBB);

  // Reserved source/result fields and W=1 reject before state.
  assert(is_scoped_start(prepare_gqm16(0b101, 0b00001, 0b00011,
    0b00001, 0b00010, 0b0, 0b0, 2, 1, 19, ScalarPrivate, 6), 0b001));
  assert(is_scoped_start(prepare_gqm16(0b100, 0b00001, 0b00011,
    0b11000, 0b00010, 0b0, 0b0, 2, 1, 19, ScalarPrivate, 6), 0b001));
  assert(is_scoped_start(prepare_gqm48(
    0x0841_917D_000E, 2, 1, 19), 0b001));

  // Base alignment is backend preflight. The captured request exists and the
  // completion raises the established alignment fault without a destination.
  write_reg5(0b00011, 0x0000_0000_0000_8008);
  write_reg5(0b00101, 0x6666_6666_6666_6666);
  tpc = 0x0000_0000_0000_43C0;
  match prepare_gqm16(0b101, 0b00101, 0b00011, 0b00000,
                      0b00110, 0b0, 0b0, 2, 1, 19,
                      ScalarPrivate, 6) {
    ScopedPrepared => match issue_gqm(true, 2, 1, 19) {
      Some(request) => {
        assert(not_bool(complete_gqm(2, 1, 19, request.token,
          ScopedMemoryCommitted, request.address,
          sail_zeros(64), sail_zeros(64), sail_zeros(64))));
        assert(complete_gqm(2, 1, 19, request.token,
          ScopedMemoryAlignment, request.address,
          sail_zeros(64), sail_zeros(64), sail_zeros(64)))
      },
      None() => assert(false)
    },
    _ => assert(false)
  };
  assert(read_reg5(0b00101) == 0x6666_6666_6666_6666);
  assert(last_traparg0 == 0x0000_0000_0000_8008);

  // Fault completion publishes no destination and preserves the fault address.
  write_reg5(0b00011, 0x0000_0000_0000_9000);
  write_reg5(0b00101, 0x7777_7777_7777_7777);
  tpc = 0x0000_0000_0000_4400;
  match prepare_gqm16(0b101, 0b00101, 0b00011, 0b00000,
                      0b00110, 0b0, 0b0, 2, 1, 19,
                      ScalarPrivate, 6) {
    ScopedPrepared => match issue_gqm(true, 2, 1, 19) {
      Some(request) => assert(complete_gqm(2, 1, 19, request.token,
        ScopedMemoryPageFault, 0x0000_0000_0000_9FC0,
        sail_zeros(64), sail_zeros(64), sail_zeros(64))),
      None() => assert(false)
    },
    _ => assert(false)
  };
  assert(read_reg5(0b00101) == 0x7777_7777_7777_7777);
  assert(last_trapnum == trapnum_data_page_fault());
  assert(last_traparg0 == 0x0000_0000_0000_9FC0);

  // The composed candidate decode entry claims the whole historical HL.Q
  // root. Func=0 QMT and old flag encodings therefore trap instead of reaching
  // the baseline zero-output stubs. A new Func=1 word prepares real work.
  gqm_pending = None();
  scalar_extension_pending = false;
  bind_gqm_decode_context(2, 1, 19);
  tpc = 0x0000_0000_0000_4500;
  decode_execute48(0x0000_007D_000E);
  assert(last_trapnum == trapnum_illegal_inst());
  assert(is_none(gqm_pending));
  tpc = 0x0000_0000_0000_4510;
  decode_execute48(0x03C1_9FFD_000E);
  assert(is_scoped_start(gqm_last_prepare, 0b000));
  match issue_gqm(true, 2, 1, 19) {
    Some(request) => assert(gqm_fixture_complete(request)),
    None() => assert(false)
  }
}

function main() : unit -> unit = { verify_gqm_candidate() }
