// Test platform memory 0x8000..0x80ff, addressable as 32 XLEN words.
// Only this fixture chooses descriptor offsets and the slot base Q+64.
// Its private qdat value 11 means one 16-byte low/high pair. PTO issue 437
// did not assign that meaning, so this encoding is never exported as an ABI.
// No queue state exists outside the mapped memory.
register gqm_fixture_memory : vector(32, bits(64)) = vector_init(32, sail_zeros(64))
register gqm_fixture_fault_address : option(bits(64)) = None()

function fixture_mapped(a : bits(64)) -> bool = {
  let injected : bool = match gqm_fixture_fault_address {
    Some(fault) => fault == a,
    None() => false
  };
  not_bool(injected) & (unsigned(a) >= 32768) &
  (unsigned(a) <= 33016) & (a[2..0] == 0b000)
}

function fixture_read64(a : bits(64)) -> bits(64) = {
  assert(fixture_mapped(a));
  gqm_fixture_memory[unsigned(a[7..3])]
}

function fixture_write64(a : bits(64), word : bits(64)) -> unit = {
  assert(fixture_mapped(a));
  gqm_fixture_memory = vector_update(gqm_fixture_memory, unsigned(a[7..3]), word)
}

function gqm_test_status(code : bits(2), value : int) -> bits(64) =
  (code @ sail_zeros(62)) | (sail_zeros(64) + value)

function fixture_header(capacity : int, state : bits(2), head : int, tail : int) -> bits(64) =
  sail_zeros(33) @ (sail_zeros(9) + capacity) @ 0b11 @ state @ (sail_zeros(9) + head) @ (sail_zeros(9) + tail)

function fixture_occupied(header : bits(64)) -> int = {
  let capacity = unsigned(header[30..22]);
  let head = unsigned(header[17..9]);
  let tail = unsigned(header[8..0]);
  if header[19..18] == 0b01 then capacity
  else if tail >= head then tail - head else capacity - head + tail
}

function gqm_fixture_complete(request : gqm_request) -> bool = {
  let q = request.address;
  if q[5..0] != 0b000000 then return complete_gqm(request.core, request.agent, request.invocation, request.token,
    ScopedMemoryAlignment, q, sail_zeros(64), sail_zeros(64), sail_zeros(64));
  if not_bool(fixture_mapped(q)) then return complete_gqm(request.core, request.agent, request.invocation, request.token,
    ScopedMemoryPageFault, q, sail_zeros(64), sail_zeros(64), sail_zeros(64));

  let old = fixture_read64(q);
  let cap = unsigned(old[30..22]);
  let head = unsigned(old[17..9]);
  let tail = unsigned(old[8..0]);
  let used = fixture_occupied(old);
  let state = old[19..18];
  let valid = (cap > 0) & (head < cap) & (tail < cap) & (old[21..20] == 0b11) &
              (state != 0b11) & ((head == tail) == (state != 0b00));
  var new_header : option(bits(64)) = None();
  var low_write : option((bits(64), bits(64))) = None();
  var high_write : option((bits(64), bits(64))) = None();
  var result : bits(64) = sail_zeros(64);
  var low_data : bits(64) = sail_zeros(64);
  var high_data : bits(64) = sail_zeros(64);
  match request.command {
    GqmInit => {
      let capacity = unsigned(request.low_operand[8..0]);
      if capacity == 0 then result = gqm_test_status(0b10, 0)
      else {
        new_header = Some(fixture_header(capacity, 0b10, 0, 0));
        result = gqm_test_status(0b00, capacity * 16)
      }
    },
    _ if not_bool(valid) => result = gqm_test_status(0b10, 0),
    GqmPush => {
      if used == cap then result = gqm_test_status(0b01, 0)
      else {
        let low : bits(64) = q + (64 + 16 * tail);
        let high : bits(64) = low + 8;
        if not_bool(fixture_mapped(low)) then return complete_gqm(
          request.core, request.agent, request.invocation, request.token,
          ScopedMemoryPageFault, low, sail_zeros(64),
          sail_zeros(64), sail_zeros(64));
        if not_bool(fixture_mapped(high)) then return complete_gqm(
          request.core, request.agent, request.invocation, request.token,
          ScopedMemorySecondPageFault, high, sail_zeros(64),
          sail_zeros(64), sail_zeros(64));
        let next_tail = if tail + 1 == cap then 0 else tail + 1;
        low_write = Some((low, request.low_operand));
        high_write = Some((high, request.high_operand));
        new_header = Some(fixture_header(cap, if next_tail == head then 0b01 else 0b00,
                                         head, next_tail));
        result = gqm_test_status(0b00, cap - used - 1)
      }
    },
    GqmPop => {
      if used == 0 then result = gqm_test_status(0b01, 0)
      else {
        let low : bits(64) = q + (64 + 16 * head);
        let high : bits(64) = low + 8;
        if not_bool(fixture_mapped(low)) then return complete_gqm(
          request.core, request.agent, request.invocation, request.token,
          ScopedMemoryPageFault, low, sail_zeros(64),
          sail_zeros(64), sail_zeros(64));
        if not_bool(fixture_mapped(high)) then return complete_gqm(
          request.core, request.agent, request.invocation, request.token,
          ScopedMemorySecondPageFault, high, sail_zeros(64),
          sail_zeros(64), sail_zeros(64));
        low_data = fixture_read64(low);
        high_data = fixture_read64(high);
        let next_head = if head + 1 == cap then 0 else head + 1;
        new_header = Some(fixture_header(cap, if next_head == tail then 0b10 else 0b00,
                                         next_head, tail));
        result = gqm_test_status(0b00, used - 1)
      }
    },
    GqmRemaining => {
      low_data = sail_zeros(64) + (cap - used);
      result = gqm_test_status(0b00, cap - used)
    }
  };
  // A stale or blocked request cannot publish a memory update. A successful
  // step commits the validated status/data and staged memory effects together.
  if not_bool(complete_gqm(request.core, request.agent, request.invocation,
      request.token, ScopedMemoryCommitted, q, result, low_data, high_data)) then
    return false;
  match low_write { Some((a, v)) => fixture_write64(a, v), None() => () };
  match high_write { Some((a, v)) => fixture_write64(a, v), None() => () };
  match new_header { Some(v) => fixture_write64(q, v), None() => () };
  true
}
