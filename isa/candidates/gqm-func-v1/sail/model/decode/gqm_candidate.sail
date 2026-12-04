// Candidate 48-bit GQM carrier. W=1 remains reserved until the 64-byte
// register-group contract is allocated. Commands occupy Func[30:28].

register gqm_decode_core : int = 0
register gqm_decode_agent : int = 0
register gqm_decode_invocation : int = 0
register gqm_last_prepare : scoped_scalar_start = ScopedIllegal

function bind_gqm_decode_context(core : int, agent : int,
    invocation : int) -> unit = {
  gqm_decode_core = core;
  gqm_decode_agent = agent;
  gqm_decode_invocation = invocation
}

function gqm_candidate_family48(inst : bits(48)) -> bool = {
  // Claim the complete historical HL.Q root. This prevents Func=0 QMT and
  // legacy flag combinations from falling through to zero-output stubs.
  (inst & 0x0000007F07FF) == 0x0000007D000E
}

function prepare_gqm_candidate48(inst : bits(48), core : int, agent : int,
    invocation : int, shareability : scalar_shareability,
    instruction_bytes : int) -> scoped_scalar_start = {
  let root = (inst & 0xF800007F07FF) == 0x0000007D000E;
  if not_bool(root) then ScopedIllegal
  else {
    let func = inst[30..28];
    let status_destination = inst[27..23];
    let address_source = inst[35..31];
    // Lane0 is PUSH low input or POP high output. Lane1 is PUSH high input,
    // POP low output, or RMNCNT count output.
    let lane0 = inst[40..36];
    let lane1 = inst[15..11];
    let aq = inst[42];
    let rl = inst[41];
    prepare_gqm16(func, status_destination, address_source,
                  lane0, lane1, aq, rl,
                  core, agent, invocation, shareability,
                  instruction_bytes)
  }
}

function prepare_gqm48(inst : bits(48), core : int, agent : int,
    invocation : int) -> scoped_scalar_start = {
  prepare_gqm_candidate48(inst, core, agent, invocation, ScalarPrivate, 6)
}

function prepare_gqm64(inst : bits(64), core : int, agent : int,
    invocation : int) -> scoped_scalar_start = {
  let prefix_legal = (inst[15..0] & 0xF0FF) == 0x001F &
                     inst[11..10] == 0b10 & inst[9..8] != 0b11;
  if not_bool(prefix_legal) then ScopedIllegal
  else prepare_gqm_candidate48(inst[63..16], core, agent, invocation,
                               scoped_shareability(inst), 8)
}

function publish_gqm_prepare(result : scoped_scalar_start) -> unit = {
  gqm_last_prepare = result;
  match result {
    ScopedPrepared => (),
    ScopedBusy => (),
    _ => trap_illegal_inst(read_pc_or_tpc())
  }
}

// The candidate composer renames the generated legacy decoders before this
// file is included. These wrappers are the effective decode entry points.
function decode_execute48(inst : bits(48)) -> unit = {
  if gqm_candidate_family48(inst) then
    publish_gqm_prepare(prepare_gqm48(inst, gqm_decode_core,
      gqm_decode_agent, gqm_decode_invocation))
  else decode_execute48_legacy(inst)
}

function decode_execute64(inst : bits(64)) -> unit = {
  let scoped_family = (inst[15..0] & 0xF0FF) == 0x001F &
                      inst[11..10] == 0b10 &
                      gqm_candidate_family48(inst[63..16]);
  if scoped_family then
    publish_gqm_prepare(prepare_gqm64(inst, gqm_decode_core,
      gqm_decode_agent, gqm_decode_invocation))
  else decode_execute64_legacy(inst)
}
