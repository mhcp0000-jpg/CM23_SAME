module mcu_soc #(
  parameter bit PIPELINED = 1'b0,
  parameter logic [31:0] RESET_PC = 32'h8000_0000,
  parameter integer IRQ_SOURCES = 8,
  parameter integer TIMER_TICK_CYCLES = 1,
  parameter bit DEBUG = 1'b0,
  parameter logic [31:0] JTAG_IDCODE = 32'h0000_0001,
  parameter logic [31:0] DEBUG_RAM_BASE = 32'h8000_0000,
  parameter logic [31:0] DEBUG_RAM_BYTES = 32'h0004_0000,
  parameter bit REDIRECT_FETCH = 1'b0,
  parameter bit EARLY_DECODE = 1'b0,
  parameter bit ONEHOT_RF = 1'b0,
  parameter bit EARLY_PMP = 1'b0,
  parameter bit EARLY_CONTROL = 1'b0,
  parameter bit LATCH_OPERANDS = 1'b0
) (
  input  logic clk_i, rst_ni,
  input  logic [IRQ_SOURCES:1] external_irq_i,
  output logic if_valid_o,
  output logic [31:0] if_addr_o,
  input  logic if_ready_i,
  input  logic [31:0] if_data_i,
  input  logic [1:0] if_fault_i,
  output logic d_valid_o, d_write_o,
  output logic [31:0] d_addr_o, d_wdata_o,
  output logic [3:0] d_strb_o,
  output logic [1:0] d_size_o,
  input  logic d_ready_i, d_fault_i,
  input  logic [31:0] d_rdata_i,
  input  logic sram_accept_i, sram_rsp_valid_i, sram_rsp_fault_i,
  input  logic [31:0] sram_rsp_data_i,
  output logic retire_valid_o, trap_valid_o,
  output logic [31:0] retire_pc_o, retire_insn_o, retire_wdata_o,
  output logic [4:0] retire_rd_o,
  output logic [31:0] trap_cause_o,
  input logic jtag_tck_i, jtag_tms_i, jtag_tdi_i,
  output logic jtag_tdo_o, debug_bus_o, ndmreset_o, local_mmio_busy_o
);
  logic core_valid, core_ready, core_fault, clint_selected, plic_selected, word_access;
  logic clint_fault, plic_fault, msip, mtip, meip;
  (* async_reg = "true" *) logic [IRQ_SOURCES:1] irq_sync_ff1, irq_sync_ff2;
  logic [31:0] core_rdata, clint_rdata, plic_rdata;
  logic core_write, dbg_bus_valid, dbg_bus_write, dbg_halt, dbg_resume, dbg_reg_write, dbg_halted;
  logic [31:0] core_addr, core_wdata, dbg_bus_addr, dbg_bus_wdata, dbg_wdata, dbg_rdata;
  logic [3:0] core_strb, dbg_bus_strb;
  logic [1:0] core_size, dbg_bus_size;
  logic [15:0] dbg_reg;
  logic soc_rst_n;
  assign soc_rst_n = rst_ni && !ndmreset_o;

  if (DEBUG) begin : g_debug
    logic dmi_valid;
    logic [6:0] dmi_addr;
    logic [1:0] dmi_op;
    logic [31:0] dmi_wdata, dmi_rdata;
    mcu_jtag_dtm #(.IDCODE(JTAG_IDCODE)) u_dtm (
      .clk_i, .rst_ni, .tck_i(jtag_tck_i), .tms_i(jtag_tms_i), .tdi_i(jtag_tdi_i), .tdo_o(jtag_tdo_o),
      .dmi_valid_o(dmi_valid), .dmi_addr_o(dmi_addr), .dmi_op_o(dmi_op),
      .dmi_wdata_o(dmi_wdata), .dmi_rdata_i(dmi_rdata)
    );
    mcu_debug #(.RAM_BASE(DEBUG_RAM_BASE), .RAM_BYTES(DEBUG_RAM_BYTES)) u_dm (
      .clk_i, .rst_ni, .dmi_valid_i(dmi_valid), .dmi_addr_i(dmi_addr),
      .dmi_op_i(dmi_op), .dmi_wdata_i(dmi_wdata), .dmi_rdata_o(dmi_rdata),
      .halt_o(dbg_halt), .resume_o(dbg_resume), .reg_write_o(dbg_reg_write), .ndmreset_o,
      .reg_o(dbg_reg), .reg_wdata_o(dbg_wdata), .halted_i(dbg_halted), .reg_rdata_i(dbg_rdata),
      .bus_valid_o(dbg_bus_valid), .bus_write_o(dbg_bus_write), .bus_addr_o(dbg_bus_addr),
      .bus_wdata_o(dbg_bus_wdata), .bus_size_o(dbg_bus_size), .bus_strb_o(dbg_bus_strb),
      .bus_ready_i(d_ready_i), .bus_fault_i(d_fault_i), .bus_rdata_i(d_rdata_i),
      .retire_i(retire_valid_o), .trap_i(trap_valid_o), .pc_i(retire_pc_o),
      .insn_i(retire_insn_o), .cause_i(trap_cause_o)
    );
  end else begin : g_no_debug
    assign {jtag_tdo_o, dbg_bus_valid, dbg_bus_write, dbg_halt, dbg_resume, dbg_reg_write} = '0;
    assign ndmreset_o = 0;
    assign {dbg_bus_addr, dbg_bus_wdata, dbg_bus_size, dbg_bus_strb, dbg_reg, dbg_wdata} = '0;
  end

  always_ff @(posedge clk_i) begin
    if (!soc_rst_n) begin
      irq_sync_ff1 <= '0;
      irq_sync_ff2 <= '0;
    end else begin
      irq_sync_ff1 <= external_irq_i;
      irq_sync_ff2 <= irq_sync_ff1;
    end
  end

  assign clint_selected = core_addr[31:16] == 16'h0200;
  assign plic_selected = core_addr[31:22] == 10'h030;
  assign word_access = core_size == 2 && core_addr[1:0] == 0;
  assign d_valid_o = dbg_bus_valid || (core_valid && !clint_selected && !plic_selected);
  assign d_addr_o = dbg_bus_valid ? dbg_bus_addr : core_addr;
  assign d_wdata_o = dbg_bus_valid ? dbg_bus_wdata : core_wdata;
  assign d_write_o = dbg_bus_valid ? dbg_bus_write : core_write;
  assign d_size_o = dbg_bus_valid ? dbg_bus_size : core_size;
  assign d_strb_o = dbg_bus_valid ? dbg_bus_strb : core_strb;
  assign debug_bus_o = dbg_bus_valid;
  assign local_mmio_busy_o = core_valid && (clint_selected || plic_selected);

  always_comb begin
    core_ready = d_ready_i;
    core_fault = d_fault_i;
    core_rdata = d_rdata_i;
    if (clint_selected) begin
      core_ready = 1;
      core_fault = clint_fault || !word_access;
      core_rdata = clint_rdata;
    end else if (plic_selected) begin
      core_ready = 1;
      core_fault = plic_fault || !word_access;
      core_rdata = plic_rdata;
    end
  end

  mcu_clint #(.TICK_CYCLES(TIMER_TICK_CYCLES)) u_clint (
    .clk_i, .rst_ni(soc_rst_n), .access_i(core_valid && clint_selected && word_access),
    .write_i(core_write), .offset_i(core_addr[15:0]), .wdata_i(core_wdata),
    .rdata_o(clint_rdata), .fault_o(clint_fault), .msip_o(msip), .mtip_o(mtip)
  );
  mcu_plic #(.SOURCES(IRQ_SOURCES)) u_plic (
    .clk_i, .rst_ni(soc_rst_n), .access_i(core_valid && plic_selected && word_access),
    .write_i(core_write), .offset_i(core_addr[21:0]), .wdata_i(core_wdata),
    .source_i(irq_sync_ff2), .rdata_o(plic_rdata), .fault_o(plic_fault), .meip_o(meip)
  );
  mcu_core #(.RESET_PC(RESET_PC), .PIPELINED(PIPELINED), .DEBUG(DEBUG),
             .REDIRECT_FETCH(REDIRECT_FETCH), .EARLY_DECODE(EARLY_DECODE), .ONEHOT_RF(ONEHOT_RF),
             .EARLY_PMP(EARLY_PMP), .EARLY_CONTROL(EARLY_CONTROL), .LATCH_OPERANDS(LATCH_OPERANDS)) u_core (
    .clk_i, .rst_ni(soc_rst_n), .if_valid_o, .if_addr_o, .if_ready_i, .if_data_i, .if_fault_i,
    .d_valid_o(core_valid), .d_write_o(core_write), .d_addr_o(core_addr),
    .d_wdata_o(core_wdata), .d_strb_o(core_strb), .d_size_o(core_size),
    .d_ready_i(core_ready), .d_fault_i(core_fault), .d_rdata_i(core_rdata),
    .sram_accept_i(sram_accept_i && !clint_selected && !plic_selected),
    .sram_rsp_valid_i, .sram_rsp_fault_i, .sram_rsp_data_i,
    .irq_software_i(msip), .irq_timer_i(mtip), .irq_external_i(meip),
    .retire_valid_o, .trap_valid_o, .retire_pc_o, .retire_insn_o, .retire_wdata_o,
    .retire_rd_o, .trap_cause_o, .dbg_halt_i(dbg_halt), .dbg_resume_i(dbg_resume),
    .dbg_reg_write_i(dbg_reg_write), .dbg_reg_i(dbg_reg), .dbg_wdata_i(dbg_wdata),
    .dbg_halted_o(dbg_halted), .dbg_rdata_o(dbg_rdata)
  );
endmodule
