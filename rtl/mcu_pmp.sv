module mcu_pmp #(
  parameter int unsigned PADDR_WIDTH = 32,
  parameter int unsigned PMP_ENTRIES = 8,
  parameter int unsigned CHECK_PORTS = 3,
  parameter bit NATURAL_WORD_ACCESS = 1'b0,
  parameter bit DIRECT_MATCH = 1'b1,
  localparam int unsigned PMP_ADDR_WIDTH = PADDR_WIDTH - 2
) (
  input  logic [PMP_ENTRIES*8-1:0]                   pmpcfg_i,
  input  logic [PMP_ENTRIES*PMP_ADDR_WIDTH-1:0]      pmpaddr_i,
  input  logic [CHECK_PORTS-1:0]                      check_valid_i,
  input  logic [CHECK_PORTS-1:0][PADDR_WIDTH-1:0]     check_address_i,
  input  logic [CHECK_PORTS-1:0][2:0]                 check_size_i,
  // Bit 0/1/2 request read/write/execute permission respectively.
  input  logic [CHECK_PORTS-1:0][2:0]                 check_access_i,
  input  logic [CHECK_PORTS-1:0]                      check_machine_i,
  output logic [CHECK_PORTS-1:0]                      allow_o,
  output logic [CHECK_PORTS-1:0]                      matched_o,
  output logic [CHECK_PORTS-1:0][PADDR_WIDTH-1:0]     fault_address_o
);

  logic [7:0] entry_cfg_decoded [0:PMP_ENTRIES-1];
  logic [1:0] entry_mode_decoded [0:PMP_ENTRIES-1];
  logic [PADDR_WIDTH:0] region_low_decoded [0:PMP_ENTRIES-1];
  logic [PADDR_WIDTH:0] region_high_decoded [0:PMP_ENTRIES-1];
  logic [PMP_ADDR_WIDTH-1:0] napot_prefix_ones [0:PMP_ENTRIES-1];
  logic [PMP_ADDR_WIDTH-1:0] napot_high_base [0:PMP_ENTRIES-1];
  logic [PMP_ADDR_WIDTH:0] napot_high_encoded [0:PMP_ENTRIES-1];
  function automatic logic [PMP_ADDR_WIDTH:0] napot_exclusive_high(
    input logic [PMP_ADDR_WIDTH-1:0] address
  );
    logic [PMP_ADDR_WIDTH-1:0] all_ones, at_most_one_zero;
    logic [PMP_ADDR_WIDTH-1:0] lower_neutral, high_base;
    logic [PMP_ADDR_WIDTH:0] result;
    all_ones=address;
    at_most_one_zero='1;
    // Filling the first zero in the encoded address makes the increment
    // carry into bit k true iff address[k-1:0] has at most one zero.
    // Compute those two associative prefix properties together, instead of
    // detecting trailing ones and THEN incrementing the modified address.
    for (int stride=1; stride<PMP_ADDR_WIDTH; stride*=2) begin
      lower_neutral=(PMP_ADDR_WIDTH'(1)<<stride)-1'b1;
      at_most_one_zero=(at_most_one_zero & ((all_ones<<stride)|lower_neutral)) |
                       (all_ones & (at_most_one_zero<<stride));
      all_ones &= (all_ones<<stride)|lower_neutral;
    end
    high_base=address | ((all_ones<<1)|PMP_ADDR_WIDTH'(1));
    result= {1'b0,high_base} ^ {at_most_one_zero,1'b1};
    return result;
  endfunction
  for (genvar entry=0; entry<PMP_ENTRIES; entry++) begin : g_napot_prefix
    assign napot_high_base[entry] =
      pmpaddr_i[entry*PMP_ADDR_WIDTH +: PMP_ADDR_WIDTH] |
      ((napot_prefix_ones[entry] << 1) | PMP_ADDR_WIDTH'(1));
    // Keep the physical-space carry, but derive it together with every
    // lower carry from the original address (at most one zero per prefix).
    assign napot_high_encoded[entry] = napot_exclusive_high(
      pmpaddr_i[entry*PMP_ADDR_WIDTH +: PMP_ADDR_WIDTH]);
    for (genvar bit_index=0; bit_index<PMP_ADDR_WIDTH; bit_index++) begin : g_bit
      assign napot_prefix_ones[entry][bit_index] =
        &pmpaddr_i[entry*PMP_ADDR_WIDTH +: bit_index+1];
    end
  end

  // Decode each PMP entry once, independently of the number of access ports.
  // In particular, NAPOT trailing-one detection and TOR bound construction
  // are shared by IFU and both LSU checks instead of being replicated inside
  // every port/entry comparison cone.
  always_comb begin : p_predecode
    for (int unsigned entry = 0; entry < PMP_ENTRIES; entry++) begin
      logic [PMP_ADDR_WIDTH-1:0] entry_addr;
      logic [PMP_ADDR_WIDTH-1:0] previous_addr;
      logic [PMP_ADDR_WIDTH-1:0] napot_low_mask;

      entry_cfg_decoded[entry] = pmpcfg_i[entry*8 +: 8];
      entry_mode_decoded[entry] = entry_cfg_decoded[entry][4:3];
      region_low_decoded[entry] = '0;
      region_high_decoded[entry] = '0;
      entry_addr = pmpaddr_i[entry*PMP_ADDR_WIDTH +: PMP_ADDR_WIDTH];
      previous_addr = '0;
      if (entry != 0)
        previous_addr = pmpaddr_i[(entry-1)*PMP_ADDR_WIDTH +:
                                  PMP_ADDR_WIDTH];
      napot_low_mask = napot_prefix_ones[entry];

      case (entry_mode_decoded[entry])
        2'b01: begin // TOR
          if (entry != 0)
            region_low_decoded[entry] = {1'b0, previous_addr, 2'b00};
          region_high_decoded[entry] = {1'b0, entry_addr, 2'b00};
        end
        2'b10: begin // NA4
          region_low_decoded[entry] = {1'b0, entry_addr, 2'b00};
          region_high_decoded[entry] = region_low_decoded[entry] +
                                           (PADDR_WIDTH+1)'(4);
        end
        2'b11: begin // NAPOT
          if (&entry_addr[PMP_ADDR_WIDTH-2:0]) begin
            region_low_decoded[entry] = '0;
            region_high_decoded[entry] = '0;
            region_high_decoded[entry][PADDR_WIDTH] = 1'b1;
          end else begin
            region_low_decoded[entry] = {1'b0,
              (entry_addr & ~napot_low_mask), 2'b00};
            // N trailing ones encode 2^(N+3) bytes. Preserve the exclusive
            // bound, including carry at the physical address-space end.
            region_high_decoded[entry] = {napot_high_encoded[entry], 2'b00};
          end
        end
        default: begin
        end
      endcase
    end
  end

  // All regions and accesses retain exclusive high bounds. One extra bit
  // represents exactly 2**PADDR_WIDTH and detects physical-address wrap.
  always_comb begin : p_lookup
    allow_o = '0;
    matched_o = '0;
    fault_address_o = check_address_i;

    for (int unsigned port = 0; port < CHECK_PORTS; port++) begin
      logic [PMP_ENTRIES-1:0] overlap_vector;
      logic [PMP_ENTRIES-1:0] deny_vector;
      logic [PMP_ENTRIES-1:0] first_match_vector;
      logic [PADDR_WIDTH:0] access_low;
      logic [PADDR_WIDTH:0] access_high;
      logic [PADDR_WIDTH:0] access_bytes;
      logic [PADDR_WIDTH:0] address_space_end;
      logic access_in_range;

      overlap_vector = '0;
      deny_vector = '0;
      first_match_vector = '0;
      access_low = {1'b0, check_address_i[port]};
      access_bytes = (PADDR_WIDTH+1)'(1) << check_size_i[port];
      access_high = access_low + access_bytes;
      address_space_end = '0;
      address_space_end[PADDR_WIDTH] = 1'b1;
      access_in_range = (access_bytes != 0) &&
                        (access_high <= address_space_end);
      if (NATURAL_WORD_ACCESS)
        access_in_range = check_size_i[port] == 0 ||
                          (check_size_i[port] == 1 && !access_low[0]) ||
                          (check_size_i[port] == 2 && access_low[1:0] == 0);

      // No matching entry permits M-mode accesses, but S/U accesses require
      // a matching entry. An access that wraps the physical address space is
      // always rejected.
      allow_o[port] = check_machine_i[port] &&
                      access_in_range;

      for (int unsigned entry = 0; entry < PMP_ENTRIES; entry++) begin
        logic overlaps;
        logic full_match;
        logic permissions_ok;
        if (NATURAL_WORD_ACCESS && DIRECT_MATCH) begin
          // TOR uses two word-address comparisons. NA4 is an equality and
          // NAPOT is a masked equality; neither needs an exclusive bound
          // increment, especially for the largest encodable region.
          logic [PMP_ADDR_WIDTH-1:0] word_address, entry_address, previous_address, napot_mask;
          word_address = access_low[PADDR_WIDTH-1:2];
          entry_address = pmpaddr_i[entry*PMP_ADDR_WIDTH +: PMP_ADDR_WIDTH];
          previous_address = '0;
          if (entry != 0)
            previous_address = pmpaddr_i[(entry-1)*PMP_ADDR_WIDTH +: PMP_ADDR_WIDTH];
          napot_mask = (napot_prefix_ones[entry] << 1) | PMP_ADDR_WIDTH'(1);
          case (entry_mode_decoded[entry])
            2'b01: overlaps = word_address >= previous_address && word_address < entry_address;
            2'b10: overlaps = word_address == entry_address;
            2'b11: overlaps = ((word_address ^ entry_address) & ~napot_mask) == 0;
            default: overlaps = 0;
          endcase
          full_match = overlaps;
        end else if (NATURAL_WORD_ACCESS) begin
          // Every PMP boundary is word-aligned. A naturally aligned byte,
          // halfword or word cannot cross a PMP boundary, so the starting
          // address alone determines both overlap and containment.
          overlaps = access_in_range &&
                     (access_low >= region_low_decoded[entry]) &&
                     (access_low < region_high_decoded[entry]);
          full_match = overlaps;
        end else begin
          overlaps = (region_high_decoded[entry] > region_low_decoded[entry]) &&
                     (access_low < region_high_decoded[entry]) &&
                     (access_high > region_low_decoded[entry]);
          full_match = overlaps &&
                       (access_low >= region_low_decoded[entry]) &&
                       (access_high <= region_high_decoded[entry]) &&
                       access_in_range;
        end
        permissions_ok =
          ((check_access_i[port] & ~entry_cfg_decoded[entry][2:0]) ==
           3'b000) &&
          !(entry_cfg_decoded[entry][1] && !entry_cfg_decoded[entry][0]);

        overlap_vector[entry] = overlaps;
        deny_vector[entry] = (!(check_machine_i[port] &&
             !entry_cfg_decoded[entry][7]) && !permissions_ok);
        if (!NATURAL_WORD_ACCESS)
          deny_vector[entry] |= !full_match;
      end

      // Compare every entry in parallel, then qualify the lowest-index
      // overlap with a prefix reduction. Do not chain full-match/permission
      // muxes across the entries: a late address decode must reach only the
      // winning entry's decision, not every subsequent priority mux.
      for (int unsigned entry = 0; entry < PMP_ENTRIES; entry++) begin
        logic earlier_overlap;
        earlier_overlap = 1'b0;
        for (int unsigned earlier = 0; earlier < entry; earlier++)
          earlier_overlap |= overlap_vector[earlier];
        first_match_vector[entry] = overlap_vector[entry] && !earlier_overlap;
      end
      if (NATURAL_WORD_ACCESS) begin
        // For natural accesses, containment is identical to overlap. Let
        // address comparison, permission and alignment run in parallel.
        matched_o[port] = access_in_range && (|overlap_vector);
        allow_o[port] = access_in_range && (check_machine_i[port] || (|overlap_vector)) &&
                        !(|(first_match_vector & deny_vector));
      end else begin
        matched_o[port] = |overlap_vector;
        if (|overlap_vector)
          allow_o[port] = !(|(first_match_vector & deny_vector));
      end

      if (!check_valid_i[port]) begin
        allow_o[port] = 1'b1;
        matched_o[port] = 1'b0;
      end
    end
  end

  initial begin : p_parameter_checks
    if (PADDR_WIDTH < 4)
      $fatal(1, "PMP requires at least a 4-bit physical address");
    if ((PMP_ENTRIES == 0) || (CHECK_PORTS == 0))
      $fatal(1, "PMP entry and check-port counts must be non-zero");
  end
endmodule
