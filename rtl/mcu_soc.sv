module mcu_soc #(
  parameter bit PIPELINED = 1'b0,
  parameter logic [31:0] RESET_PC = 32'h8000_0000,
  parameter integer IRQ_SOURCES = 8,
  parameter integer TIMER_TICK_CYCLES = 1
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
  output logic [31:0] trap_cause_o
);
  logic core_valid, core_ready, core_fault, clint_selected, plic_selected, word_access;
  logic clint_fault, plic_fault, msip, mtip, meip;
  (* async_reg = "true" *) logic [IRQ_SOURCES:1] irq_sync_ff1, irq_sync_ff2;
  logic [31:0] core_rdata, clint_rdata, plic_rdata;

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      irq_sync_ff1 <= '0;
      irq_sync_ff2 <= '0;
    end else begin
      irq_sync_ff1 <= external_irq_i;
      irq_sync_ff2 <= irq_sync_ff1;
    end
  end

  assign clint_selected = d_addr_o[31:16] == 16'h0200;
  assign plic_selected = d_addr_o[31:22] == 10'h030;
  assign word_access = d_size_o == 2 && d_addr_o[1:0] == 0;
  assign d_valid_o = core_valid && !clint_selected && !plic_selected;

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
    .clk_i, .rst_ni, .access_i(core_valid && clint_selected && word_access),
    .write_i(d_write_o), .offset_i(d_addr_o[15:0]), .wdata_i(d_wdata_o),
    .rdata_o(clint_rdata), .fault_o(clint_fault), .msip_o(msip), .mtip_o(mtip)
  );
  mcu_plic #(.SOURCES(IRQ_SOURCES)) u_plic (
    .clk_i, .rst_ni, .access_i(core_valid && plic_selected && word_access),
    .write_i(d_write_o), .offset_i(d_addr_o[21:0]), .wdata_i(d_wdata_o),
    .source_i(irq_sync_ff2), .rdata_o(plic_rdata), .fault_o(plic_fault), .meip_o(meip)
  );
  mcu_core #(.RESET_PC(RESET_PC), .PIPELINED(PIPELINED)) u_core (
    .clk_i, .rst_ni, .if_valid_o, .if_addr_o, .if_ready_i, .if_data_i, .if_fault_i,
    .d_valid_o(core_valid), .d_write_o, .d_addr_o, .d_wdata_o, .d_strb_o, .d_size_o,
    .d_ready_i(core_ready), .d_fault_i(core_fault), .d_rdata_i(core_rdata),
    .sram_accept_i(sram_accept_i && !clint_selected && !plic_selected),
    .sram_rsp_valid_i, .sram_rsp_fault_i, .sram_rsp_data_i,
    .irq_software_i(msip), .irq_timer_i(mtip), .irq_external_i(meip),
    .retire_valid_o, .trap_valid_o, .retire_pc_o, .retire_insn_o, .retire_wdata_o,
    .retire_rd_o, .trap_cause_o
  );
endmodule
