// All three real PMP access ports share the eight arbitrary 32-bit entries.
// Legal naturally aligned requests must match the generic range decoder.
// Misaligned/oversize requests are denied, and disabled requests are inert.
module pmp_threeport_equivalence (
  input logic [63:0] cfg_i,
  input logic [239:0] addr_i,
  input logic [2:0][31:0] check_i,
  input logic [2:0][2:0] size_i, access_i,
  input logic [2:0] machine_i, valid_i
);
  logic [2:0] allow_ref, allow_fast, matched_ref, matched_fast;
  logic [2:0][31:0] fault_ref, fault_fast;
  mcu_pmp #(.CHECK_PORTS(3)) reference (
    .pmpcfg_i(cfg_i), .pmpaddr_i(addr_i), .check_valid_i(valid_i),
    .check_address_i(check_i), .check_size_i(size_i), .check_access_i(access_i),
    .check_machine_i(machine_i), .allow_o(allow_ref), .matched_o(matched_ref), .fault_address_o(fault_ref));
  mcu_pmp #(.CHECK_PORTS(3), .NATURAL_WORD_ACCESS(1)) optimized (
    .pmpcfg_i(cfg_i), .pmpaddr_i(addr_i), .check_valid_i(valid_i),
    .check_address_i(check_i), .check_size_i(size_i), .check_access_i(access_i),
    .check_machine_i(machine_i), .allow_o(allow_fast), .matched_o(matched_fast), .fault_address_o(fault_fast));
  for (genvar p = 0; p < 3; p++) begin : g_request
    wire legal_access = (size_i[p] <= 2) && ((check_i[p] & ((32'd1 << size_i[p]) - 1'b1)) == 0);
    always_comb begin
      assert (fault_fast[p] == check_i[p] && fault_ref[p] == check_i[p]);
      if (!valid_i[p]) assert (allow_fast[p] && !matched_fast[p]);
      else if (!legal_access) assert (!allow_fast[p] && !matched_fast[p]);
      else assert (allow_ref[p] == allow_fast[p] && matched_ref[p] == matched_fast[p]);
    end
  end
endmodule
