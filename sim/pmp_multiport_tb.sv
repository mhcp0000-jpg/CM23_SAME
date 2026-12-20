module pmp_multiport_tb;
  logic [63:0] cfg;
  logic [239:0] bounds;
  logic [2:0][31:0] address, fault_address;
  logic [2:0][2:0] size, access;
  logic [2:0] machine, valid, expected_allow, expected_matched, allow, matched;
  logic [31:0] scanned_address;
  logic [2:0] scanned_size, scanned_access;
  logic scanned_machine, scanned_valid, scanned_allow, scanned_matched;
  string vectors;
  integer file_id, count = 0, invalid = 0, denied = 0, matched_count = 0;
  mcu_pmp #(.CHECK_PORTS(3), .NATURAL_WORD_ACCESS(1)) dut (
    .pmpcfg_i(cfg), .pmpaddr_i(bounds), .check_valid_i(valid), .check_address_i(address),
    .check_size_i(size), .check_access_i(access), .check_machine_i(machine),
    .allow_o(allow), .matched_o(matched), .fault_address_o(fault_address)
  );
  initial begin
    if (!$value$plusargs("vectors=%s", vectors)) $fatal(1, "Missing +vectors");
    file_id = $fopen(vectors, "r");
    if (file_id == 0) $fatal(1, "Cannot open vector file");
    while ($fscanf(file_id, "%h %h", cfg, bounds) == 2) begin
      for (int p = 0; p < 3; p++) begin
        if ($fscanf(file_id, "%h %h %h %h %h %h %h", scanned_address, scanned_size, scanned_access,
                    scanned_machine, scanned_valid, scanned_allow, scanned_matched) != 7)
          $fatal(1, "Truncated port vector");
        address[p] = scanned_address;
        size[p] = scanned_size;
        access[p] = scanned_access;
        machine[p] = scanned_machine;
        valid[p] = scanned_valid;
        expected_allow[p] = scanned_allow;
        expected_matched[p] = scanned_matched;
      end
      #1;
      if (allow !== expected_allow || matched !== expected_matched || fault_address !== address)
        $fatal(1, "PMP set %0d allow=%b/%b matched=%b/%b address=%h", count/3,
               allow, expected_allow, matched, expected_matched, address);
      count += 3;
      for (int p = 0; p < 3; p++) begin
        if (!valid[p]) invalid++;
        if (!allow[p]) denied++;
        if (matched[p]) matched_count++;
      end
    end
    $fclose(file_id);
    if (count == 0 || invalid == 0 || denied == 0 || matched_count == 0) $fatal(1, "Missing checks");
    $display("PASS PMP multiport checks=%0d disabled=%0d denied=%0d matched=%0d", count, invalid, denied, matched_count);
    $finish;
  end
endmodule
