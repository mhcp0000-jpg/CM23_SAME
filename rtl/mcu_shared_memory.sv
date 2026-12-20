module mcu_shared_memory #(
  parameter logic [31:0] ROM_BASE = 32'h0001_0000,
  parameter logic [31:0] RAM_BASE = 32'h8000_0000,
  parameter integer ROM_BYTES = 4096,
  parameter integer RAM_BYTES = 65536,
  parameter ROM_INIT = "",
  parameter bit FETCH_BUFFER = 1'b1,
  parameter bit PREFETCH = 1'b1,
  parameter bit WIDE_FETCH = 1'b1,
  parameter int FETCH_LINES = 1,
  parameter bit ROM_ADDR_REG = 1'b0
) (
  input logic clk_i, rst_ni,
  input logic if_valid_i,
  input logic [31:0] if_addr_i,
  output logic if_ready_o,
  output logic [31:0] if_data_o,
  output logic [1:0] if_fault_o,
  input logic d_valid_i, d_write_i, mmio_busy_i,
  input logic [31:0] d_addr_i, d_wdata_i,
  input logic [3:0] d_strb_i,
  output logic d_ready_o, d_fault_o,
  output logic [31:0] d_rdata_o
);
  localparam integer BANK_WORDS = RAM_BYTES / 16;
  localparam integer BANK_AW = $clog2(BANK_WORDS);
  localparam integer ROM_AW = $clog2(ROM_BYTES);
  typedef enum logic [1:0] {IDLE, FETCH_READ, DATA_READ} read_kind;
  read_kind response_q;
  logic [31:0] rom [0:ROM_BYTES/4-1];
  wire [31:0] bank_data [0:3];
  logic [31:0] bus_addr, selected_addr, rom_data_q, rom_upper_q, read_data, read_upper;
  logic [29:0] fetch_word_q, first_word, second_word;
  logic [1:0] bank, bank_q;
  logic response_rom_q, first_hit, second_hit, need_second, fetch_response;
  logic [1:0] buffer_valid_q;
  logic [29:0] buffer_word_q [0:1];
  logic [31:0] buffer_data_q [0:1];
  logic [31:0] first_data, second_data;
  logic prefetch_next;
  logic write_overlaps_fetch;
  logic [1:0] write_overlaps_buffer;
  logic lo_mapped, hi_mapped, d_rom, d_ram, take_data, take_fetch;
  logic bus_rom, bus_ram, read_request, write_request;
  logic [31:0] fetch_upper;
  logic [ROM_AW-3:0] rom_address_q;

  initial begin
    if (ROM_BYTES < 8 || (ROM_BYTES & (ROM_BYTES-1)) != 0 || (ROM_BASE & (ROM_BYTES-1)) != 0)
      $fatal(1, "ROM size must be a power of two and base must be size-aligned");
    if (RAM_BYTES < 32 || (RAM_BYTES & (RAM_BYTES-1)) != 0 || (RAM_BASE & (RAM_BYTES-1)) != 0)
      $fatal(1, "RAM size must be a power of two and base must be size-aligned");
    if (FETCH_LINES < 1 || (FETCH_LINES & (FETCH_LINES-1)) != 0 || FETCH_LINES > 64)
      $fatal(1, "FETCH_LINES must be a power of two from 1 to 64");
    for (int word_index = 0; word_index < ROM_BYTES/4; word_index++)
      rom[word_index] = 32'h0000_006f;
    if (ROM_INIT != "") $readmemh(ROM_INIT, rom);
  end

  function automatic logic in_rom(input logic [31:0] addr);
    return (addr & ~(32'(ROM_BYTES)-1)) == ROM_BASE;
  endfunction
  function automatic logic in_ram(input logic [31:0] addr);
    return (addr & ~(32'(RAM_BYTES)-1)) == RAM_BASE;
  endfunction
  function automatic logic mapped(input logic [31:0] addr);
    return in_rom(addr) || in_ram(addr);
  endfunction

  assign fetch_upper = if_addr_i + 2;
  assign lo_mapped = mapped(if_addr_i);
  assign hi_mapped = mapped(fetch_upper);
  assign first_word = if_addr_i[31:2];
  assign second_word = first_word + 30'd1;
  assign fetch_response = response_q == FETCH_READ;
  if (WIDE_FETCH && FETCH_BUFFER && FETCH_LINES > 1) begin : g_fetch_cache
    localparam int INDEX_BITS = $clog2(FETCH_LINES);
    localparam int TAG_BITS = 29 - INDEX_BITS;
    logic [1:0] valid_q [0:FETCH_LINES-1];
    logic [TAG_BITS-1:0] tag_q [0:FETCH_LINES-1];
    logic [63:0] data_q [0:FETCH_LINES-1];
    logic [INDEX_BITS-1:0] first_index, second_index, response_index;
    assign first_index = first_word[INDEX_BITS:1];
    assign second_index = second_word[INDEX_BITS:1];
    assign response_index = fetch_word_q[INDEX_BITS:1];

    always_comb begin
      first_hit = valid_q[first_index][first_word[0]] &&
                  tag_q[first_index] == first_word[29:INDEX_BITS+1];
      second_hit = valid_q[second_index][second_word[0]] &&
                   tag_q[second_index] == second_word[29:INDEX_BITS+1];
      first_data = first_word[0] ? data_q[first_index][63:32] : data_q[first_index][31:0];
      second_data = second_word[0] ? data_q[second_index][63:32] : data_q[second_index][31:0];
      if (fetch_response && fetch_word_q[29:1] == first_word[29:1]) begin
        first_hit = 1;
        first_data = first_word[0] ? read_upper : read_data;
      end
      if (fetch_response && fetch_word_q[29:1] == second_word[29:1]) begin
        second_hit = 1;
        second_data = second_word[0] ? read_upper : read_data;
      end
    end

    for (genvar line = 0; line < FETCH_LINES; line++) begin : g_line
      always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
          valid_q[line] <= 0;
        end else if (fetch_response && response_index == INDEX_BITS'(line)) begin
          tag_q[line] <= fetch_word_q[29:INDEX_BITS+1];
          data_q[line] <= {read_upper, read_data};
          valid_q[line][0] <= !(write_request && d_addr_i[31:2] == fetch_word_q);
          valid_q[line][1] <= !(write_request && d_addr_i[31:2] == (fetch_word_q | 30'd1));
        end else if (write_request && d_addr_i[INDEX_BITS+2:3] == INDEX_BITS'(line) &&
                     d_addr_i[31:INDEX_BITS+3] == tag_q[line]) begin
          valid_q[line][d_addr_i[2]] <= 0;
        end
      end
    end
  end else begin : g_recent_words
  always_comb begin
    first_hit = 0;
    second_hit = 0;
    first_data = 0;
    second_data = 0;
    for (int index = 1; index >= 0; index--) begin
      if (buffer_valid_q[index] && buffer_word_q[index] == first_word) begin
        first_hit = 1;
        first_data = buffer_data_q[index];
      end
      if (buffer_valid_q[index] && buffer_word_q[index] == second_word) begin
        second_hit = 1;
        second_data = buffer_data_q[index];
      end
    end
    if (fetch_response && fetch_word_q == first_word) begin
      first_hit = 1;
      first_data = read_data;
    end
    if (fetch_response && fetch_word_q == second_word) begin
      second_hit = 1;
      second_data = read_data;
    end
    if (WIDE_FETCH && fetch_response && fetch_word_q + 30'd1 == first_word) begin
      first_hit = 1;
      first_data = read_upper;
    end
    if (WIDE_FETCH && fetch_response && fetch_word_q + 30'd1 == second_word) begin
      second_hit = 1;
      second_data = read_upper;
    end
  end
  end
  assign need_second = first_hit && if_addr_i[1] && hi_mapped && first_data[17:16] == 2'b11;
  assign if_fault_o = {!hi_mapped, !lo_mapped};
  assign if_ready_o = !lo_mapped || (!write_overlaps_fetch && first_hit &&
                      (!need_second || second_hit));
  assign if_data_o = if_addr_i[1] ? {second_data[15:0], first_data[31:16]} : first_data;

  assign d_rom = in_rom(d_addr_i);
  assign d_ram = in_ram(d_addr_i);
  assign d_fault_o = (!d_rom && !d_ram) || (d_write_i && !d_ram);
  assign d_ready_o = d_fault_o || d_write_i || response_q == DATA_READ;
  assign d_rdata_o = read_data;
  assign take_data = rst_ni && d_valid_i && !d_fault_o && response_q != DATA_READ;
  // While the current instruction is consumed, start the following word on
  // an otherwise idle bus. Speculative reads are confined to side-effect-free
  // ROM/SRAM, and the core checks PMP again when it consumes that instruction.
  assign prefetch_next = FETCH_BUFFER && PREFETCH && if_valid_i && if_ready_o &&
                         lo_mapped && mapped({second_word, 2'b0}) && !second_hit;
  assign take_fetch = rst_ni && if_valid_i && lo_mapped &&
                      (!if_ready_o || prefetch_next) && !take_data && !mmio_busy_i;
  assign selected_addr = (prefetch_next || need_second) ? {second_word, 2'b0} : {first_word, 2'b0};
  assign bus_addr = take_data ? d_addr_i : WIDE_FETCH ? {selected_addr[31:3], 3'b0} : selected_addr;
  assign bus_rom = in_rom(bus_addr);
  assign bus_ram = in_ram(bus_addr);
  assign bank = WIDE_FETCH ? bus_addr[3:2] : bus_addr[BANK_AW+3:BANK_AW+2];
  assign read_request = take_fetch || (take_data && !d_write_i);
  assign write_request = take_data && d_write_i;
  assign read_data = response_rom_q ? rom_data_q : bank_data[bank_q];
  assign read_upper = response_rom_q ? rom_upper_q : bank_data[bank_q ^ 2'b01];
  assign write_overlaps_fetch = write_request &&
      (d_addr_i[31:2] == if_addr_i[31:2] || d_addr_i[31:2] == fetch_upper[31:2]);
  for (genvar entry = 0; entry < 2; entry++) begin
    assign write_overlaps_buffer[entry] = write_request && d_addr_i[31:2] == buffer_word_q[entry];
  end

  for (genvar b = 0; b < 4; b++) begin : g_bank
    localparam logic [1:0] BANK_ID = b;
    mcu_sram_1rw #(.WORDS(BANK_WORDS)) u_sram (
      .clk_i, .en_i(bus_ram && (bank == BANK_ID ||
                               (WIDE_FETCH && take_fetch && (bank ^ 2'b01) == BANK_ID)) &&
                   (read_request || write_request)),
      .write_i(write_request),
      .addr_i(WIDE_FETCH ? bus_addr[BANK_AW+3:4] : bus_addr[BANK_AW+1:2]),
      .wdata_i(d_wdata_i), .wstrb_i(d_strb_i), .rdata_o(bank_data[BANK_ID])
    );
  end

  if (ROM_ADDR_REG) begin : g_rom_address
    // With a logic ROM, register the address at the request edge and put
    // its decode on the response cycle. The external latency is unchanged.
    always_ff @(posedge clk_i)
      if (read_request && bus_rom) rom_address_q <= bus_addr[ROM_AW-1:2];
    assign rom_data_q = rom[rom_address_q];
    assign rom_upper_q = rom[rom_address_q | (ROM_AW-2)'(1)];
  end else begin : g_rom_data
    always_ff @(posedge clk_i) begin
      if (read_request && bus_rom) begin
        rom_data_q <= rom[bus_addr[ROM_AW-1:2]];
        if (WIDE_FETCH && take_fetch) rom_upper_q <= rom[bus_addr[ROM_AW-1:2] + 1'b1];
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      response_q <= IDLE;
      buffer_valid_q <= 0;
    end else begin
      response_q <= IDLE;
      if (read_request) begin
        response_q <= take_data ? DATA_READ : FETCH_READ;
        response_rom_q <= bus_rom;
        bank_q <= bank;
        if (take_fetch) fetch_word_q <= bus_addr[31:2];
      end
      // Two recent aligned fetch words permit a compressed instruction and a
      // boundary-crossing 32-bit instruction to share the same memory read.
      buffer_valid_q <= buffer_valid_q & ~write_overlaps_buffer;
      if (!FETCH_BUFFER && if_valid_i && if_ready_o) buffer_valid_q <= 0;
      else if (WIDE_FETCH && fetch_response) begin
        buffer_valid_q[0] <= !(write_request && d_addr_i[31:2] == fetch_word_q);
        buffer_word_q[0] <= fetch_word_q;
        buffer_data_q[0] <= read_data;
        buffer_valid_q[1] <= !(write_request && d_addr_i[31:2] == fetch_word_q + 30'd1);
        buffer_word_q[1] <= fetch_word_q + 30'd1;
        buffer_data_q[1] <= read_upper;
      end else if (fetch_response && !(write_request && d_addr_i[31:2] == fetch_word_q)) begin
        if (!buffer_valid_q[0] || buffer_word_q[0] != fetch_word_q) begin
          buffer_valid_q[1] <= buffer_valid_q[0] && !write_overlaps_buffer[0];
          buffer_word_q[1] <= buffer_word_q[0];
          buffer_data_q[1] <= buffer_data_q[0];
        end
        buffer_valid_q[0] <= 1;
        buffer_word_q[0] <= fetch_word_q;
        buffer_data_q[0] <= read_data;
      end
    end
  end
`ifdef FORMAL
  logic formal_past_valid = 0;
  always @(posedge clk_i) begin
    formal_past_valid <= 1;
    if (!formal_past_valid) assume (!rst_ni);
    if (rst_ni) begin
      assert (!(take_fetch && (take_data || mmio_busy_i)));
      assert (!(read_request && write_request));
      assert (!write_request || (bus_ram && d_ready_o && !d_fault_o));
      assert (!take_fetch || (bus_ram || bus_rom));
      assert (!if_valid_i || !if_ready_o || !lo_mapped || first_hit);
      assert (!if_valid_i || !if_ready_o || !need_second || second_hit);
      if (formal_past_valid && $past(rst_ni)) begin
        assert ((response_q == DATA_READ) == $past(take_data && !d_write_i));
        assert ((response_q == FETCH_READ) == $past(take_fetch));
        if (response_q == FETCH_READ) assert (fetch_word_q == $past(bus_addr[31:2]));
      end
    end
  end
`endif
endmodule
