module platform_memory_tb;
  localparam logic [31:0] RAM = 32'h8000_0000;
  logic clk = 0, rst_n = 0;
  logic if_valid = 0, d_valid = 0, d_write = 0;
  logic if_ready, d_ready, d_fault, accept, response;
  logic [31:0] if_addr = 0, d_addr = 0, d_wdata = 0, if_data, d_rdata, response_data;
  logic [1:0] if_fault;
  logic [3:0] d_strb = 0;
  always #5 clk = !clk;

  mcu_boot_memory #(.ROM_BYTES(1024), .RAM_BYTES(1024)) dut (
    .clk_i(clk), .rst_ni(rst_n), .if_valid_i(if_valid), .if_addr_i(if_addr),
    .if_ready_o(if_ready), .if_data_o(if_data), .if_fault_o(if_fault),
    .d_valid_i(d_valid), .d_write_i(d_write), .d_addr_i(d_addr),
    .d_strb_i(d_strb), .d_wdata_i(d_wdata), .debug_bus_i(1'b0),
    .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata),
    .sram_accept_o(accept), .sram_rsp_valid_o(response), .sram_rsp_data_o(response_data)
  );

  task automatic edge_after();
    @(posedge clk);
    #1;
  endtask

  initial begin
    edge_after();
    rst_n = 1;
    d_valid = 1;
    d_write = 1;
    d_addr = RAM;
    d_wdata = 32'h1122_3344;
    d_strb = 4'hf;
    edge_after();
    d_addr = RAM + 4;
    d_wdata = 32'h5566_7788;
    edge_after();
    d_valid = 0;
    if_valid = 1;
    if_addr = RAM + 2;
    edge_after();
    if (!if_ready || if_fault != 0 || if_data !== 32'h7788_1122)
      $fatal(1, "cross-bank fetch %h", if_data);

    d_valid = 1;
    d_strb = 1;
    d_wdata = 32'h0000_00aa;
    #1;
    if (if_ready) $fatal(1, "overlapping SRAM write did not suppress stale fetch");
    edge_after();
    d_valid = 0;
    edge_after();
    if (!if_ready || if_data !== 32'h77aa_1122) $fatal(1, "fetch after SRAM write %h", if_data);

    if_addr = 32'h0001_03fe;
    d_valid = 1;
    d_write = 0;
    d_addr = RAM;
    #1;
    if (!accept) $fatal(1, "first split read did not issue");
    edge_after();
    if (!response || response_data !== 32'h1122_3344) $fatal(1, "first split response");
    if (!if_ready || if_fault !== 2'b10 || if_data[15:0] !== 0) $fatal(1, "ROM upper-half fault");
    d_addr = RAM + 4;
    #1;
    if (!accept) $fatal(1, "second split read did not issue");
    edge_after();
    if (!response || response_data !== 32'h5566_77aa) $fatal(1, "second split response");
    d_valid = 0;
    edge_after();
    if (response) $fatal(1, "spurious split response");
    $display("PASS SRAM collision handling, consecutive split reads and ROM boundary fault");
    $finish;
  end
endmodule
