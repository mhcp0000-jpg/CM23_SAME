// Functional simulation model for the four black boxes in the ASIC netlist.
module mcu_sram_macro_4096x32 (
  input logic clk_i, en_i, write_i,
  input logic [11:0] addr_i,
  input logic [31:0] wdata_i,
  input logic [3:0] wstrb_i,
  output logic [31:0] rdata_o
);
  mcu_sram_1rw #(.WORDS(4096)) u_model (.*);
endmodule
