// R1 regression vectors for SETC.TGT and C.SETC.TGT target snapshots.

$include "../model/linxisa_v0591.sail"

function reset_target_snapshot_case() -> unit = {
  pc = 0x0000_0000_0000_1000;
  tpc = 0x0000_0000_0000_1000;
  last_e = 0b0;
  last_argv = 0b0;
  last_trapnum = sail_zeros(6);
  last_cause = sail_zeros(24);
  last_traparg0 = sail_zeros(64);
  barg_valid = false;
  barg_bpc_tgt = 0x0000_0000_0000_0000;
  barg_compressed_target_set = false;
  scoped_queue_binding = None();
  msgb_platform_context = None();
  scoped_t_queue = vector_init(4, None());
  scoped_u_queue = vector_init(4, None());
  tile_effect_reset_arch();
  bdesc_reset()
}

function bind_target_test_queues() -> unit = {
  msgb_platform_context = Some(struct {
    core = 0, pe = 1, slot = 0,
    key = struct { invocation = 7, acr = current_acr_id(), execution_domain = 2, tpc = tpc },
    kernel_origin = true, atomic = false, far = false, gm_permits = true
  });
  assert(bind_scoped_scalar_queues(0, 1, 7, scoped_t_queue, scoped_u_queue))
}

function begin_indirect_standard_block() -> unit = {
  decode_execute32(0x0000_1001); // STD FALL provides a retiring BPCN
  decode_execute32(0x0000_5001); // BSTART.STD IND
  assert(last_e == 0b0 & barg_valid & barg_xfer_kind_cur == block_xfer_ind())
}

function verify_indirect_start_captures_retiring_target() -> unit = {
  reset_target_snapshot_case();
  barg_reset_at_block_start();
  bdesc_reset();
  barg_set_block_type(0b0000);
  barg_set_xfer_kind(block_xfer_fall());
  barg_bpc_tgt = 0x0000_0000_0000_2000;
  decode_execute32(0x0000_5001); // BSTART.STD IND
  assert(last_e == 0b0 & barg_valid);
  assert(barg_block_type_cur == 0b0000);
  assert(barg_xfer_kind_cur == block_xfer_ind());
  assert(barg_bpc_tgt == 0x0000_0000_0000_2000)
}

function verify_full_target_snapshot() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2000);
  decode_execute32(0x0000_C03B); // SETC.TGT R1
  assert(last_e == 0b0);
  assert(barg_bpc_tgt == 0x0000_0000_0000_2000);
  assert(tpc == 0x0000_0000_0000_1004);
  write_reg5(0b00001, 0x0000_0000_0000_3000);
  decode_execute32(0x0000_0001); // BSTOP
  assert(last_e == 0b0);
  assert(tpc == 0x0000_0000_0000_2000)
}

function verify_compressed_target_snapshot() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2000);
  decode_execute16(0x005C); // C.SETC.TGT R1
  assert(last_e == 0b0 & barg_compressed_target_set);
  assert(barg_bpc_tgt == 0x0000_0000_0000_2000);
  assert(tpc == 0x0000_0000_0000_1002);
  write_reg5(0b00001, 0x0000_0000_0000_3000);
  decode_execute32(0x0000_0001); // BSTOP
  assert(last_e == 0b0);
  assert(tpc == 0x0000_0000_0000_2000)
}

function verify_compressed_duplicate_priority() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2000);
  decode_execute16(0x005C); // C.SETC.TGT R1
  write_reg5(0b00010, 0x0000_0000_0000_4000);
  last_e = 0b0;
  last_trapnum = sail_zeros(6);
  decode_execute16(0x061C); // duplicate C.SETC.TGT T#1; source unavailable
  assert(last_e == 0b1 & last_trapnum == trapnum_block_trap());
  assert(barg_bpc_tgt == 0x0000_0000_0000_2000);
  assert(barg_compressed_target_set)
}

function verify_compressed_source_readiness() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  let original_target = barg_bpc_tgt;
  decode_execute16(0x061C); // C.SETC.TGT T#1; source unavailable
  assert(last_e == 0b1 & last_trapnum == trapnum_illegal_inst());
  assert(barg_bpc_tgt == original_target & not_bool(barg_compressed_target_set));

  // A precise retry reads the now-ready queue value and consumes uniqueness.
  last_e = 0b0;
  last_trapnum = sail_zeros(6);
  scoped_t_queue = vector_update(scoped_t_queue, 0,
    Some(0x0000_0000_0000_0810));
  bind_target_test_queues();
  decode_execute16(0x061C);
  assert(last_e == 0b0 & barg_compressed_target_set);
  assert(barg_bpc_tgt == 0x0000_0000_0000_0810)
}

