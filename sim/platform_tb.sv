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
    #500000 $fatal(1, "platform timeout PC %h cause %h", pc, cause);
  end

  `include "sim/jtag_tasks.svh"

  logic [31:0] value;
`ifdef ASIC_PLATFORM_TEST
  task automatic write_reg(input logic [15:0] addr, input logic [31:0] data);
    wr(7'h04, data);
    wr(7'h17, {16'h0023, addr});
  endtask
  task automatic expect_reg(input logic [15:0] addr, input logic [31:0] expected);
    logic [31:0] sampled;
    wr(7'h17, {16'h0022, addr});
    rd(7'h04, sampled);
    if (sampled !== expected) $fatal(1, "debug register %h expected %h got %h", addr, expected, sampled);
  endtask
  task automatic write_word(input logic [31:0] addr, input logic [31:0] data);
    wr(7'h39, addr);
    wr(7'h3c, data);
  endtask
  task automatic expect_word(input logic [31:0] addr, input logic [31:0] expected);
    logic [31:0] sampled;
    wr(7'h39, addr);
    rd(7'h3c, sampled);
    if (sampled !== expected) $fatal(1, "debug memory %h expected %h got %h", addr, expected, sampled);
  endtask
  logic read_was_accepted = 0;
  always @(posedge clk) if (rst_n) begin
    if ($test$plusargs("trace")) begin
      if (retire) $display("RET %08x %08x rd=%d val=%08x", pc, dut.retire_insn_o,
                           dut.retire_rd_o, dut.retire_wdata_o);
      if (trap) $display("TRAP %08x cause=%08x", pc, cause);
    end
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
`ifdef ASIC_PLATFORM_TEST
    // Execute breakpoint and load/store watchpoints must halt before effects.
    write_word(32'h8000_0200, 32'h0070_0293); // addi x5,x0,7
    write_word(32'h8000_0204, 32'h0050_a023); // sw x5,0(x1)
    write_word(32'h8000_0208, 32'h0000_a303); // lw x6,0(x1)
    write_word(32'h8000_020c, 32'h0000_006f); // jal x0,0
    write_word(32'h8000_02c0, 32'h1122_3344);
    write_reg(16'h1001, 32'h8000_02c0);
    write_reg(16'h1005, 0);
    write_reg(16'h07b1, 32'h8000_0200);
    write_reg(16'h07a2, 32'h8000_0200);
    write_reg(16'h07a1, 32'h2800_1044);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h07b1, 32'h8000_0200);
    expect_reg(16'h1005, 0);
    wr(7'h17, 32'h0022_07b0);
    rd(7'h04, value);
    if (value[8:6] != 2) $fatal(1, "trigger cause %h", value);
    write_reg(16'h07a1, 0);
    write_reg(16'h07a2, 32'h8000_02c0);
    write_reg(16'h07a1, 32'h2800_1042);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h07b1, 32'h8000_0204);
    expect_reg(16'h1005, 7);
    expect_word(32'h8000_02c0, 32'h1122_3344);
    write_reg(16'h07a1, 32'h2800_1041);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h07b1, 32'h8000_0208);
    expect_word(32'h8000_02c0, 7);
    write_reg(16'h07a1, 0);
    write_reg(16'h07b0, 32'h0000_0007);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h1006, 7);
    expect_reg(16'h07b1, 32'h8000_020c);
    write_reg(16'h0340, 32'h7654_3210);
    expect_reg(16'h0340, 32'h7654_3210);
    write_reg(16'h0304, 32'hffff_ffff);
    expect_reg(16'h0304, 32'h0000_0888);
    write_reg(16'h03b0, 32'h2000_00b0);
    write_reg(16'h03a0, 32'h0000_0091);
    write_reg(16'h03b0, 0);
    write_reg(16'h03a0, 0);
    expect_reg(16'h03b0, 32'h2000_00b0);
    expect_reg(16'h03a0, 32'h0000_0091);
    $display("PASS hardware execute breakpoint, load/store watchpoint and step");
    $display("PASS abstract machine CSR access and PMP lock preservation");
`endif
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
