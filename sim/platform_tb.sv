module platform_tb;
  parameter bit PIPELINED = 1;
  logic clk = 0, rst_n = 1, external_irq = 0;
  logic tck = 0, tms = 1, tdi = 0, tdo;
  logic boot_pass = 0;
  logic retire, trap;
  logic [31:0] pc, cause;
  logic seen_sram = 0, seen_software = 0, seen_timer = 0, seen_external = 0;
  logic seen_load_fault = 0, seen_store_fault = 0;
  integer split_reads = 0;
  always #5 clk = !clk;

  `ifdef ASIC_PLATFORM_TEST
  mcu_asic_top #(
    .DEBUG(1), .IRQ_SOURCES(1), .ROM_BYTES(1024), .RAM_BYTES(1024),
  `else
  mcu_platform #(
    .PIPELINED(PIPELINED), .DEBUG(1), .IRQ_SOURCES(1), .ROM_BYTES(1024), .RAM_BYTES(1024),
  `endif
    .ROM_INIT("build/platform/boot.hex")
  ) dut (
    .clk_i(clk), .rst_ni(rst_n), .external_irq_i(external_irq),
    .jtag_tck_i(tck), .jtag_tms_i(tms), .jtag_tdi_i(tdi),
    .jtag_tdo_o(tdo), .ndmreset_o(), .retire_valid_o(retire), .trap_valid_o(trap),
    .retire_pc_o(pc), .retire_insn_o(), .retire_wdata_o(), .retire_rd_o(), .trap_cause_o(cause)
  );

  initial begin
    #1 rst_n = 0;
    #21 rst_n = 1;
    #100000 $fatal(1, "platform timeout PC %h cause %h", pc, cause);
  end

  `include "sim/jtag_tasks.svh"

  logic [31:0] value;
`ifdef ASIC_PLATFORM_TEST
  logic read_was_accepted = 0;
  always @(posedge clk) if (rst_n) begin
    if (read_was_accepted && (!dut.d_ready || dut.d_fault))
      $fatal(1, "ASIC data read missed its one-cycle response");
    if ((dut.u_memory.take_data || dut.mmio_busy) && dut.u_memory.take_fetch)
      $fatal(1, "ASIC shared bus issued two requests");
    read_was_accepted <= dut.u_memory.take_data && !dut.d_write;
  end
`endif
  initial begin
    wait (boot_pass);
    repeat (6) tick(1);
    tick(0);
    select_ir(17);
    wr(7'h10, 1);
    wr(7'h10, 32'h8000_0001);
    rd(7'h11, value);
    if (value[9:8] !== 3) $fatal(1, "JTAG failed to halt the platform");
    wr(7'h38, 32'h0014_0000);
    wr(7'h39, 32'h8000_0000);
    rd(7'h3c, value);
    if (value !== 32'habcd_8578) $fatal(1, "JTAG SRAM read %h", value);
    wr(7'h3c, 32'h1357_2468);
    wr(7'h39, 32'h8000_0000);
    rd(7'h3c, value);
    if (value !== 32'h1357_2468) $fatal(1, "JTAG SRAM write %h", value);
    $display("PASS ROM boot, SRAM fetch/data, CLINT/PLIC IRQ, faults and JTAG SRAM. PIPELINED=%0d", PIPELINED);
    $finish;
  end

  always @(posedge clk) if (rst_n) begin
    if (retire && pc == 32'h8000_0022) seen_sram <= 1;
    if (trap && cause == 32'h8000_0003) seen_software <= 1;
    if (trap && cause == 32'h8000_0007) seen_timer <= 1;
    if (trap && cause == 32'h8000_000b) seen_external <= 1;
    if (trap && cause == 5) seen_load_fault <= 1;
    if (trap && cause == 7) seen_store_fault <= 1;
    `ifndef ASIC_PLATFORM_TEST
    if (dut.sram_accept) split_reads <= split_reads + 1;
    `endif
    if (dut.d_valid && dut.d_write && dut.d_ready && dut.d_addr == 32'h8000_0008) begin
      case (dut.d_wdata)
        0: external_irq <= 0;
        2: external_irq <= 1;
        1: begin
          if (!(seen_sram && seen_software && seen_timer && seen_external && seen_load_fault && seen_store_fault))
            $fatal(1, "firmware exited before completing all checks");
          if (PIPELINED && split_reads < 3) $fatal(1, "SRAM split requests missing");
          boot_pass <= 1;
        end
        default: $fatal(1, "firmware failure PC %h result %h", pc, dut.d_wdata);
      endcase
    end
  end
endmodule
