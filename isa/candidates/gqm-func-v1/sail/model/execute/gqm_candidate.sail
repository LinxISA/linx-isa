// Candidate function-encoded GQM request protocol.
//
// The platform backend owns the atomic 64-byte QUEUE_DESC transaction and its
// memory ordering. This layer owns decode-time operand roles, Reg5 capture,
// retry state, completion faults, and architecturally ordered destination
// publication. It deliberately contains no hidden queue slots or descriptor
// bit layout.

enum gqm_command = { GqmPush, GqmPop, GqmInit, GqmRemaining }
struct gqm_request = {
  token : int,
  core : int,
  agent : int,
  invocation : int,
  acr : bits(4),
  command : gqm_command,
  shareability : scalar_shareability,
  address : bits(64),
  low_operand : bits(64),
  high_operand : bits(64),
  acquire : bool,
  release : bool,
  source_tpc : bits(64),
  instruction_bytes : int
}

struct gqm_attempt = {
  request : gqm_request,
  status_destination : bits(5),
  low_destination : option(bits(5)),
  high_destination : option(bits(5)),
  queue_context_required : bool,
  issued : bool
}

register gqm_next_token : int = 1
register gqm_pending : option(gqm_attempt) = None()

function gqm_decode_command(func : bits(3)) -> option(gqm_command) = {
  match func {
    0b001 => Some(GqmPush),
    0b010 => Some(GqmPop),
    0b100 => Some(GqmInit),
    0b101 => Some(GqmRemaining),
    _ => None()
  }
}

function gqm_uses_low_operand(command : gqm_command) -> bool = {
  match command { GqmPush => true, GqmInit => true, _ => false }
}

function gqm_uses_high_operand(command : gqm_command) -> bool = {
  match command { GqmPush => true, _ => false }
}

function gqm_returns_low(command : gqm_command) -> bool = {
  match command { GqmPop => true, GqmRemaining => true, _ => false }
}

function gqm_returns_high(command : gqm_command) -> bool = {
  match command { GqmPop => true, _ => false }
}

function gqm_destination_supported(selector : bits(5)) -> bool = {
  // R0..R23 write the architectural GPR file, 24..29 discard, 30/31
  // push U/T. Queue destinations require the same bound context as sources.
  unsigned(selector) < 30 | not_bool(is_none(scoped_queue_binding))
}

function prepare_gqm16(func : bits(3), status_destination : bits(5),
    address_source : bits(5), lane0 : bits(5), lane1 : bits(5),
    aq : bits(1), rl : bits(1),
    core : int, agent : int, invocation : int,
    shareability : scalar_shareability, instruction_bytes : int)
    -> scoped_scalar_start = {
  if not_bool(is_none(gqm_pending)) |
      not_bool(is_none(scoped_scalar_pending)) then return ScopedBusy;
  match gqm_decode_command(func) {
    None() => ScopedIllegal,
    Some(command) => {
      let reads_low = gqm_uses_low_operand(command);
      let reads_high = gqm_uses_high_operand(command);
      let writes_low = gqm_returns_low(command);
      let writes_high = gqm_returns_high(command);
      // Unused physical fields are reserved zero so they cannot silently gain
      // a second role in later revisions.
      if (not_bool(reads_low | writes_high) & lane0 != 0b00000) |
          (not_bool(reads_high | writes_low) & lane1 != 0b00000) then
        return ScopedIllegal;
      let queue_needed = unsigned(address_source) >= 24 |
          (reads_low & unsigned(lane0) >= 24) |
          (reads_high & unsigned(lane1) >= 24) |
          unsigned(status_destination) >= 30 |
          (writes_low & unsigned(lane1) >= 30) |
          (writes_high & unsigned(lane0) >= 30);
      if queue_needed & not_bool(scoped_queues_bound(core, agent, invocation)) then
        return ScopedUnimplemented;
      if not_bool(scoped_source_available(address_source)) |
          (reads_low & not_bool(scoped_source_available(lane0))) |
          (reads_high & not_bool(scoped_source_available(lane1))) |
          not_bool(gqm_destination_supported(status_destination)) |
          (writes_low & not_bool(gqm_destination_supported(lane1))) |
          (writes_high & not_bool(gqm_destination_supported(lane0))) then
        return ScopedIllegal;
      let address = read_scoped_reg5(address_source);
      let low_operand = if reads_low then read_scoped_reg5(lane0)
                        else 0x0000_0000_0000_0000;
      let high_operand = if reads_high then read_scoped_reg5(lane1)
                         else 0x0000_0000_0000_0000;
      let request : gqm_request = struct {
        token = gqm_next_token, core = core, agent = agent,
        invocation = invocation, acr = current_acr_id(), command = command,
        shareability = shareability, address = address,
        low_operand = low_operand, high_operand = high_operand,
        acquire = aq == 0b1, release = rl == 0b1,
        source_tpc = tpc, instruction_bytes = instruction_bytes
      };
      gqm_next_token = gqm_next_token + 1;
      gqm_pending = Some(struct {
        request = request, status_destination = status_destination,
        low_destination = if writes_low then Some(lane1) else None(),
        high_destination = if writes_high then Some(lane0) else None(),
        queue_context_required = queue_needed, issued = false
      });
      scalar_extension_pending = true;
      ScopedPrepared
    }
  }
}