function verify_compressed_u_source_readiness() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  let original_target = barg_bpc_tgt;
  decode_execute16(0x071C); // C.SETC.TGT U#1; source unavailable
  assert(last_e == 0b1 & last_trapnum == trapnum_illegal_inst());
  assert(barg_bpc_tgt == original_target & not_bool(barg_compressed_target_set));

  last_e = 0b0;
  last_trapnum = sail_zeros(6);
  scoped_u_queue = vector_update(scoped_u_queue, 0,
    Some(0x0000_0000_0000_0820));
  bind_target_test_queues();
  decode_execute16(0x071C);
  assert(last_e == 0b0 & barg_compressed_target_set);
  assert(barg_bpc_tgt == 0x0000_0000_0000_0820)
}

function verify_queue_owner() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  let old_target = barg_bpc_tgt;
  let old_cstate = ssr_cstate;
  scoped_t_queue = vector_update(scoped_t_queue, 0, Some(0x0000_0000_0000_0810));
  bind_target_test_queues();
  ssr_cstate = old_cstate + 1;
  decode_execute16(0x061C); // the residual T#1 belongs to the previous ACR
  assert(last_e == 0b1 & last_trapnum == trapnum_illegal_inst());
  assert(barg_bpc_tgt == old_target & not_bool(barg_compressed_target_set));
  ssr_cstate = old_cstate
}

function verify_target_placement() -> unit = {
  reset_target_snapshot_case();
  pc = 0x0000_0000_0000_0900;
  tpc = 0x0000_0000_0000_1000;
  write_reg5(0b00001, 0x0000_0000_0000_2000);
  decode_execute32(0x0000_C03B); // SETC.TGT R1 outside a block
  assert(last_e == 0b1 & last_trapnum == trapnum_block_trap());
  assert(last_traparg0 == 0x0000_0000_0000_1000);
  assert(barg_bpc_tgt == 0x0000_0000_0000_0000)
}

function verify_odd_target_deferred_to_commit() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2001);
  decode_execute16(0x005C); // target capture accepts an odd value
  assert(last_e == 0b0 & barg_bpc_tgt == 0x0000_0000_0000_2001);
  decode_execute32(0x0000_0001); // commit selects it and validates alignment
  assert(last_e == 0b1 & last_trapnum == sail_zeros(6) + 32);
  assert(last_traparg0 == 0x0000_0000_0000_2001);
  assert(barg_valid);
  assert(tpc == 0x0000_0000_0000_1002)
}

function verify_odd_target_rejects_next_bstart() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2001);
  decode_execute16(0x005C);
  assert(last_e == 0b0 & barg_bpc_tgt == 0x0000_0000_0000_2001);
  decode_execute32(0x0000_1001); // next BSTART.STD FALL attempts prior commit
  assert(last_e == 0b1 & last_trapnum == sail_zeros(6) + 32);
  assert(last_traparg0 == 0x0000_0000_0000_2001);
  assert(barg_valid & barg_xfer_kind_cur == block_xfer_ind());
  assert(barg_bpc_tgt == 0x0000_0000_0000_2001);
  assert(tpc == 0x0000_0000_0000_1002)
}

function verify_odd_target_rejects_fused_call() -> unit = {
  reset_target_snapshot_case();
  begin_indirect_standard_block();
  write_reg5(0b00001, 0x0000_0000_0000_2001);
  write_reg5(0b01010, 0xAAAA_AAAA_AAAA_AAAA);
  decode_execute16(0x005C);
  assert(last_e == 0b0 & barg_bpc_tgt == 0x0000_0000_0000_2001);
  // HL.BSTART.CALL with call target P+2 and return target P+6.
  decode_execute48(0x5056_0000_0091);
  assert(last_e == 0b1 & last_trapnum == sail_zeros(6) + 32);
  assert(last_traparg0 == 0x0000_0000_0000_2001);
  assert(barg_valid & barg_xfer_kind_cur == block_xfer_ind());
  assert(barg_bpc_tgt == 0x0000_0000_0000_2001);
  assert(read_reg5(0b01010) == 0xAAAA_AAAA_AAAA_AAAA);
  assert(tpc == 0x0000_0000_0000_1002)
}

function main() : unit -> unit = {
  verify_indirect_start_captures_retiring_target();
  verify_full_target_snapshot();
  verify_compressed_target_snapshot();
  verify_compressed_duplicate_priority();
  verify_compressed_source_readiness();
  verify_compressed_u_source_readiness();
  verify_queue_owner();
  verify_target_placement();
  verify_odd_target_deferred_to_commit();
  verify_odd_target_rejects_next_bstart();
  verify_odd_target_rejects_fused_call()
}
