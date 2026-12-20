module divider_random_tb;
  logic clk = 0, rst_n = 0, start = 0, signed_op = 0, remainder_op = 0;
  logic busy, done;
  logic [31:0] lhs, rhs, result;
  logic [31:0] random_state = 32'hace0_7213;
  int cases = 0, signed_corrections = 0;
  always #5 clk = !clk;

  mcu_divider dut (.clk_i(clk), .rst_ni(rst_n), .start_i(start),
                   .signed_i(signed_op), .remainder_i(remainder_op),
                   .lhs_i(lhs), .rhs_i(rhs), .busy_o(busy), .done_o(done), .result_o(result));

  function automatic logic [31:0] rng(input logic [31:0] state);
    logic [31:0] value;
    value = state ^ (state << 13);
    value ^= value >> 17;
    return value ^ (value << 5);
  endfunction

  task automatic check(input logic [31:0] a, b, input logic signed_mode, rem_mode);
    logic [31:0] expected;
    logic signed [31:0] signed_a, signed_b;
    int elapsed;
    bit correction;
    signed_a = $signed(a);
    signed_b = $signed(b);
    if (b == 0) expected = rem_mode ? a : '1;
    else if (signed_mode && a == 32'h8000_0000 && b == 32'hffff_ffff)
      expected = rem_mode ? 0 : 32'h8000_0000;
    else if (signed_mode) begin
      if (rem_mode) expected = signed_a % signed_b;
      else expected = signed_a / signed_b;
    end else begin
      if (rem_mode) expected = a % b;
      else expected = a / b;
    end
    correction = b != 0 && signed_mode && (rem_mode ? a[31] : (a[31] ^ b[31]));
    @(negedge clk);
    lhs = a; rhs = b; signed_op = signed_mode; remainder_op = rem_mode; start = 1;
    @(negedge clk);
    start = 0;
    elapsed = 0;
    while (!done && elapsed < 40) begin
      @(negedge clk);
      elapsed++;
    end
    if (!done || busy || result !== expected)
      $fatal(1, "division mismatch a=%h b=%h signed=%0d rem=%0d result=%h expected=%h", a,b,signed_mode,rem_mode,result,expected);
    if (elapsed != (b == 0 ? 0 : 32 + int'(correction)))
      $fatal(1, "division latency %0d", elapsed);
    cases++;
    if (correction) signed_corrections++;
  endtask

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
    for (int mode = 0; mode < 4; mode++) begin
      check(32'h8000_0000, 32'hffff_ffff, mode[1], mode[0]);
      check(32'h8000_0000, 0, mode[1], mode[0]);
      check(32'hffff_ffff, 1, mode[1], mode[0]);
      check(0, 32'hffff_ffff, mode[1], mode[0]);
      for (int i = 0; i < 2500; i++) begin
        logic [31:0] a, b;
        random_state = rng(random_state); a = random_state;
        random_state = rng(random_state); b = random_state;
        check(a, b, mode[1], mode[0]);
      end
    end
    $display("PASS divider cases=%0d signed_corrections=%0d", cases, signed_corrections);
    $finish;
  end
endmodule
