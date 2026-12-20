module debug_bus_tb;
  logic clk = 0, rst_n = 0;
  always #5 clk = !clk;
  logic dmi_valid = 0;
  logic [6:0] dmi_addr = 0;
  logic [1:0] dmi_op = 0;
  logic [31:0] dmi_wdata = 0, dmi_rdata;
  logic halt, resume, reg_write, ndmreset, halted = 1;
  logic [15:0] reg_addr;
  logic [31:0] reg_wdata, reg_rdata = 32'habcdef01;
  logic bus_valid, bus_write, bus_ready = 0, bus_fault = 0;
  logic [31:0] bus_addr, bus_wdata, bus_rdata = 0;
  logic [1:0] bus_size;
  logic [3:0] bus_strb;
  logic [31:0] value;
  localparam logic [31:0] BASE = 32'h8000_0000;
  mcu_debug #(.RAM_BYTES(65536)) dut (
    .clk_i(clk), .rst_ni(rst_n), .dmi_valid_i(dmi_valid), .dmi_addr_i(dmi_addr),
    .dmi_op_i(dmi_op), .dmi_wdata_i(dmi_wdata), .dmi_rdata_o(dmi_rdata),
    .halt_o(halt), .resume_o(resume), .reg_write_o(reg_write), .ndmreset_o(ndmreset),
    .reg_o(reg_addr), .reg_wdata_o(reg_wdata), .halted_i(halted), .reg_rdata_i(reg_rdata),
    .bus_valid_o(bus_valid), .bus_write_o(bus_write), .bus_addr_o(bus_addr),
    .bus_wdata_o(bus_wdata), .bus_size_o(bus_size), .bus_strb_o(bus_strb),
    .bus_ready_i(bus_ready), .bus_fault_i(bus_fault), .bus_rdata_i(bus_rdata),
    .retire_i(1'b0), .trap_i(1'b0), .pc_i(32'b0), .insn_i(32'b0), .cause_i(32'b0));

  task automatic wr(input logic [6:0] addr, input logic [31:0] data);
    @(negedge clk);
    dmi_valid = 1; dmi_op = 2; dmi_addr = addr; dmi_wdata = data;
    @(negedge clk);
    dmi_valid = 0; dmi_op = 0;
  endtask
  task automatic rd(input logic [6:0] addr, output logic [31:0] data);
    @(negedge clk);
    dmi_valid = 1; dmi_op = 1; dmi_addr = addr; dmi_wdata = 0;
    #1; data = dmi_rdata;
    @(negedge clk);
    dmi_valid = 0; dmi_op = 0;
  endtask
  task automatic require_request(input bit write, input logic [31:0] addr,
                                 input logic [1:0] size, input logic [31:0] data,
                                 input logic [3:0] strobes);
    if (!bus_valid || bus_write != write || bus_addr !== addr || bus_size != size ||
        (write && (bus_wdata !== data || bus_strb !== strobes)))
      $fatal(1, "SBA request mismatch valid=%b write=%b addr=%h size=%d data=%h mask=%b",
             bus_valid, bus_write, bus_addr, bus_size, bus_wdata, bus_strb);
  endtask
  task automatic complete(input bit fault, input logic [31:0] data);
    @(negedge clk);
    if (!bus_valid) $fatal(1, "No pending SBA operation");
    bus_ready = 1; bus_fault = fault; bus_rdata = data;
    @(negedge clk);
    bus_ready = 0; bus_fault = 0;
    if (bus_valid) $fatal(1, "SBA did not complete");
  endtask

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
    wr(7'h10, 1);
    wr(7'h38, 32'h0015_8000);
    wr(7'h39, BASE + 16);
    require_request(0, BASE+16, 2, 0, 0);
    // A stalled target must not have its in-flight request overwritten.
    wr(7'h39, BASE+64);
    wr(7'h38, 0);
    wr(7'h3c, 32'hdeadc0de);
    rd(7'h3c, value);
    require_request(0, BASE+16, 2, 0, 0);
    rd(7'h38, value);
    if (!value[22] || !value[21]) $fatal(1, "Missing SBA busy/busyerror %h", value);
    @(negedge clk);
    dmi_valid = 1; dmi_op = 2; dmi_addr = 7'h10; dmi_wdata = 32'h4000_0001;
    #1;
    if (resume) $fatal(1, "Resume allowed while SBA pending");
    @(negedge clk);
    dmi_valid = 0; dmi_op = 0;
    complete(1, 32'hbad0_bad0);
    rd(7'h38, value);
    if (!value[22] || value[21] || value[14:12] != 2) $fatal(1, "Missing SBA bus fault %h", value);
    rd(7'h39, value);
    if (value !== BASE+16) $fatal(1, "Fault incorrectly incremented address");
    wr(7'h39, BASE+32);
    if (bus_valid) $fatal(1, "Sticky SBA error did not block new request");
    wr(7'h38, 32'h0055_7000);
    rd(7'h38, value);
    if (value[22] || value[14:12] != 0) $fatal(1, "SBA error clear %h", value);
    wr(7'h39, BASE+32);
    require_request(0, BASE+32, 2, 0, 0);
    complete(0, 32'h11223344);
    rd(7'h3c, value);
    if (value !== 32'h11223344) $fatal(1, "SBA read after error recovery");
    rd(7'h39, value);
    if (value !== BASE+36) $fatal(1, "SBA auto increment failed");
    // Byte and halfword writes are lane shifted, with size-based increment.
    wr(7'h38, 32'h0001_0000);
    wr(7'h39, BASE+3);
    wr(7'h3c, 32'hab);
    require_request(1, BASE+3, 0, 32'hab00_0000, 4'b1000);
    complete(0, 0);
    rd(7'h39, value);
    if (value !== BASE+4) $fatal(1, "Byte increment");
    wr(7'h38, 32'h0003_0000);
    wr(7'h39, BASE+6);
    wr(7'h3c, 32'h1234);
    require_request(1, BASE+6, 1, 32'h1234_0000, 4'b1100);
    complete(0, 0);
    rd(7'h39, value);
    if (value !== BASE+8) $fatal(1, "Halfword increment");
    // An ndmreset cancels a stalled read; the Debug Module remains active.
    wr(7'h38, 32'h0014_0000);
    wr(7'h39, BASE);
    require_request(0, BASE, 2, 0, 0);
    wr(7'h10, 32'h8000_0003);
    if (!ndmreset || bus_valid) $fatal(1, "ndmreset did not cancel stalled SBA");
    wr(7'h10, 32'h8000_0001);
    rd(7'h11, value);
    if (value[19:18] != 3 || value[9:8] != 3) $fatal(1, "Post-reset DM status %h", value);
    $display("PASS debug bus stall/fault, sticky errors, write lanes, autoincrement and reset cancellation");
    $finish;
  end
  initial #10000 $fatal(1, "Debug bus timeout");
endmodule
