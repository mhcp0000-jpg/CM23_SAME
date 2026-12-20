module mcu_tb #(parameter integer SOC = 0, parameter integer PIPELINE = 0,
                parameter integer ASIC = 0, parameter integer RAM_BYTES = 262144,
                parameter integer FETCH_BUFFER = 1, parameter integer PREFETCH = 1,
                parameter integer REDIRECT_FETCH = 1, parameter integer WIDE_FETCH = 1,
                parameter integer EARLY_DECODE = 1, parameter integer ASIC_DEBUG = 0,
                parameter integer FETCH_LINES = 16, parameter integer ONEHOT_RF = 0,
                parameter integer ROM_ADDR_REG = 1, parameter integer EARLY_PMP = 0,
                parameter integer EARLY_CONTROL = 1, parameter integer LATCH_OPERANDS = 1);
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
  logic sram1 = 0, ram_read_pending = 0, inject_sram_fault = 0, ram_read_fault = 0;
  logic [31:0] ram_read_data;
  longint unsigned timed_cycles = 0, timed_reads = 0, timed_stores = 0, timed_read_wait = 0;
  logic timing_window = 0, exit_pending = 0;
  logic split_accept;
  longint unsigned max_cycles = 2000000;
  integer trace_file = 0;
  string image_file, trace_name;
  localparam logic [31:0] HOSTIF_BASE = ASIC != 0 ? RAM_BASE + 32'(RAM_BYTES/2) - 256 : 32'h1000_0000;
  logic image_loaded = 0;

  if (ASIC != 0) begin : g_asic
    mcu_asic_top #(.DEBUG(ASIC_DEBUG != 0), .RAM_BYTES(RAM_BYTES), .TIMER_TICK_CYCLES(4),
                  .FETCH_BUFFER(FETCH_BUFFER != 0), .PREFETCH(PREFETCH != 0),
                  .REDIRECT_FETCH(REDIRECT_FETCH != 0), .WIDE_FETCH(WIDE_FETCH != 0),
                  .EARLY_DECODE(EARLY_DECODE != 0), .FETCH_LINES(FETCH_LINES),
                  .ONEHOT_RF(ONEHOT_RF != 0), .ROM_ADDR_REG(ROM_ADDR_REG != 0),
                  .EARLY_PMP(EARLY_PMP != 0), .EARLY_CONTROL(EARLY_CONTROL != 0),
                  .LATCH_OPERANDS(LATCH_OPERANDS != 0)) dut (
      .clk_i(clk), .rst_ni(rst_n), .external_irq_i(sources),
      .jtag_tck_i(1'b0), .jtag_tms_i(1'b1), .jtag_tdi_i(1'b0), .jtag_tdo_o(), .ndmreset_o(),
      .retire_valid_o(retire_valid), .retire_pc_o(retire_pc), .retire_insn_o(retire_insn),
      .retire_wdata_o(retire_wdata), .retire_rd_o(retire_rd), .trap_valid_o(trap_valid), .trap_cause_o(trap_cause)
    );
    assign if_valid = dut.if_valid;
    assign if_addr = dut.if_addr;
    assign if_ready = dut.if_ready;
    assign if_data = dut.if_data;
    assign if_fault = dut.if_fault;
    assign d_valid = dut.d_valid;
    assign d_write = dut.d_write;
    assign d_ready = dut.d_ready;
    assign d_fault = dut.d_fault;
    assign d_addr = dut.d_addr;
    assign d_wdata = dut.d_wdata;
    assign d_strb = dut.d_strb;
    assign d_rdata = dut.d_rdata;
    // A test-only ROM trampoline boots the same SRAM ELF that Sail runs.
    initial begin
      wait (image_loaded);
      dut.u_memory.rom[0] = 32'h8000_02b7;
      dut.u_memory.rom[1] = 32'h0002_8067;
    end
    for (genvar bank = 0; bank < 4; bank++) begin : preload
      initial begin
        wait (image_loaded);
        for (int index = 0; index < RAM_BYTES/16; index++)
          dut.u_memory.g_bank[bank].u_sram.mem[index] =
              memory[WIDE_FETCH != 0 ? 4*index+bank : bank*(RAM_BYTES/16)+index];
      end
    end
    always @(posedge clk) if (rst_n) begin
      if ((dut.u_memory.take_data || dut.mmio_busy) && dut.u_memory.take_fetch)
        $fatal(1, "Shared bus issued multiple requests");
    end
  end else if (SOC != 0) begin : g_soc
`ifdef GATE_SIM
    mcu_soc dut (
`else
    mcu_soc #(.TIMER_TICK_CYCLES(4), .PIPELINED(PIPELINE != 0)) dut (
`endif
      .clk_i(clk), .rst_ni(rst_n),
      .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
      .if_data_i(if_data), .if_fault_i(if_fault),
      .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr),
      .d_wdata_o(d_wdata), .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready),
      .d_fault_i(d_fault), .d_rdata_i(d_rdata),
      .sram_accept_i(split_accept), .sram_rsp_valid_i(ram_read_pending),
      .sram_rsp_fault_i(ram_read_fault), .sram_rsp_data_i(ram_read_data),
      .external_irq_i(sources),
      .jtag_tck_i(1'b0), .jtag_tms_i(1'b1), .jtag_tdi_i(1'b0), .jtag_tdo_o(), .debug_bus_o(), .ndmreset_o(),
`ifndef GATE_SIM
      .local_mmio_busy_o(),
`endif
      .retire_valid_o(retire_valid), .retire_pc_o(retire_pc),
      .retire_insn_o(retire_insn), .retire_rd_o(retire_rd),
      .retire_wdata_o(retire_wdata), .trap_valid_o(trap_valid), .trap_cause_o(trap_cause)
    );
  end else begin : g_core
    mcu_core #(.PIPELINED(PIPELINE != 0)) dut (
      .clk_i(clk), .rst_ni(rst_n),
      .if_valid_o(if_valid), .if_addr_o(if_addr), .if_ready_i(if_ready),
      .if_data_i(if_data), .if_fault_i(if_fault),
      .d_valid_o(d_valid), .d_write_o(d_write), .d_addr_o(d_addr),
      .d_wdata_o(d_wdata), .d_strb_o(d_strb), .d_size_o(), .d_ready_i(d_ready),
      .d_fault_i(d_fault), .d_rdata_i(d_rdata),
      .sram_accept_i(split_accept), .sram_rsp_valid_i(ram_read_pending),
      .sram_rsp_fault_i(ram_read_fault), .sram_rsp_data_i(ram_read_data),
      .irq_software_i(irq[0]), .irq_timer_i(irq[1]), .irq_external_i(irq[2]),
      .dbg_halt_i(1'b0), .dbg_resume_i(1'b0), .dbg_reg_write_i(1'b0),
      .dbg_reg_i(16'b0), .dbg_wdata_i(32'b0), .dbg_halted_o(), .dbg_rdata_o(),
      .retire_valid_o(retire_valid), .retire_pc_o(retire_pc),
      .retire_insn_o(retire_insn), .retire_rd_o(retire_rd),
      .retire_wdata_o(retire_wdata), .trap_valid_o(trap_valid), .trap_cause_o(trap_cause)
    );
  end

  assign if_offset = if_addr - RAM_BASE;
  assign data_offset = d_addr - RAM_BASE;
  if (ASIC == 0) begin : g_external_memory
  assign if_word0 = memory[if_offset[17:2]];
  assign if_word1 = memory[if_offset[17:2] + 16'd1];
  assign if_data = if_addr[1] ? {if_word1[15:0], if_word0[31:16]} : if_word0;
  assign if_fault = {if_offset >= 32'h0003_fffe, if_offset >= 32'h0004_0000};
  assign if_ready = !delay_memory || cycles % 3 != 0;
  // In SRAM mode the first edge launches the synchronous read. The
  // response completes at the following edge. RAM stores accept on one edge.
  assign split_accept = PIPELINE != 0 && sram1 && ram_data;
  assign d_ready = (PIPELINE == 0 && sram1 && ram_data && !d_write) ? ram_read_pending :
                   (!delay_memory || cycles % 5 == 4);
  assign ram_data = data_offset < 32'h0004_0000;
  assign mmio_data = d_addr == 32'h1000_000c || d_addr == 32'h1000_0014 ||
                     d_addr == 32'h1000_0018;
  assign d_fault = !ram_data && !mmio_data;
  assign d_rdata = ram_data ? (sram1 && PIPELINE == 0 ? ram_read_data : memory[data_offset[17:2]]) : 32'b0;

  always @(posedge clk) begin
    if (!rst_n) begin
      ram_read_pending <= 0;
      ram_read_fault <= 0;
    end
    else if (sram1) begin
      if (PIPELINE != 0) begin
        ram_read_pending <= d_valid && split_accept && !d_write;
        if (d_valid && split_accept && !d_write) begin
          ram_read_data <= memory[data_offset[17:2]];
          ram_read_fault <= inject_sram_fault && d_addr == 32'h8003_f000;
        end
      end else if (ram_read_pending) begin
        if (!d_valid || !ram_data || d_write) $fatal(1, "Outstanding SRAM read was withdrawn");
        ram_read_pending <= 0;
      end else if (d_valid && ram_data && !d_write) begin
        ram_read_data <= memory[data_offset[17:2]];
        ram_read_pending <= 1;
      end
    end
  end
  end
  if (ASIC != 0) begin
    assign ram_data = data_offset < RAM_BYTES;
    assign mmio_data = 0;
    assign split_accept = 0;
  end

  initial begin
    if (!$value$plusargs("image=%s", image_file)) $fatal(1, "Missing +image");
    if (!$value$plusargs("tohost=%h", tohost)) tohost = 0;
    if (!$value$plusargs("max=%d", max_cycles)) max_cycles = 2000000;
    if ($test$plusargs("waitstates")) delay_memory = 1;
    if ($test$plusargs("sram1")) sram1 = 1;
    if ($test$plusargs("sram-fault")) inject_sram_fault = 1;
    if ($value$plusargs("trace=%s", trace_name)) begin
      trace_file = $fopen(trace_name, "w");
      if (trace_file == 0) $fatal(1, "Cannot open trace");
    end
    for (integer i = 0; i < RAM_WORDS; i++) memory[i] = 0;
    $readmemh(image_file, memory);
    image_loaded = 1;
    repeat (3) @(negedge clk);
    rst_n = 1;
  end

  always @(posedge clk) begin
    if (rst_n) begin
      cycles <= cycles + 1;
      if (timing_window) begin
        timed_cycles <= timed_cycles + 1;
        if (d_valid && ram_data) begin
          if (d_ready && d_write) timed_stores <= timed_stores + 1;
          if (d_ready && !d_write) timed_reads <= timed_reads + 1;
          if (!d_ready && !d_write) timed_read_wait <= timed_read_wait + 1;
        end
      end
      if (irq_delay != 0) begin
        irq_delay <= irq_delay - 1'b1;
        if (irq_delay == 1) irq <= scheduled_irq;
      end
      if (cycles >= max_cycles) $fatal(1, "Timeout pc=%h cause=%h", if_addr, trap_cause);
      if (retire_valid && trap_valid) $fatal(1, "Retirement and trap in the same cycle");
      if (trace_file != 0 && retire_valid && (ASIC == 0 || retire_pc >= RAM_BASE))
        $fdisplay(trace_file, "%08x %08x %02x %08x", retire_pc, retire_insn, retire_rd, retire_wdata);
      if (trace_file != 0 && trap_valid)
        $fdisplay(trace_file, "trap %08x %08x", retire_pc, trap_cause);
      if (exit_pending && retire_valid) begin
        $display("PASS cycles=%0d", cycles);
        $finish;
      end
      if (d_valid && d_ready && d_write && !d_fault) begin
        if (ASIC == 0 && ram_data) begin
          for (integer lane = 0; lane < 4; lane++)
            if (d_strb[lane]) memory[data_offset[17:2]][8*lane +: 8] <= d_wdata[8*lane +: 8];
        end
        if (d_addr == HOSTIF_BASE + 12 && tohost == 0) begin
          $display("WORD %08x", d_wdata);
          if (d_wdata == 32'h50460001) timing_window <= 1;
          if (d_wdata == 32'h50460002) begin
            timing_window <= 0;
            $display("MEM_PROFILE %0d %0d %0d %0d", timed_cycles, timed_reads, timed_stores, timed_read_wait);
          end
        end
        if (d_addr == HOSTIF_BASE + 24 && tohost == 0) begin
          sources <= d_wdata[7:0];
          irq_delay <= d_wdata[15:8];
          scheduled_irq <= d_wdata[2:0];
          if (d_wdata[15:8] == 0) irq <= d_wdata[2:0];
        end
        if (d_addr == tohost && tohost != 0) begin
          if (d_wdata != 1) $fatal(1, "tohost failure %08x", d_wdata);
          if (PIPELINE != 0) exit_pending <= 1;
          else begin
            $display("PASS cycles=%0d", cycles);
            $finish;
          end
        end
        if (d_addr == HOSTIF_BASE + 20 && tohost == 0) begin
          if (d_wdata != 0) $fatal(1, "Exit failure %08x", d_wdata);
          if (PIPELINE != 0) exit_pending <= 1;
          else begin
            $display("PASS cycles=%0d", cycles);
            $finish;
          end
        end
      end
    end
  end
endmodule
