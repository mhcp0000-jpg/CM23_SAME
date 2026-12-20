module shared_memory_data #(parameter int FETCH_LINES = 16) (
  input logic clk_i, rst_ni,
  input logic if_valid_i, d_valid_i, d_write_i, mmio_busy_i,
  input logic [31:0] if_addr_i, d_addr_i, d_wdata_i,
  input logic [3:0] d_strb_i, observed_word_i
);
  localparam logic [31:0] RAM_BASE = 32'h8000_0000;
  logic if_ready, d_ready, d_fault;
  logic [1:0] if_fault;
  logic [31:0] if_data, d_rdata, shadow, upper_address;
  logic [3:0] known;
  logic [31:0] observed_address;
  logic past_valid = 0;

  assign observed_address = RAM_BASE + {26'b0, observed_word_i, 2'b00};
  assign upper_address = if_addr_i + 32'd2;
  mcu_shared_memory #(.ROM_BYTES(8), .RAM_BYTES(64), .FETCH_LINES(FETCH_LINES), .ROM_ADDR_REG(1)) dut (
    .clk_i, .rst_ni, .if_valid_i, .if_addr_i, .if_ready_o(if_ready),
    .if_data_o(if_data), .if_fault_o(if_fault), .d_valid_i, .d_write_i, .mmio_busy_i,
    .d_addr_i, .d_wdata_i, .d_strb_i, .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata)
  );

  always @(posedge clk_i) begin
    past_valid <= 1;
    if (!past_valid) assume (!rst_ni);
    if (past_valid) begin
      assume (observed_word_i == $past(observed_word_i));
      if ($past(rst_ni)) assume (rst_ni);
      if ($past(rst_ni && d_valid_i && !d_ready)) begin
        assume (d_valid_i && $stable(d_addr_i) && $stable(d_write_i));
        assume ($stable(d_wdata_i) && $stable(d_strb_i));
      end
    end
    assume (!if_addr_i[0]);
    if (!rst_ni) begin
      known <= 0;
    end else begin
      // Track writes to an arbitrary SRAM word, including each byte lane.
      if (d_valid_i && d_ready && !d_fault && d_write_i && d_addr_i[31:2] == observed_address[31:2]) begin
        for (int lane = 0; lane < 4; lane++)
          if (d_strb_i[lane]) begin
            shadow[lane*8 +: 8] <= d_wdata_i[lane*8 +: 8];
            known[lane] <= 1;
          end
      end
      if (known == 4'b1111) begin
        if (d_valid_i && d_ready && !d_fault && !d_write_i && d_addr_i[31:2] == observed_address[31:2])
          assert (d_rdata == shadow);
        if (if_valid_i && if_ready && !if_fault[0] && if_addr_i[31:2] == observed_address[31:2])
          assert (if_data[15:0] == (if_addr_i[1] ? shadow[31:16] : shadow[15:0]));
        if (if_valid_i && if_ready && if_fault == 0 && if_data[1:0] == 2'b11 &&
            upper_address[31:2] == observed_address[31:2])
          assert (if_data[31:16] == (upper_address[1] ? shadow[31:16] : shadow[15:0]));
      end
    end
  end
endmodule
