module platform_tb;
  parameter bit PIPELINED = 1;
  logic clk = 0, rst_n = 1, external_irq = 0;
  logic clock_running = 1;
  logic tck = 0, tms = 1, tdi = 0, tdo;
  logic boot_pass = 0;
  logic retire, trap;
  logic [31:0] pc, cause;
  logic seen_sram = 0, seen_software = 0, seen_timer = 0, seen_external = 0;
  logic seen_load_fault = 0, seen_store_fault = 0;
  integer split_reads = 0;
  always #5 if (clock_running) clk = !clk;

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
    #1200000 $fatal(1, "platform timeout PC %h cause %h", pc, cause);
  end

  `include "sim/jtag_tasks.svh"

  logic [31:0] value;
`ifdef ASIC_PLATFORM_TEST
  logic [40:0] tap_data;
  task automatic scan_paused(input logic [31:0] payload, output logic [40:0] captured);
    logic sampled;
    tick(1); tick(0); tick(0);
    captured = 0;
    for (int i = 0; i < 32; i++) begin
      pulse(i == 1 || i == 31, payload[i], sampled);
      captured[i] = sampled;
      if (i == 1) begin
        tick(0); tick(0); tick(1); tick(0);
      end
    end
    tick(1); tick(0);
  endtask
  task automatic select_ir_paused(input logic [4:0] ir);
    logic ignored;
    tick(1); tick(1); tick(0); tick(0);
    for (int i = 0; i < 5; i++) begin
      pulse(i == 1 || i == 4, ir[i], ignored);
      if (i == 1) begin
        tick(0); tick(0); tick(1); tick(0);
      end
    end
    tick(1); tick(0);
  endtask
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
`ifdef ASIC_PLATFORM_TEST
    scan_paused(0, tap_data);
    if (tap_data[31:0] != 1) $fatal(1, "ASIC paused IDCODE %h", tap_data);
    select_ir_paused(16);
    scan(32, 0, tap_data);
    if (tap_data[14:0] != 15'h2071) $fatal(1, "ASIC paused DTMCS %h", tap_data);
    select_ir(31);
    scan(2, 41'd1, tap_data);
    if (tap_data[1:0] !== 2'b10) $fatal(1, "ASIC JTAG bypass %h", tap_data);
    // Exercise capture-to-exit without shifting for both TAP paths.
    tick(1); tick(0); tick(1); tick(1); tick(0);
    tick(1); tick(1); tick(0); tick(1); tick(1); tick(0);
    scan(32, 0, tap_data);
    if (tap_data[31:0] != 1) $fatal(1, "ASIC capture-to-exit IDCODE %h", tap_data);
    select_ir(17);
    // Stop the system clock during a mailbox request to force DTM busy.
    clock_running = 0;
    scan(41, {7'h11, 32'b0, 2'b01}, tap_data);
    scan(41, {7'h10, 32'h1, 2'b10}, tap_data);
    if (tap_data[1:0] != 3) $fatal(1, "ASIC DMI busy response %h", tap_data);
    select_ir(16);
    scan(32, 0, tap_data);
    if (tap_data[11:10] != 3) $fatal(1, "ASIC DTM sticky busy %h", tap_data);
    // Hard reset discards the response but must not overwrite a pending
    // mailbox or permit the second request to enable the Debug Module.
    scan(32, 41'h0000_20000, tap_data);
    clock_running = 1;
    scan(32, 41'h0000_10000, tap_data);
    select_ir(17);
    scan(41, 0, tap_data);
    if (tap_data !== 0) $fatal(1, "ASIC DTM hard reset retained a response %h", tap_data);
    rd(7'h10, value);
    if (value[0] != 0) $fatal(1, "ASIC DMI busy recovery %h", value);
    // A completed mailbox still has sticky busy until the debugger clears
    // DTMCS. A second write must be ignored even after busy itself releases.
    clock_running = 0;
    scan(41, {7'h11, 32'b0, 2'b01}, tap_data);
    scan(41, 0, tap_data);
    if (tap_data[1:0] != 3) $fatal(1, "ASIC second DMI busy %h", tap_data);
    clock_running = 1;
    repeat (6) tick(0);
    scan(41, {7'h10, 32'h1, 2'b10}, tap_data);
    if (tap_data[1:0] != 3) $fatal(1, "ASIC sticky DMI busy lost %h", tap_data);
    select_ir(16);
    scan(32, 41'h0000_10000, tap_data);
    select_ir(17);
    rd(7'h10, value);
    if (value[0] != 0) $fatal(1, "ASIC sticky busy accepted a new request %h", value);
    $display("PASS ASIC TAP pause IR/DR, bypass and asynchronous DMI busy recovery");
`endif
    select_ir(17);
    wr(7'h10, 1);
`ifdef ASIC_PLATFORM_TEST
    // Register access is rejected while the hart runs; clearing cmderr
    // permits the same operation once the hart halts.
    wr(7'h17, 32'h0022_1005);
    rd(7'h16, value);
    if (value[10:8] != 4) $fatal(1, "ASIC running register access %h", value);
    wr(7'h16, 32'h0000_0700);
`endif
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
    // U-mode address trigger and EBREAK must enter debug before execution.
    write_word(32'h8000_0210, 32'h0010_0073);
    write_reg(16'h03b1, 32'h3fff_ffff);
    write_reg(16'h03a0, 32'h0000_1f00);
    write_reg(16'h07b1, 32'h8000_020c);
    write_reg(16'h07b2, 0); // unsupported abstract CSR must be handled separately
    rd(7'h16, value);
    if (value[10:8] != 3) $fatal(1, "ASIC unsupported debug CSR %h", value);
    wr(7'h16, 32'h0000_0700);
    write_reg(16'h07a2, 32'h8000_020c);
    write_reg(16'h07a1, 32'h2800_100c);
    write_reg(16'h07b0, 0);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h07b1, 32'h8000_020c);
    wr(7'h17, 32'h0022_07b0);
    rd(7'h04, value);
    if (value[1:0] != 0 || value[8:6] != 2) $fatal(1, "ASIC U-mode trigger cause %h", value);
    write_reg(16'h07a1, 0);
    write_reg(16'h07b1, 32'h8000_0210);
    write_reg(16'h07b0, 32'h0000_1000);
    wr(7'h10, 32'h4000_0001);
    expect_reg(16'h07b1, 32'h8000_0210);
    wr(7'h17, 32'h0022_07b0);
    rd(7'h04, value);
    if (value[1:0] != 0 || value[8:6] != 1) $fatal(1, "ASIC U-mode EBREAK cause %h", value);
    write_reg(16'h07b0, 3);
    write_reg(16'h07b1, 32'h8000_020c);
    write_reg(16'h03a0, 0);
    $display("PASS ASIC U-mode trigger/EBREAK and running abstract rejection");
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

    // Exercise optional debug functionality and error recovery at the actual
    // ASIC JTAG pins as well as the standalone Debug Module regression.
    write_reg(16'h07b0, 32'h0000_0003);
    wr(7'h70, 3);
    wr(7'h10, 32'h4000_0001);
    wr(7'h10, 32'h8000_0001);
    rd(7'h70, value);
    if (value[16:11] != 32) $fatal(1, "ASIC trace wrap %h", value);
    wr(7'h71, 0);
    rd(7'h72, value);
    if (value !== 32'h8000_020c) $fatal(1, "ASIC trace PC %h", value);
    rd(7'h73, value);
    if (value !== 32'h0000_006f) $fatal(1, "ASIC trace instruction %h", value);
    wr(7'h70, 2);
    rd(7'h70, value);
    if (value[16:11] != 0) $fatal(1, "ASIC trace clear %h", value);
    wr(7'h70, 1);
    rd(7'h70, value);
    if (!value[0]) $fatal(1, "ASIC trace enable-only %h", value);
    wr(7'h70, 0);

    wr(7'h38, 32'h0014_0000);
    write_word(32'h8000_02c0, 32'h1122_3344);
    wr(7'h38, 32'h0012_0000);
    wr(7'h39, 32'h8000_02c2);
    rd(7'h3c, value);
    if (value !== 32'h0000_1122) $fatal(1, "ASIC SBA halfword %h", value);
    wr(7'h38, 32'h0010_0000);
    wr(7'h39, 32'h8000_02c3);
    rd(7'h3c, value);
    if (value !== 32'h0000_0011) $fatal(1, "ASIC SBA byte %h", value);
    wr(7'h38, 32'h0014_0000);
    wr(7'h39, 32'h8000_02c1);
    rd(7'h38, value);
    if (value[14:12] != 3) $fatal(1, "ASIC SBA misalignment error %h", value);
    wr(7'h38, 32'h0016_7000);
    wr(7'h39, 32'h8000_02c0);
    rd(7'h38, value);
    if (value[14:12] != 4) $fatal(1, "ASIC SBA unsupported size %h", value);
    wr(7'h38, 32'h0014_7000);
    wr(7'h39, 32'h2000_0000);
    rd(7'h38, value);
    if (value[14:12] != 2) $fatal(1, "ASIC SBA address error %h", value);
    wr(7'h38, 32'h0014_7000);
    expect_word(32'h8000_02c0, 32'h1122_3344);
    write_word(32'h8000_02c4, 32'h5566_7788);
    write_word(32'h8000_02c8, 32'h99aa_bbcc);
    wr(7'h38, 32'h0015_8000); // read-on-address, word, autoincrement, read-on-data
    wr(7'h39, 32'h8000_02c0);
    rd(7'h3c, value);
    if (value !== 32'h1122_3344) $fatal(1, "ASIC SBA stream word 0 %h", value);
    rd(7'h3c, value);
    if (value !== 32'h5566_7788) $fatal(1, "ASIC SBA stream word 1 %h", value);
    wr(7'h38, 32'h0004_0000);
    rd(7'h3c, value);
    if (value !== 32'h99aa_bbcc) $fatal(1, "ASIC SBA stream word 2 %h", value);
    rd(7'h39, value);
    if (value !== 32'h8000_02cc) $fatal(1, "ASIC SBA stream final address %h", value);
    $display("PASS ASIC SBA read-on-data and autoincrement stream");
    wr(7'h17, 32'h0026_1000);
    rd(7'h16, value);
    if (value[10:8] != 2) $fatal(1, "ASIC abstract unsupported command %h", value);
    wr(7'h16, 32'h0000_0700);
    wr(7'h17, 32'h0022_0fff);
    rd(7'h16, value);
    if (value[10:8] != 3) $fatal(1, "ASIC abstract unsupported CSR %h", value);
    wr(7'h16, 32'h0000_0700);
    expect_reg(16'h1005, 7);
    wr(7'h10, 32'h8000_0003);
    wr(7'h10, 32'h8000_0001);
    rd(7'h11, value);
    if (value[19:18] != 3 || value[9:8] != 3) $fatal(1, "ASIC debug reset status %h", value);
    expect_reg(16'h07b1, 32'h0001_0000);
    wr(7'h10, 32'h9000_0001);
    rd(7'h11, value);
    if (value[19:18] != 0 || value[9:8] != 3) $fatal(1, "ASIC reset acknowledge %h", value);
    $display("PASS ASIC JTAG trace wrap, byte/halfword SBA, error recovery and reset halt");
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
