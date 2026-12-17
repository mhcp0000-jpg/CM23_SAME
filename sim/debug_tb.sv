module debug_tb;
  parameter bit PIPELINED = 1;
  localparam logic [31:0] BASE = 32'h8000_0000;
  logic clk = 0, rst_n = 1, tck = 0, tms = 1, tdi = 0, tdo;
  logic if_valid, d_valid, d_write, debug_bus, retire, trap, ready, accept, ndmreset;
  logic rsp_valid = 0, allow_response = 0, pending = 0;
  logic [31:0] if_addr, if_data, d_addr, d_wdata;
  logic [31:0] memory_word = 40, loop_word = 32'h0000_006f, d_rdata;
  logic [3:0] d_strb;
  logic inject_fault = 0;
  logic loop_selected;
  integer stores = 0;
  always #5 clk = !clk;

  always_comb begin
    case (if_addr - BASE)
      0: if_data = 32'h8000_00b7; // lui x1,0x80000
      4: if_data = 32'h1000_a283; // lw x5,256(x1)
      8: if_data = 32'h0012_8313; // addi x6,x5,1
      12: if_data = 32'h1060_a023; // sw x6,256(x1)
      16: if_data = 32'h0010_0073; // ebreak
      20: if_data = loop_word;
      default: if_data = 32'h0000_006f; // jal x0,0
    endcase
  end
  assign accept = PIPELINED && d_valid && !d_write && !debug_bus && !pending;
  assign ready = debug_bus || d_write || (!PIPELINED && allow_response);
  assign loop_selected = {d_addr[31:2], 2'b00} == BASE + 32'd20;
  assign d_rdata = loop_selected ? loop_word : memory_word;
  always @(posedge clk) begin
    rsp_valid <= pending && allow_response;
    if (accept) pending <= 1;
    if (rsp_valid) begin
      pending <= 0;
      rsp_valid <= 0;
    end
    if (d_valid && d_write && ready) begin
      for (int lane = 0; lane < 4; lane++) begin
        if (d_strb[lane]) begin
          if (loop_selected)
            loop_word[lane*8 +: 8] <= d_wdata[lane*8 +: 8];
          else
            memory_word[lane*8 +: 8] <= d_wdata[lane*8 +: 8];
        end
      end
      if (!debug_bus) stores <= stores + 1;
    end
  end

  mcu_soc #(.DEBUG(1), .PIPELINED(PIPELINED)) dut (
    .clk_i(clk), .rst_ni(rst_n), .external_irq_i(8'b0),
    .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(1'b1), .if_data_i(if_data), .if_fault_i(2'b0),
    .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr), .d_wdata_o(d_wdata),
    .d_strb_o(d_strb), .d_size_o(), .d_ready_i(ready), .d_fault_i(inject_fault && !debug_bus),
    .d_rdata_i(d_rdata), .sram_accept_i(accept), .sram_rsp_valid_i(rsp_valid),
    .sram_rsp_fault_i(inject_fault), .sram_rsp_data_i(memory_word),
    .retire_valid_o(retire), .trap_valid_o(trap), .retire_pc_o(), .retire_insn_o(),
    .retire_wdata_o(), .retire_rd_o(), .trap_cause_o(),
    .jtag_tck_i(tck), .jtag_tms_i(tms), .jtag_tdi_i(tdi), .jtag_tdo_o(tdo),
    .debug_bus_o(debug_bus), .ndmreset_o(ndmreset)
  );

  task automatic pulse(input bit mode, input bit data, output logic sampled);
    tms = mode;
    tdi = data;
    #17;
    sampled = tdo;
    tck = 1;
    #17;
    tck = 0;
    #1;
  endtask
  task automatic tick(input bit mode);
    logic ignored;
    pulse(mode, 0, ignored);
  endtask
  task automatic select_ir(input logic [4:0] ir);
    logic ignored;
    tick(1); tick(1); tick(0); tick(0);
    for (int i = 0; i < 5; i++) pulse(i == 4, ir[i], ignored);
    tick(1); tick(0);
  endtask
  task automatic scan(input int bits, input logic [40:0] payload, output logic [40:0] result);
    logic sampled;
    tick(1); tick(0); tick(0);
    result = 0;
    for (int i = 0; i < bits; i++) begin
      pulse(i == bits - 1, payload[i], sampled);
      result[i] = sampled;
    end
    tick(1); tick(0);
  endtask
  task automatic dmi(input logic [1:0] op, input logic [6:0] addr,
                     input logic [31:0] data, output logic [31:0] value);
    logic [40:0] result;
    scan(41, {addr, data, op}, result);
    repeat (4) tick(0);
    scan(41, 0, result);
    if (result[1:0] !== 0) $fatal(1, "DMI status %h address %h", result[1:0], addr);
    value = result[33:2];
  endtask
  task automatic wr(input logic [6:0] addr, input logic [31:0] data);
    logic [31:0] ignored;
    dmi(2, addr, data, ignored);
  endtask
  task automatic rd(input logic [6:0] addr, output logic [31:0] value);
    dmi(1, addr, 0, value);
  endtask
  task automatic check_reg(input logic [15:0] addr, input logic [31:0] expected);
    logic [31:0] value;
    wr(7'h17, {16'h0022, addr});
    rd(7'h04, value);
    if (value !== expected) $fatal(1, "reg %h expected %h got %h", addr, expected, value);
  endtask
  task automatic set_reg(input logic [15:0] addr, input logic [31:0] value);
    wr(7'h04, value);
    wr(7'h17, {16'h0023, addr});
  endtask

  logic [31:0] value;
  logic [40:0] scan_value;
`ifdef REMOTE_BITBANG
  integer character;
  initial begin
    #1 rst_n = 0;
    #40 rst_n = 1;
    allow_response = 1;
    forever begin
      character = $fgetc(32'h8000_0000);
      if (character < 0 || character == "Q") $finish;
      if (character >= "0" && character <= "7") begin
        tms = character[1];
        tdi = character[0];
        #11 tck = character[2];
        #11;
      end else if (character == "R") begin
        $write("%c", tdo ? "1" : "0");
        $fflush();
      end
    end
  end
`else
  initial begin
    #1 rst_n = 0;
    #40 rst_n = 1;
    if (PIPELINED) wait(pending);
    else wait(d_valid);
    repeat (6) tick(1);
    tick(0);
    scan(32, 0, scan_value);
    if (scan_value[31:0] !== 1) $fatal(1, "IDCODE %h", scan_value);
    select_ir(16);
    scan(32, 0, scan_value);
    if (scan_value[14:0] !== 15'h2071) $fatal(1, "DTMCS %h", scan_value);
    select_ir(17);
    wr(7'h10, 1);
    wr(7'h70, 3);
    wr(7'h10, 32'h8000_0001);
    rd(7'h11, value);
    if (value[9:8] !== 0 || stores != 0) $fatal(1, "halt before load response");
    allow_response = 1;
    rd(7'h11, value);
    if (value[9:8] !== 3 || stores != 0) $fatal(1, "halt after load response");
    check_reg(16'h07b1, BASE + 8);
    check_reg(16'h1005, 40);
    set_reg(16'h1007, 32'h1234_5678);
    check_reg(16'h1007, 32'h1234_5678);
    set_reg(16'h1000, 32'hffff_ffff);
    check_reg(16'h1000, 0);
    set_reg(16'h07b0, 32'h0000_8007);
    wr(7'h10, 32'h4000_0001);
    check_reg(16'h07b1, BASE + 12);
    check_reg(16'h1006, 41);
    if (stores != 0) $fatal(1, "single-step issued younger store");
    wr(7'h10, 32'h4000_0001);
    check_reg(16'h07b1, BASE + 16);
    if (stores != 1 || memory_word != 41) $fatal(1, "store step failed");
    set_reg(16'h07b0, 32'h0000_8003);
    wr(7'h10, 32'h4000_0001);
    check_reg(16'h07b1, BASE + 16);
    check_reg(16'h07b0, 32'h4000_8043);
    wr(7'h38, 32'h0014_0000);
    wr(7'h39, BASE + 256);
    rd(7'h3c, value);
    if (value !== 41) $fatal(1, "SBA read %h", value);
    wr(7'h3c, 99);
    if (memory_word != 99 || stores != 1) $fatal(1, "SBA write");
    wr(7'h38, 32'h0012_0000);
    wr(7'h39, BASE + 258);
    wr(7'h3c, 32'habcd);
    rd(7'h3c, value);
    if (value !== 0 || memory_word !== 32'habcd_0063) $fatal(1, "SBA halfword lane");
    wr(7'h38, 32'h0010_0000);
    wr(7'h39, BASE + 259);
    rd(7'h3c, value);
    if (value !== 32'h0000_00ab) $fatal(1, "SBA byte lane");
    rd(7'h70, value);
    if (value[16:11] != 3) $fatal(1, "trace count %h", value);
    wr(7'h71, 2);
    rd(7'h72, value);
    if (value !== BASE + 12) $fatal(1, "trace PC %h", value);
    rd(7'h73, value);
    if (value !== 32'h1060_a023) $fatal(1, "trace instruction %h", value);
    set_reg(16'h07b1, BASE + 20);
    wr(7'h10, 32'h4000_0001);
    wr(7'h10, 32'h8000_0001);
    rd(7'h70, value);
    if (value[16:11] != 32) $fatal(1, "trace wrap %h", value);
    wr(7'h70, 3);
    set_reg(16'h07b1, BASE + 4);
    allow_response = 0;
    inject_fault = 1;
    wr(7'h10, 32'h4000_0001);
    wr(7'h10, 32'h8000_0001);
    allow_response = 1;
    check_reg(16'h07b1, 0);
    check_reg(16'h1005, 40);
    if (stores != 1) $fatal(1, "fault allowed younger STORE");
    wr(7'h71, 0);
    rd(7'h72, value);
    if (value !== BASE + 5) $fatal(1, "fault trace PC %h", value);
    rd(7'h73, value);
    if (value !== 5) $fatal(1, "fault trace cause %h", value);
    inject_fault = 0;
    wr(7'h10, 32'h8000_0003);
    rd(7'h10, value);
    if (value[1:0] !== 3 || !ndmreset) $fatal(1, "ndmreset did not preserve DMI");
    wr(7'h10, 32'h8000_0001);
    rd(7'h11, value);
    if (value[19:18] !== 3 || value[9:8] !== 3)
      $fatal(1, "hart status after reset %h", value);
    check_reg(16'h07b1, BASE);
    if (if_valid || ndmreset || stores != 1) $fatal(1, "hart failed to halt out of reset");
    wr(7'h10, 32'h9000_0001);
    rd(7'h11, value);
    if (value[19:18] !== 0 || value[9:8] !== 3) $fatal(1, "ackhavereset %h", value);
    wr(7'h17, 32'h0022_0fff);
    rd(7'h16, value);
    if (value[10:8] !== 3) $fatal(1, "missing CSR exception %h", value);
    wr(7'h16, 32'h0000_0700);
    wr(7'h17, 0);
    rd(7'h16, value);
    if (value[10:8] !== 0) $fatal(1, "no-transfer command %h", value);
    wr(7'h10, 32'h4000_0001);
    wr(7'h10, 1);
    rd(7'h11, value);
    if (value[17:16] !== 3) $fatal(1, "resume acknowledgement lost %h", value);
    select_ir(16);
    scan(32, 41'h0000_20000, scan_value);
    select_ir(17);
    scan(41, 0, scan_value);
    if (scan_value !== 0) $fatal(1, "DTM hard reset retained DMI response %h", scan_value);
    rd(7'h10, value);
    if (value[1:0] !== 1) $fatal(1, "DTM hard reset altered DM state");
    $display("PASS JTAG debug, precise halt/step, ebreak, SBA, trace wrap. PIPELINED=%0d", PIPELINED);
    $finish;
  end
  initial #500000 $fatal(1, "debug test timeout");
`endif
endmodule
