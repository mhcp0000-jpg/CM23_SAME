module pmp_equivalence #(parameter integer ENTRIES = 2) (
  input logic [ENTRIES*8-1:0] cfg,
  input logic [ENTRIES*30-1:0] bounds,
  input logic [31:0] address,
  input logic [1:0] size,
  input logic [2:0] access,
  input logic machine
);
  logic allow, reference_allow, found;
  logic [32:0] first_byte, end_byte;
  mcu_pmp #(.PMP_ENTRIES(ENTRIES), .CHECK_PORTS(1)) dut (
    .pmpcfg_i(cfg), .pmpaddr_i(bounds), .check_valid_i(1'b1),
    .check_address_i(address), .check_size_i({1'b0, size}), .check_access_i(access),
    .check_machine_i(machine), .allow_o(allow), .matched_o(), .fault_address_o()
  );

  // Decode by isolating the first zero and forming a natural-alignment mask.
  // This intentionally uses a different arithmetic formulation from the RTL.
  always_comb begin
    first_byte = {1'b0, address};
    end_byte = first_byte + (33'd1 << size);
    found = 0;
    reference_allow = machine && end_byte <= 33'h1_0000_0000;
    for (int index = 0; index < ENTRIES; index++) begin
      logic [7:0] setting;
      logic [29:0] word_addr, preceding, first_zero;
      logic [32:0] low, high, length;
      setting = cfg[8*index +: 8];
      word_addr = bounds[30*index +: 30];
      preceding = index == 0 ? 30'b0 : bounds[30*(index-1) +: 30];
      first_zero = ~word_addr & (word_addr + 30'd1);
      length = first_zero == 0 ? 33'h1_0000_0000 : {first_zero, 3'b000};
      low = 0;
      high = 0;
      case (setting[4:3])
        1: begin
          low = {1'b0, preceding, 2'b00};
          high = {1'b0, word_addr, 2'b00};
        end
        2: begin
          low = {1'b0, word_addr, 2'b00};
          high = low + 33'd4;
        end
        3: begin
          low = {1'b0, word_addr, 2'b00} & ~(length - 1'b1);
          high = low + length;
        end
        default: ;
      endcase
      if (!found && high > low && first_byte < high && end_byte > low) begin
        found = 1;
        reference_allow = first_byte >= low && end_byte <= high &&
                          ((machine && !setting[7]) ||
                           ((setting[2:0] & access) == access && setting[1:0] != 2'b10));
      end
    end
    assert (allow == reference_allow);
  end
endmodule
