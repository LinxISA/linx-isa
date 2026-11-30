$include "../model/linxisa_v0591.sail"

function main() : unit -> unit = {
  pc = 0x0000_0000_0000_1000;
  decode_execute32(0x0000_1001); // establish a retiring Standard block
  decode_execute32(0x0000_5001); // BSTART.STD IND
  assert(last_e == 0b0 & ssr_lb0 == 0x0000_0000_0000_0001 & ssr_lb1 == 0x0000_0000_0000_0001 & ssr_lb2 == 0x0000_0000_0000_0001);
  write_reg5(0b00001, 0x0000_0000_0001_0002);
  let addr = tpc;
  decode_execute32(0x0000_8043); // B.DIM r1,0,->LB0
  assert(last_e == 0b0 & ssr_lb0 == 0x0000_0000_0000_0002 & tpc == addr + 4);
  decode_execute16(0x00fc); // C.B.DIMI 3,->LB0
  assert(last_e == 0b1 & last_trapnum == trapnum_block_trap());
  assert(last_traparg0 == addr + 4 & tpc == addr + 4 & ssr_lb0 == 0x0000_0000_0000_0002);
  last_e = 0b0;
  decode_execute16(0x403c); // explicit zero, LB1
  decode_execute32(0x0000_a043); // LB2
  assert(last_e == 0b0 & ssr_lb1 == 0x0000_0000_0000_0000 & ssr_lb2 == 0x0000_0000_0000_0002 & tpc == addr + 10);
  decode_execute32(0x0000_9043); // duplicate LB1 via the other width
  assert(last_e == 0b1 & ssr_lb1 == 0x0000_0000_0000_0000 & last_trapnum == trapnum_block_trap());
  last_e = 0b0;
  decode_execute32(0x0000_0001); // commit the IND before fetching its successor
  decode_execute32(0x0000_1001); // new header, all dimensions omitted
  assert(last_e == 0b0 & ssr_lb0 == 0x0000_0000_0000_0001 & ssr_lb1 == 0x0000_0000_0000_0001 & ssr_lb2 == 0x0000_0000_0000_0001);
  let start_pc = tpc;
  decode_execute16(0xc03c); // reserved selector 3
  assert(last_e == 0b1 & last_trapnum == trapnum_illegal_inst());
  assert(bdesc_dim_written == 0b000 & tpc == start_pc);
  last_e = 0b0;
  decode_execute32(0x000c_0043); // reserved GPR selector 24
  assert(last_e == 0b1 & last_trapnum == trapnum_illegal_inst());
  assert(bdesc_dim_written == 0b000 & tpc == start_pc);
  last_e = 0b0;
  decode_execute32(0x0000_0015); // ADDI begins the body
  decode_execute16(0x003c);
  assert(last_e == 0b1 & last_trapnum == trapnum_block_trap() & ssr_lb0 == 0x0000_0000_0000_0001);
  last_e = 0b0;
  decode_execute32(0x0000_0001); // BSTOP
  assert(not_bool(barg_valid));
  decode_execute32(0x0000_8043);
  assert(last_e == 0b1 & last_trapnum == trapnum_block_trap() & ssr_lb0 == 0x0000_0000_0000_0001)
}
