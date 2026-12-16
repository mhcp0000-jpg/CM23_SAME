module mcu_tb #(parameter integer SOC = 0);
  localparam logic [31:0] RAM_BASE = 32'h8000_0000;
  localparam integer RAM_WORDS = 65536;
  logic [31:0] memory [0:RAM_WORDS-1];
  logic clk = 0;
  logic rst_n = 0;
  always #1 clk = !clk;

  logic if_valid, if_ready, d_valid, d_write, d_ready, d_fault;
  logic retire_valid, trap_valid;
  logic [31:0] if_addr, if_data, d_addr, d_wdata, d_rdata;
  logic [31:0] retire_pc, retire_insn, retire_wdata, trap_cause;
  logic [3:0] d_strb;
  logic [1:0] if_fault;
  logic [4:0] retire_rd;
  logic [8:1] sources = 0;
  logic [2:0] irq = 0, scheduled_irq = 0;
  logic [7:0] irq_delay = 0;
  logic [31:0] if_word0, if_word1;
  logic [31:0] if_offset, data_offset, tohost;
  logic ram_data, mmio_data;
  longint unsigned cycles = 0;
  logic delay_memory = 0;
  longint unsigned max_cycles = 2000000;
  integer trace_file = 0;
  string image_file, trace_name;

  if (SOC != 0) begin : g_soc
`ifdef GATE_SIM
    mcu_soc dut (
`else
    mcu_soc #(.TIMER_TICK_CYCLES(4)) dut (
`endif
      .clk_i(clk), .rst_ni(rst_n),
      .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
      .if_data_i(if_data), .if_fault_i(if_fault),
      .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr),
      .d_wdata_o(d_wdata), .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready),
      .d_fault_i(d_fault), .d_rdata_i(d_rdata),
      .external_irq_i(sources),
      .retire_valid_o(retire_valid), .retire_pc_o(retire_pc),
      .retire_insn_o(retire_insn), .retire_rd_o(retire_rd),
      .retire_wdata_o(retire_wdata), .trap_valid_o(trap_valid), .trap_cause_o(trap_cause)
    );
  end else begin : g_core
    mcu_core dut (
      .clk_i(clk), .rst_ni(rst_n),
      .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
      .if_data_i(if_data), .if_fault_i(if_fault),
      .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr),
      .d_wdata_o(d_wdata), .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready),
      .d_fault_i(d_fault), .d_rdata_i(d_rdata),
      .irq_software_i(irq[0]), .irq_timer_i(irq[1]), .irq_external_i(irq[2]),
      .retire_valid_o(retire_valid), .retire_pc_o(retire_pc),
      .retire_insn_o(retire_insn), .retire_rd_o(retire_rd),
      .retire_wdata_o(retire_wdata), .trap_valid_o(trap_valid), .trap_cause_o(trap_cause)
    );
  end

  assign if_offset = if_addr - RAM_BASE;
  assign data_offset = d_addr - RAM_BASE;
  assign if_word0 = memory[if_offset[17:2]];
  assign if_word1 = memory[if_offset[17:2] + 16'd1];
  assign if_data = if_addr[1] ? {if_word1[15:0], if_word0[31:16]} : if_word0;
  assign if_fault = {if_offset >= 32'h0003_fffe, if_offset >= 32'h0004_0000};
  assign if_ready = !delay_memory || cycles % 3 != 0;
  assign d_ready = !delay_memory || cycles % 5 == 4;
  assign ram_data = data_offset < 32'h0004_0000;
  assign mmio_data = d_addr == 32'h1000_000c || d_addr == 32'h1000_0014 ||
                     d_addr == 32'h1000_0018;
  assign d_fault = !ram_data && !mmio_data;
  assign d_rdata = ram_data ? memory[data_offset[17:2]] : 32'b0;

  initial begin
    if (!$value$plusargs("image=%s", image_file)) $fatal(1, "Missing +image");
    if (!$value$plusargs("tohost=%h", tohost)) tohost = 0;
    if (!$value$plusargs("max=%d", max_cycles)) max_cycles = 2000000;
    if ($test$plusargs("waitstates")) delay_memory = 1;
    if ($value$plusargs("trace=%s", trace_name)) begin
      trace_file = $fopen(trace_name, "w");
      if (trace_file == 0) $fatal(1, "Cannot open trace");
    end
    for (integer i = 0; i < RAM_WORDS; i++) memory[i] = 0;
    $readmemh(image_file, memory);
    repeat (3) @(negedge clk);
    rst_n = 1;
  end

  always @(posedge clk) begin
    if (rst_n) begin
      cycles <= cycles + 1;
      if (irq_delay != 0) begin
        irq_delay <= irq_delay - 1'b1;
        if (irq_delay == 1) irq <= scheduled_irq;
      end
      if (cycles >= max_cycles) $fatal(1, "Timeout pc=%h cause=%h", if_addr, trap_cause);
      if (retire_valid && trap_valid) $fatal(1, "Retirement and trap in the same cycle");
      if (trace_file != 0 && retire_valid)
        $fdisplay(trace_file, "%08x %08x %02x %08x", retire_pc, retire_insn, retire_rd, retire_wdata);
      if (trace_file != 0 && trap_valid)
        $fdisplay(trace_file, "trap %08x %08x", retire_pc, trap_cause);
      if (d_valid && d_ready && d_write && !d_fault) begin
        if (ram_data) begin
          for (integer lane = 0; lane < 4; lane++)
            if (d_strb[lane]) memory[data_offset[17:2]][8*lane +: 8] <= d_wdata[8*lane +: 8];
        end
        if (d_addr == 32'h1000_000c) $display("WORD %08x", d_wdata);
        if (d_addr == 32'h1000_0018) begin
          sources <= d_wdata[7:0];
          irq_delay <= d_wdata[15:8];
          scheduled_irq <= d_wdata[2:0];
          if (d_wdata[15:8] == 0) irq <= d_wdata[2:0];
        end
        if (d_addr == tohost && tohost != 0) begin
          if (d_wdata != 1) $fatal(1, "tohost failure %08x", d_wdata);
          $display("PASS cycles=%0d", cycles);
          $finish;
        end
        if (d_addr == 32'h1000_0014) begin
          if (d_wdata != 0) $fatal(1, "Exit failure %08x", d_wdata);
          $display("PASS cycles=%0d", cycles);
          $finish;
        end
      end
    end
  end
endmodule
