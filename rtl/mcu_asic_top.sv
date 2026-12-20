module mcu_asic_top #(
  parameter bit DEBUG = 1'b0,
  parameter logic [31:0] JTAG_IDCODE = 32'h0000_0001,
  parameter integer IRQ_SOURCES = 8,
  parameter integer TIMER_TICK_CYCLES = 1,
  parameter integer ROM_BYTES = 4096,
  parameter integer RAM_BYTES = 65536,
  parameter ROM_INIT = "",
  parameter bit FETCH_BUFFER = 1'b1,
  parameter bit PREFETCH = 1'b1,
  parameter bit REDIRECT_FETCH = 1'b1,
  parameter bit WIDE_FETCH = 1'b1,
  parameter bit EARLY_DECODE = 1'b1,
  parameter int FETCH_LINES = 16,
  parameter bit ONEHOT_RF = 1'b0,
  parameter bit ROM_ADDR_REG = 1'b1,
  parameter bit EARLY_PMP = 1'b0,
  parameter bit EARLY_CONTROL = 1'b1,
  parameter bit LATCH_OPERANDS = 1'b1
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
  logic if_valid, if_ready, d_valid, d_write, d_ready, d_fault, mmio_busy;
  logic [31:0] if_addr, if_data, d_addr, d_wdata, d_rdata;
  logic [1:0] if_fault;
  logic [3:0] d_strb;

  mcu_soc #(
    .PIPELINED(1'b0), .RESET_PC(ROM_BASE), .DEBUG(DEBUG), .JTAG_IDCODE(JTAG_IDCODE),
    .IRQ_SOURCES(IRQ_SOURCES), .TIMER_TICK_CYCLES(TIMER_TICK_CYCLES),
    .DEBUG_RAM_BASE(RAM_BASE), .DEBUG_RAM_BYTES(RAM_BYTES),
    .REDIRECT_FETCH(REDIRECT_FETCH), .EARLY_DECODE(EARLY_DECODE), .ONEHOT_RF(ONEHOT_RF),
    .EARLY_PMP(EARLY_PMP), .EARLY_CONTROL(EARLY_CONTROL), .LATCH_OPERANDS(LATCH_OPERANDS)
  ) u_soc (
    .clk_i, .rst_ni, .external_irq_i,
    .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
    .if_data_i(if_data), .if_fault_i(if_fault),
    .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr), .d_wdata_o(d_wdata),
    .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready), .d_fault_i(d_fault), .d_rdata_i(d_rdata),
    .sram_accept_i(1'b0), .sram_rsp_valid_i(1'b0), .sram_rsp_fault_i(1'b0), .sram_rsp_data_i(32'b0),
    .retire_valid_o, .trap_valid_o, .retire_pc_o, .retire_insn_o, .retire_wdata_o,
    .retire_rd_o, .trap_cause_o, .jtag_tck_i, .jtag_tms_i, .jtag_tdi_i, .jtag_tdo_o,
    .debug_bus_o(), .ndmreset_o, .local_mmio_busy_o(mmio_busy)
  );

  mcu_shared_memory #(
    .ROM_BASE(ROM_BASE), .RAM_BASE(RAM_BASE), .ROM_BYTES(ROM_BYTES),
    .RAM_BYTES(RAM_BYTES), .ROM_INIT(ROM_INIT), .FETCH_BUFFER(FETCH_BUFFER),
    .PREFETCH(PREFETCH), .WIDE_FETCH(WIDE_FETCH), .FETCH_LINES(FETCH_LINES),
    .ROM_ADDR_REG(ROM_ADDR_REG)
  ) u_memory (
    .clk_i, .rst_ni(rst_ni && !ndmreset_o),
    .if_valid_i(if_valid), .if_addr_i(if_addr), .if_ready_o(if_ready),
    .if_data_o(if_data), .if_fault_o(if_fault),
    .d_valid_i(d_valid), .d_write_i(d_write), .mmio_busy_i(mmio_busy), .d_addr_i(d_addr), .d_wdata_i(d_wdata),
    .d_strb_i(d_strb), .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata)
  );
endmodule
