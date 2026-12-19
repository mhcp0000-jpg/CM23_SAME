module pmp_aligned_equivalence #(
  parameter integer PADDR_WIDTH = 32,
  parameter integer PMP_ENTRIES = 2
) (
  input logic [PMP_ENTRIES*8-1:0] cfg_i,
  input logic [PMP_ENTRIES*(PADDR_WIDTH-2)-1:0] addr_i,
  input logic [PADDR_WIDTH-1:0] check_i,
  input logic [2:0] size_i, access_i,
  input logic machine_i, valid_i
);
  logic allow_ref, allow_fast, matched_ref, matched_fast;
  mcu_pmp #(.PADDR_WIDTH(PADDR_WIDTH), .PMP_ENTRIES(PMP_ENTRIES), .CHECK_PORTS(1)) u_ref (
    .pmpcfg_i(cfg_i), .pmpaddr_i(addr_i), .check_valid_i(valid_i),
    .check_address_i(check_i), .check_size_i(size_i), .check_access_i(access_i),
    .check_machine_i(machine_i), .allow_o(allow_ref), .matched_o(matched_ref), .fault_address_o()
  );
  mcu_pmp #(.PADDR_WIDTH(PADDR_WIDTH), .PMP_ENTRIES(PMP_ENTRIES), .CHECK_PORTS(1),
            .NATURAL_WORD_ACCESS(1)) u_fast (
    .pmpcfg_i(cfg_i), .pmpaddr_i(addr_i), .check_valid_i(valid_i),
    .check_address_i(check_i), .check_size_i(size_i), .check_access_i(access_i),
    .check_machine_i(machine_i), .allow_o(allow_fast), .matched_o(matched_fast), .fault_address_o()
  );
  always_comb begin
    assume (size_i <= 2);
    assume ((check_i & ((PADDR_WIDTH'(1) << size_i) - 1'b1)) == 0);
    assert (allow_ref == allow_fast && matched_ref == matched_fast);
  end
endmodule

// Prove the membership identity over arbitrary word-aligned exclusive bounds,
// including the top of the 32-bit address space. It applies to each decoded
// PMP entry independently of its index or TOR/NA4/NAPOT mode.
module pmp_aligned_bounds (
  input logic [30:0] low_words_i, high_words_i,
  input logic [31:0] address_i,
  input logic [2:0] size_i
);
  logic [32:0] region_low, region_high, access_low, access_high;
  logic generic_overlap, generic_full, point_match;
  assign region_low = {low_words_i, 2'b00};
  assign region_high = {high_words_i, 2'b00};
  assign access_low = {1'b0, address_i};
  assign access_high = access_low + (33'd1 << size_i);
  assign generic_overlap = region_high > region_low &&
                           access_low < region_high && access_high > region_low;
  assign generic_full = generic_overlap && access_low >= region_low &&
                        access_high <= region_high && access_high <= 33'h100000000;
  assign point_match = access_low >= region_low && access_low < region_high;
  always_comb begin
    assume (low_words_i <= 31'h40000000 && high_words_i <= 31'h40000000);
    assume (size_i <= 2);
    assume ((address_i & ((32'd1 << size_i) - 1'b1)) == 0);
    assert (access_high <= 33'h100000000);
    assert (generic_overlap == point_match && generic_full == point_match);
  end
endmodule
