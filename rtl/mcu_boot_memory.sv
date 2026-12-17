module mcu_boot_memory #(
  parameter bit PIPELINED = 1'b1,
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
  input logic d_valid_i, d_write_i,
  input logic [31:0] d_addr_i,
  input logic [3:0] d_strb_i,
  input logic [31:0] d_wdata_i,
  input logic debug_bus_i,
  output logic d_ready_o, d_fault_o,
  output logic [31:0] d_rdata_o,
  output logic sram_accept_o, sram_rsp_valid_o,
  output logic [31:0] sram_rsp_data_o
);
  localparam integer ROM_AW = $clog2(ROM_BYTES);
  localparam integer RAM_AW = $clog2(RAM_BYTES);
  logic [31:0] rom [0:ROM_BYTES/4-1];
  // Fetch invalidation and exclusive data read/write make collision data unused.
  (* no_rw_check *) logic [31:0] ram_even [0:RAM_BYTES/8-1];
  (* no_rw_check *) logic [31:0] ram_odd [0:RAM_BYTES/8-1];

  logic [31:0] if_upper, if_word_addr;
  logic if_lo_ram, if_hi_ram, if_lo_rom, if_hi_rom;
  logic [RAM_AW-4:0] i_even_index, i_odd_index;
  logic [ROM_AW-3:0] i_rom_index, i_rom_next;
  logic [31:0] i_even_q, i_odd_q, i_rom_q, i_rom_next_q;
  logic [31:0] if_tag_q, if_first, if_second;
  logic [1:0] if_fault_q;
  logic if_pending_q, if_ram_q;
  logic invalidate_fetch;

  logic d_ram, d_rom, d_read, d_store, d_split;
  logic d_legacy_q, d_split_q, d_ram_q, d_odd_q;
  logic [31:0] d_even_q, d_odd_data_q, d_rom_q, read_data;

  initial begin
    if (ROM_BYTES < 8 || (ROM_BYTES & (ROM_BYTES - 1)) != 0 || (ROM_BASE & (ROM_BYTES - 1)) != 0)
      $fatal(1, "ROM size must be a power of two and base must be size-aligned");
    if (RAM_BYTES < 8 || (RAM_BYTES & (RAM_BYTES - 1)) != 0 || (RAM_BASE & (RAM_BYTES - 1)) != 0)
      $fatal(1, "RAM size must be a power of two and base must be size-aligned");
    for (int word_index = 0; word_index < ROM_BYTES/4; word_index++)
      rom[word_index] = 32'h0000_006f;
    if (ROM_INIT != "") $readmemh(ROM_INIT, rom);
  end

  assign if_upper = if_addr_i + 2;
  assign if_word_addr = {if_addr_i[31:2], 2'b0};
  assign if_lo_ram = if_addr_i - RAM_BASE < RAM_BYTES;
  assign if_hi_ram = if_upper - RAM_BASE < RAM_BYTES;
  assign if_lo_rom = if_addr_i - ROM_BASE < ROM_BYTES;
  assign if_hi_rom = if_upper - ROM_BASE < ROM_BYTES;
  assign i_even_index = if_addr_i[RAM_AW-1:3] +
                        {{(RAM_AW-4){1'b0}}, (if_addr_i[2] && if_addr_i[1])};
  assign i_odd_index = if_addr_i[RAM_AW-1:3];
  assign i_rom_index = if_addr_i[ROM_AW-1:2];
  assign i_rom_next = i_rom_index + 1'b1;

  assign invalidate_fetch = d_store && if_lo_ram &&
      (d_addr_i[31:2] == if_word_addr[31:2] || d_addr_i[31:2] == if_upper[31:2]);
  assign if_ready_o = if_pending_q && if_tag_q == if_addr_i && !invalidate_fetch;
  assign if_first = if_ram_q ? (if_tag_q[2] ? i_odd_q : i_even_q) : i_rom_q;
  assign if_second = if_ram_q ? (if_tag_q[2] ? i_even_q : i_odd_q) : i_rom_next_q;
  assign if_data_o = if_tag_q[1] ? {if_second[15:0], if_first[31:16]} : if_first;
  assign if_fault_o = if_fault_q;

  assign d_ram = d_addr_i - RAM_BASE < RAM_BYTES;
  assign d_rom = d_addr_i - ROM_BASE < ROM_BYTES;
  assign d_split = PIPELINED && d_ram && !debug_bus_i;
  assign d_read = rst_ni && d_valid_i && !d_write_i && (d_ram || d_rom) &&
                  (d_split || !d_legacy_q);
  assign d_store = rst_ni && d_valid_i && d_write_i && d_ram;
  assign sram_accept_o = d_read && d_split;
  assign d_fault_o = (!d_ram && !d_rom) || (d_write_i && !d_ram);
  assign d_ready_o = d_fault_o || d_write_i || d_legacy_q;
  assign read_data = d_ram_q ? (d_odd_q ? d_odd_data_q : d_even_q) : d_rom_q;
  assign d_rdata_o = read_data;
  assign sram_rsp_valid_o = d_split_q;
  assign sram_rsp_data_o = read_data;

  // Register the fetch address with its response because IF probes are cancellable.
  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      if_pending_q <= 0;
      d_legacy_q <= 0;
      d_split_q <= 0;
    end else begin
      if_pending_q <= if_valid_i && !invalidate_fetch;
      if (if_valid_i) begin
        if_tag_q <= if_addr_i;
        if_ram_q <= if_lo_ram;
        if_fault_q <= {!(if_hi_ram || if_hi_rom), !(if_lo_ram || if_lo_rom)};
      end
      d_legacy_q <= d_read && !d_split;
      d_split_q <= d_read && d_split;
      if (d_read) begin
        d_ram_q <= d_ram;
        d_odd_q <= d_addr_i[2];
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (if_valid_i && !invalidate_fetch) begin
      i_even_q <= ram_even[i_even_index];
      i_odd_q <= ram_odd[i_odd_index];
      i_rom_q <= rom[i_rom_index];
      i_rom_next_q <= rom[i_rom_next];
    end
    if (d_read) begin
      if (d_ram && !d_addr_i[2]) d_even_q <= ram_even[d_addr_i[RAM_AW-1:3]];
      if (d_ram && d_addr_i[2]) d_odd_data_q <= ram_odd[d_addr_i[RAM_AW-1:3]];
      if (d_rom) d_rom_q <= rom[d_addr_i[ROM_AW-1:2]];
    end
    if (d_store) begin
      for (int lane = 0; lane < 4; lane++) begin
        if (d_strb_i[lane]) begin
          if (d_addr_i[2])
            ram_odd[d_addr_i[RAM_AW-1:3]][lane*8 +: 8] <= d_wdata_i[lane*8 +: 8];
          else
            ram_even[d_addr_i[RAM_AW-1:3]][lane*8 +: 8] <= d_wdata_i[lane*8 +: 8];
        end
      end
    end
  end
endmodule
