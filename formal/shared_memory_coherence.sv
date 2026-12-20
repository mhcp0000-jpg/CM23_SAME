// Inductive coherence lemmas over an arbitrary physical word. A 256-byte
// SRAM contains two different tags for each of the 16 instruction lines.
module shared_memory_coherence #(
  parameter bit CHECK_COHERENCE = 1,
  parameter bit CHECK_SHADOW = 0
) (
  input logic clk_i, rst_ni,
  input logic if_valid_i, d_valid_i, d_write_i, mmio_busy_i,
  input logic [31:0] if_addr_i, d_addr_i, d_wdata_i,
  input logic [3:0] d_strb_i,
  input logic [5:0] observed_word_i
);
  localparam logic [31:0] RAM = 32'h8000_0000;
  logic if_ready, d_ready, d_fault;
  logic [1:0] if_fault;
  logic [31:0] if_data, d_rdata, observed_address, upper_address;
  logic [31:0] bank_word[0:3], observed_data, cached_data;
  logic [31:0] shadow;
  logic [3:0] known;
  logic cached_valid;
  logic past_valid = 0;

  mcu_shared_memory #(.ROM_BYTES(8), .RAM_BYTES(256), .FETCH_LINES(16), .ROM_ADDR_REG(1)) dut (
    .clk_i, .rst_ni, .if_valid_i, .if_addr_i, .if_ready_o(if_ready),
    .if_data_o(if_data), .if_fault_o(if_fault), .d_valid_i, .d_write_i, .mmio_busy_i,
    .d_addr_i, .d_wdata_i, .d_strb_i, .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata)
  );
  assign observed_address = RAM + {24'b0, observed_word_i, 2'b00};
  assign upper_address = if_addr_i + 32'd2;
  for (genvar bank = 0; bank < 4; bank++) begin : g_observe
    assign bank_word[bank] = dut.g_bank[bank].u_sram.mem[observed_word_i[5:2]];
  end
  assign observed_data = bank_word[observed_word_i[1:0]];
  assign cached_valid = dut.g_fetch_cache.valid_q[observed_word_i[4:1]][observed_word_i[0]] &&
                        dut.g_fetch_cache.tag_q[observed_word_i[4:1]] == observed_address[31:7];
  assign cached_data = observed_word_i[0] ? dut.g_fetch_cache.data_q[observed_word_i[4:1]][63:32] :
                                            dut.g_fetch_cache.data_q[observed_word_i[4:1]][31:0];

  function automatic logic mapped(input logic [31:0] address);
    return address[31:8] == RAM[31:8] || address[31:3] == (32'h0001_0000 >> 3);
  endfunction
  for (genvar line = 0; line < 16; line++) begin : g_cache_address
    always @(posedge clk_i) if (CHECK_COHERENCE && past_valid && rst_ni) begin
      if (|dut.g_fetch_cache.valid_q[line])
        assert (mapped({dut.g_fetch_cache.tag_q[line], 4'(line), 3'b000}));
    end
  end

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
    if (CHECK_SHADOW) begin
      if (!rst_ni) known <= 0;
      else if (d_valid_i && d_ready && !d_fault && d_write_i &&
               d_addr_i[31:2] == observed_address[31:2]) begin
        for (int lane = 0; lane < 4; lane++) if (d_strb_i[lane]) begin
          known[lane] <= 1;
          shadow[lane*8 +: 8] <= d_wdata_i[lane*8 +: 8];
        end
      end
    end
    if (CHECK_COHERENCE && past_valid && rst_ni) begin
      // Internal invariants make the proof independent of when a word was
      // previously written, filled or evicted, including unknown initial SRAM.
      if (dut.fetch_response) begin
        assert (!dut.fetch_word_q[0]);
        assert (mapped({dut.fetch_word_q, 2'b00}));
      end
      if (dut.fetch_response && dut.fetch_word_q[29:1] == observed_address[31:3])
        assert ((observed_word_i[0] ? dut.read_upper : dut.read_data) == observed_data);
      if (cached_valid) assert (cached_data == observed_data);
      if (d_valid_i && d_ready && !d_fault && !d_write_i && d_addr_i[31:2] == observed_address[31:2])
        assert (d_rdata == observed_data);
      if (if_valid_i && if_ready && !if_fault[0] && if_addr_i[31:2] == observed_address[31:2])
        assert (if_data[15:0] == (if_addr_i[1] ? observed_data[31:16] : observed_data[15:0]));
      if (if_valid_i && if_ready && if_fault == 0 && if_data[1:0] == 2'b11 &&
          upper_address[31:2] == observed_address[31:2])
        assert (if_data[31:16] == (upper_address[1] ? observed_data[31:16] : observed_data[15:0]));
    end
    if (CHECK_SHADOW && past_valid && rst_ni) begin
      // The reference shadow receives only architecturally accepted writes.
      // Compose this lemma with the consumer-to-physical-data proof above.
      for (int lane = 0; lane < 4; lane++) if (known[lane])
        assert (observed_data[lane*8 +: 8] == shadow[lane*8 +: 8]);
    end
  end
endmodule
