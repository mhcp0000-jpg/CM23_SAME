module mcu_platform #(
  parameter bit PIPELINED = 1'b1,
  parameter bit DEBUG = 1'b0,
  parameter logic [31:0] JTAG_IDCODE = 32'h0000_0001,
  parameter integer IRQ_SOURCES = 8,
  parameter integer TIMER_TICK_CYCLES = 1,
  parameter integer ROM_BYTES = 4096,
  parameter integer RAM_BYTES = 65536,
  parameter ROM_INIT = ""
) (
  input logic clk_i, rst_ni,
  input logic [IRQ_SOURCES:1] external_irq_i,
  input logic jtag_tck_i, jtag_tms_i, jtag_tdi_i,
  output logic jtag_tdo_o, ndmreset_o,
  output logic retire_valid_o, trap_valid_o,
  output logic [31:0] retire_pc_o, retire_insn_o, retire_wdata_o,
  output logic [4:0] retire_rd_o,
  output logic [31:0] trap_cause_o
);
  localparam logic [31:0] ROM_BASE = 32'h0001_0000;
  localparam logic [31:0] RAM_BASE = 32'h8000_0000;
  logic if_valid, if_ready;
  logic [31:0] if_addr, if_data;
  logic [1:0] if_fault;
  logic d_valid, d_write, d_ready, d_fault, debug_bus;
  logic [31:0] d_addr, d_wdata, d_rdata;
  logic [3:0] d_strb;
  logic sram_accept, sram_rsp_valid;
  logic [31:0] sram_rsp_data;

  mcu_soc #(
    .PIPELINED(PIPELINED), .RESET_PC(ROM_BASE), .IRQ_SOURCES(IRQ_SOURCES),
    .TIMER_TICK_CYCLES(TIMER_TICK_CYCLES), .DEBUG(DEBUG), .JTAG_IDCODE(JTAG_IDCODE),
    .DEBUG_RAM_BASE(RAM_BASE), .DEBUG_RAM_BYTES(RAM_BYTES)
  ) u_soc (
    .clk_i, .rst_ni, .external_irq_i,
    .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
    .if_data_i(if_data), .if_fault_i(if_fault),
    .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr), .d_wdata_o(d_wdata),
    .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready), .d_fault_i(d_fault), .d_rdata_i(d_rdata),
    .sram_accept_i(sram_accept), .sram_rsp_valid_i(sram_rsp_valid), .sram_rsp_fault_i(1'b0),
    .sram_rsp_data_i(sram_rsp_data),
    .retire_valid_o, .trap_valid_o, .retire_pc_o, .retire_insn_o, .retire_wdata_o,
    .retire_rd_o, .trap_cause_o, .jtag_tck_i, .jtag_tms_i, .jtag_tdi_i, .jtag_tdo_o,
    .debug_bus_o(debug_bus), .ndmreset_o, .local_mmio_busy_o()
  );

  mcu_boot_memory #(
    .PIPELINED(PIPELINED), .ROM_BASE(ROM_BASE), .RAM_BASE(RAM_BASE),
    .ROM_BYTES(ROM_BYTES), .RAM_BYTES(RAM_BYTES), .ROM_INIT(ROM_INIT)
  ) u_memory (
    .clk_i, .rst_ni(rst_ni && !ndmreset_o), .if_valid_i(if_valid), .if_addr_i(if_addr),
    .if_ready_o(if_ready), .if_data_o(if_data), .if_fault_o(if_fault),
    .d_valid_i(d_valid), .d_write_i(d_write), .d_addr_i(d_addr), .d_strb_i(d_strb),
    .d_wdata_i(d_wdata), .debug_bus_i(debug_bus),
    .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata),
    .sram_accept_o(sram_accept), .sram_rsp_valid_o(sram_rsp_valid), .sram_rsp_data_o(sram_rsp_data)
  );
endmodule
