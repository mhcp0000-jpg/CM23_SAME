module mcu_shared_memory #(
  parameter logic [31:0] ROM_BASE = 32'h0001_0000,
  parameter logic [31:0] RAM_BASE = 32'h8000_0000,
  parameter integer ROM_BYTES = 4096,
  parameter integer RAM_BYTES = 65536,
  parameter ROM_INIT = ""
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
  typedef enum logic [1:0] {IDLE, FETCH_FIRST, FETCH_SECOND, DATA_READ} read_kind;
  read_kind response_q;
  logic [31:0] rom [0:ROM_BYTES/4-1];
  wire [31:0] bank_data [0:3];
  logic [31:0] bus_addr, rom_data_q, read_data, fetch_tag_q, half_tag_q;
  logic [15:0] first_half_q;
  logic [1:0] bank, bank_q;
  logic response_rom_q, half_valid_q, first_hit, second_hit, need_second;
  logic lo_mapped, hi_mapped, d_rom, d_ram, take_data, take_fetch;
  logic bus_rom, bus_ram, read_request, write_request;
  logic [31:0] fetch_upper;

  initial begin
    if (ROM_BYTES < 8 || (ROM_BYTES & (ROM_BYTES-1)) != 0 || (ROM_BASE & (ROM_BYTES-1)) != 0)
      $fatal(1, "ROM size must be a power of two and base must be size-aligned");
    if (RAM_BYTES < 32 || (RAM_BYTES & (RAM_BYTES-1)) != 0 || (RAM_BASE & (RAM_BYTES-1)) != 0)
      $fatal(1, "RAM size must be a power of two and base must be size-aligned");
    for (int word_index = 0; word_index < ROM_BYTES/4; word_index++)
      rom[word_index] = 32'h0000_006f;
    if (ROM_INIT != "") $readmemh(ROM_INIT, rom);
  end

  function automatic logic mapped(input logic [31:0] addr);
    return addr - ROM_BASE < ROM_BYTES || addr - RAM_BASE < RAM_BYTES;
  endfunction

  assign fetch_upper = if_addr_i + 2;
  assign lo_mapped = mapped(if_addr_i);
  assign hi_mapped = mapped(fetch_upper);
  assign first_hit = response_q == FETCH_FIRST && fetch_tag_q == if_addr_i;
  assign second_hit = response_q == FETCH_SECOND && fetch_tag_q == if_addr_i;
  assign need_second = if_addr_i[1] && hi_mapped &&
                       ((first_hit && read_data[17:16] == 2'b11) ||
                        (half_valid_q && half_tag_q == if_addr_i));
  assign if_fault_o = {!hi_mapped, !lo_mapped};
  assign if_ready_o = !lo_mapped || (!write_request &&
                      (second_hit || (first_hit && !need_second)));
  assign if_data_o = second_hit ? {read_data[15:0], first_half_q} :
                     if_addr_i[1] ? {16'b0, read_data[31:16]} : read_data;

  assign d_rom = d_addr_i - ROM_BASE < ROM_BYTES;
  assign d_ram = d_addr_i - RAM_BASE < RAM_BYTES;
  assign d_fault_o = (!d_rom && !d_ram) || (d_write_i && !d_ram);
  assign d_ready_o = d_fault_o || d_write_i || response_q == DATA_READ;
  assign d_rdata_o = read_data;
  assign take_data = rst_ni && d_valid_i && !d_fault_o && response_q != DATA_READ;
  assign take_fetch = rst_ni && if_valid_i && lo_mapped && !if_ready_o && !take_data && !mmio_busy_i;
  assign bus_addr = take_data ? d_addr_i : need_second ? fetch_upper : if_addr_i;
  assign bus_rom = bus_addr - ROM_BASE < ROM_BYTES;
  assign bus_ram = bus_addr - RAM_BASE < RAM_BYTES;
  assign bank = bus_addr[BANK_AW+3:BANK_AW+2];
  assign read_request = take_fetch || (take_data && !d_write_i);
  assign write_request = take_data && d_write_i;
  assign read_data = response_rom_q ? rom_data_q : bank_data[bank_q];

  for (genvar b = 0; b < 4; b++) begin : g_bank
    localparam logic [1:0] BANK_ID = b;
    mcu_sram_1rw #(.WORDS(BANK_WORDS)) u_sram (
      .clk_i, .en_i(bus_ram && bank == BANK_ID && (read_request || write_request)),
      .write_i(write_request), .addr_i(bus_addr[BANK_AW+1:2]),
      .wdata_i(d_wdata_i), .wstrb_i(d_strb_i), .rdata_o(bank_data[BANK_ID])
    );
  end

  always_ff @(posedge clk_i) begin
    if (read_request && bus_rom) rom_data_q <= rom[bus_addr[ROM_AW-1:2]];
    if (!rst_ni) begin
      response_q <= IDLE;
      half_valid_q <= 0;
    end else begin
      response_q <= IDLE;
      if (read_request) begin
        response_q <= take_data ? DATA_READ : need_second ? FETCH_SECOND : FETCH_FIRST;
        response_rom_q <= bus_rom;
        bank_q <= bank;
        if (take_fetch) fetch_tag_q <= if_addr_i;
      end
      if (write_request || half_tag_q != if_addr_i || (if_valid_i && if_ready_o))
        half_valid_q <= 0;
      if (!write_request && if_valid_i && first_hit && need_second) begin
        first_half_q <= read_data[31:16];
        half_tag_q <= if_addr_i;
        half_valid_q <= 1;
      end
    end
  end
endmodule
