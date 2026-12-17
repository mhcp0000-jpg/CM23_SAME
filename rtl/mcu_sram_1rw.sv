module mcu_sram_1rw #(
  parameter integer WORDS = 4096,
  localparam integer ADDR_BITS = $clog2(WORDS)
) (
  input  logic clk_i,
  input  logic en_i, write_i,
  input  logic [ADDR_BITS-1:0] addr_i,
  input  logic [31:0] wdata_i,
  input  logic [3:0] wstrb_i,
  output logic [31:0] rdata_o
);
`ifdef MCU_ASIC_SRAM
  initial if (WORDS != 4096) $fatal(1, "ASIC SRAM bank must be 4096x32");
  mcu_sram_macro_4096x32 u_macro (.*);
`else
  logic [31:0] mem [0:WORDS-1];
  always_ff @(posedge clk_i) begin
    if (en_i) begin
      if (write_i) begin
        for (int lane = 0; lane < 4; lane++)
          if (wstrb_i[lane]) mem[addr_i][8*lane +: 8] <= wdata_i[8*lane +: 8];
      end else begin
        rdata_o <= mem[addr_i];
      end
    end
  end
`endif
endmodule

`ifdef MCU_ASIC_SRAM
(* blackbox *)
module mcu_sram_macro_4096x32 (
  input  logic clk_i,
  input  logic en_i, write_i,
  input  logic [11:0] addr_i,
  input  logic [31:0] wdata_i,
  input  logic [3:0] wstrb_i,
  output logic [31:0] rdata_o
);
endmodule
`endif
