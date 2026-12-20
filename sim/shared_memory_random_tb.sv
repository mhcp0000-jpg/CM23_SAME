module shared_memory_random_tb #(
  parameter int FETCH_LINES = 16,
  parameter bit ROM_ADDR_REG = 1,
  parameter logic [31:0] SEED = 32'h23a5_1234,
  parameter int RANDOM_CYCLES = 40000,
  parameter int RAM_BYTES = 1024,
  parameter bit FULL_READBACK = 0
);
  localparam logic [31:0] RAM = 32'h8000_0000;
  localparam int SIZE = RAM_BYTES;
  logic clk = 0, rst_n = 0;
  always #5 clk = !clk;
  logic if_valid = 0, if_ready, d_valid = 0, d_write = 0, d_ready, d_fault, mmio_busy = 0;
  logic [31:0] if_addr = 0, if_data, d_addr = 0, d_wdata = 0, d_rdata;
  logic [3:0] d_strb = 0;
  logic [1:0] if_fault;
  logic [31:0] expected [0:SIZE/4-1];
  logic [31:0] random_state = SEED;
  int fetches = 0, reads = 0, writes = 0, conflicts = 0;
  int cycles = 0;
  int readback_words = 0;
  logic d_completed, fetch_completed;
  logic [15:0] low_half, high_half;
  int index_word;

  mcu_shared_memory #(.ROM_BYTES(1024), .RAM_BYTES(SIZE), .FETCH_LINES(FETCH_LINES),
                      .ROM_ADDR_REG(ROM_ADDR_REG)) dut (
    .clk_i(clk), .rst_ni(rst_n), .if_valid_i(if_valid), .if_addr_i(if_addr),
    .if_ready_o(if_ready), .if_data_o(if_data), .if_fault_o(if_fault),
    .d_valid_i(d_valid), .d_write_i(d_write), .mmio_busy_i(mmio_busy),
    .d_addr_i(d_addr), .d_wdata_i(d_wdata), .d_strb_i(d_strb),
    .d_ready_o(d_ready), .d_fault_o(d_fault), .d_rdata_o(d_rdata)
  );
  function automatic logic [31:0] rng(input logic [31:0] state);
    logic [31:0] result;
    result = state ^ (state << 13);
    result = result ^ (result >> 17);
    return result ^ (result << 5);
  endfunction

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
    // Initialize through actual write requests so the reference and RTL have
    // the same bytes without hierarchical memory access.
    for (int i = 0; i < SIZE/4; i++) begin
      random_state = rng(random_state);
      d_valid = 1; d_write = 1; d_addr = RAM + 32'(4*i);
      d_wdata = random_state; d_strb = 15;
      expected[i] = random_state;
      @(posedge clk); if (!d_ready || d_fault) $fatal(1, "init write");
      @(negedge clk);
    end
    d_valid = 0;
    if (FULL_READBACK) begin
      // Exercise every physical bank/row before mixed traffic, so an address
      // alias or truncated row bit cannot be hidden by random access choices.
      for (int i = 0; i < SIZE/4; i++) begin
        d_valid = 1; d_write = 0; d_addr = RAM + 32'(4*i);
        @(posedge clk);
        while (!d_ready) @(posedge clk);
        if (d_fault || d_rdata !== expected[i])
          $fatal(1, "Full SRAM readback word=%0d actual=%h expected=%h", i, d_rdata, expected[i]);
        readback_words++;
        @(negedge clk);
      end
      d_valid = 0;
    end
    for (cycles = 0; cycles < RANDOM_CYCLES; cycles++) begin
      random_state = rng(random_state);
      if (!d_valid || d_completed) begin
        d_valid = random_state[0];
        d_write = random_state[1];
        d_addr = RAM + (SIZE == 1024 ? {22'b0, random_state[11:4], 2'b0} :
                        (rng(random_state ^ 32'hb4c391a7) & 32'(SIZE-4)));
        d_wdata = rng(random_state);
        d_strb = random_state[15:12];
      end
      // Exercise sequential flow, redirects, repeated fetches and
      // independently scheduled MMIO occupancy.
      if (!if_valid || fetch_completed || random_state[19:17] == 0) begin
        if_valid = random_state[20];
        if (random_state[22:21] == 0 || !fetch_completed)
          if_addr = RAM + (SIZE == 1024 ? {22'b0, random_state[30:22], 1'b0} :
                           (rng(random_state ^ 32'h8f271c53) & 32'(SIZE-2)));
        else
          if_addr = RAM + ((if_addr - RAM + (if_data[1:0] == 3 ? 4 : 2)) & (SIZE-1));
      end
      mmio_busy = !d_valid && random_state[23:22] == 0;
      @(posedge clk);
      d_completed = d_valid && d_ready;
      fetch_completed = if_valid && if_ready;
      if (dut.take_fetch && (dut.take_data || mmio_busy)) $fatal(1, "double grant");
      if (if_valid && d_valid) conflicts++;
      if (fetch_completed) begin
        index_word = int'((if_addr-RAM) >> 2);
        low_half = if_addr[1] ? expected[index_word][31:16] : expected[index_word][15:0];
        high_half = if_addr[1] ? (index_word == SIZE/4-1 ? 16'b0 : expected[index_word+1][15:0]) :
                                expected[index_word][31:16];
        if (if_fault[0] || if_fault[1] != (if_addr == RAM+SIZE-2) || if_data[15:0] !== low_half)
          $fatal(1, "fetch address=%h data=%h expected=%h fault=%b", if_addr, if_data, low_half, if_fault);
        if (low_half[1:0] == 3 && !if_fault[1] && if_data[31:16] !== high_half)
          $fatal(1, "crossing instruction address=%h data=%h expected=%h%h", if_addr, if_data, high_half, low_half);
        fetches++;
      end
      if (d_completed) begin
        index_word = int'((d_addr-RAM) >> 2);
        if (d_fault) $fatal(1, "mapped data fault");
        if (d_write) begin
          for (int lane = 0; lane < 4; lane++)
            if (d_strb[lane]) expected[index_word][lane*8 +: 8] = d_wdata[lane*8 +: 8];
          writes++;
        end else begin
          if (d_rdata !== expected[index_word])
            $fatal(1, "read address=%h got=%h expected=%h", d_addr, d_rdata, expected[index_word]);
          reads++;
        end
      end
      @(negedge clk);
    end
    if (fetches < 1000 || reads < 1000 || writes < 1000 || conflicts < 1000)
      $fatal(1, "insufficient random coverage");
    $display("PASS shared memory random cycles=%0d fetches=%0d reads=%0d writes=%0d conflicts=%0d seed=%h lines=%0d ram_bytes=%0d readback_words=%0d",
             cycles, fetches, reads, writes, conflicts, SEED, FETCH_LINES, RAM_BYTES, readback_words);
    $finish;
  end
endmodule
