module pmp_vectors_tb #(parameter bit NATURAL_WORD_ACCESS = 0);
  logic [63:0] cfg;
  logic [239:0] bounds;
  logic [31:0] address;
  logic [2:0] size, access;
  logic machine, expected, allow;
  string vectors;
  integer file_id, count = 0;
  mcu_pmp #(.CHECK_PORTS(1), .NATURAL_WORD_ACCESS(NATURAL_WORD_ACCESS)) dut (
    .pmpcfg_i(cfg), .pmpaddr_i(bounds), .check_valid_i(1'b1),
    .check_address_i(address), .check_size_i(size), .check_access_i(access),
    .check_machine_i(machine), .allow_o(allow), .matched_o(), .fault_address_o()
  );
  initial begin
    if (!$value$plusargs("vectors=%s", vectors)) $fatal(1, "Missing +vectors");
    file_id = $fopen(vectors, "r");
    if (file_id == 0) $fatal(1, "Cannot open vector file");
    while ($fscanf(file_id, "%h %h %h %h %h %h %h", cfg, bounds, address,
                   size, access, machine, expected) == 7) begin
      #1;
      count++;
      if (allow !== expected)
        $fatal(1, "Vector %0d address=%h allow=%b expected=%b", count, address, allow, expected);
    end
    $fclose(file_id);
    if (count == 0) $fatal(1, "No vectors exercised");
    $display("PASS PMP vectors=%0d", count);
    $finish;
  end
endmodule