function issue_gqm(gm_permits : bool, core : int, agent : int,
    invocation : int) -> option(gqm_request) = {
  match gqm_pending {
    Some(attempt) if gm_permits & not_bool(attempt.issued) &
        attempt.request.core == core & attempt.request.agent == agent &
        attempt.request.invocation == invocation &
        attempt.request.source_tpc == tpc &
        attempt.request.acr == current_acr_id() &
        (not_bool(attempt.queue_context_required) |
         scoped_queues_bound(attempt.request.core, attempt.request.agent,
                             attempt.request.invocation)) => {
      gqm_pending = Some({ attempt with issued = true });
      Some(attempt.request)
    },
    _ => None()
  }
}

function complete_gqm(core : int, agent : int, invocation : int, token : int,
    completion : scoped_memory_completion, fault_address : bits(64),
    status : bits(64), low_data : bits(64), high_data : bits(64)) -> bool = {
  match gqm_pending {
    Some(attempt) if attempt.issued & attempt.request.core == core &
        attempt.request.agent == agent & attempt.request.invocation == invocation &
        attempt.request.token == token &
        attempt.request.source_tpc == tpc &
        attempt.request.acr == current_acr_id() &
        (not_bool(attempt.queue_context_required) |
         scoped_queues_bound(attempt.request.core, attempt.request.agent,
                             attempt.request.invocation)) => {
      if scoped_completion_is_committed(completion) &
          (status[61..13] != sail_zeros(49) | status[63..62] == 0b11 |
           attempt.request.address[5..0] != 0b000000) then
        return false;
      match completion {
        ScopedMemoryBlocked => gqm_pending = Some({ attempt with issued = false }),
        ScopedMemoryCommitted => {
          gqm_pending = None();
          scalar_extension_pending = false;
          // Result order is status, low, high. Aliases therefore retain high;
          // three writes to ->t leave high newest, then low, then status.
          write_scoped_reg5(attempt.status_destination, status);
          match attempt.low_destination {
            Some(destination) => write_scoped_reg5(destination, low_data),
            None() => ()
          };
          match attempt.high_destination {
            Some(destination) => write_scoped_reg5(destination, high_data),
            None() => ()
          };
          tpc = attempt.request.source_tpc +
                (sail_zeros(64) + attempt.request.instruction_bytes)
        },
        ScopedMemoryAlignment => {
          gqm_pending = None();
          scalar_extension_pending = false;
          raise_trap(0b100010, sail_zeros(24), fault_address, 0b0)
        },
        ScopedMemorySecondAlignment => {
          gqm_pending = None();
          scalar_extension_pending = false;
          raise_trap(0b100010, sail_zeros(24), fault_address, 0b0)
        },
        ScopedMemoryPageFault => {
          gqm_pending = None();
          scalar_extension_pending = false;
          trap_data_page_fault(fault_address)
        },
        ScopedMemorySecondPageFault => {
          gqm_pending = None();
          scalar_extension_pending = false;
          trap_data_page_fault(fault_address)
        }
      };
      true
    },
    _ => false
  }
}

function cancel_gqm(core : int, agent : int, invocation : int,
    token : int) -> bool = {
  match gqm_pending {
    Some(attempt) if attempt.request.core == core &
        attempt.request.agent == agent & attempt.request.invocation == invocation &
        attempt.request.token == token => {
      gqm_pending = None();
      scalar_extension_pending = false;
      true
    },
    _ => false
  }
}
