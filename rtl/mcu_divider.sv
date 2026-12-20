module mcu_divider (
  input  logic        clk_i, rst_ni, start_i, signed_i, remainder_i,
  input  logic [31:0] lhs_i, rhs_i,
  output logic        busy_o, done_o,
  output logic [31:0] result_o
);
  logic [31:0] numerator_q, denominator_q, quotient_q, remainder_q;
  logic [5:0] count_q;
  logic select_remainder_q, negate_q;
  logic finalize_q;
  logic [32:0] trial, difference;
  logic [31:0] next_quotient, next_remainder, magnitude;
  logic lhs_negative, rhs_negative;

  assign lhs_negative = signed_i && lhs_i[31];
  assign rhs_negative = signed_i && rhs_i[31];
  assign trial = {remainder_q, numerator_q[31]};
  assign difference = trial - {1'b0, denominator_q};
  assign next_remainder = difference[32] ? trial[31:0] : difference[31:0];
  assign next_quotient = {quotient_q[30:0], !difference[32]};
  assign magnitude = select_remainder_q ? next_remainder : next_quotient;
  assign busy_o = count_q != 0 || finalize_q;

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      count_q <= 0;
      done_o <= 0;
      result_o <= 0;
      finalize_q <= 0;
    end else begin
      done_o <= 0;
      if (finalize_q) begin
        // Signed correction is performed after the last restoring step.
        // The unsigned/nonnegative result keeps its original latency.
        result_o <= -(select_remainder_q ? remainder_q : quotient_q);
        finalize_q <= 0;
        done_o <= 1;
      end else if (start_i && !busy_o) begin
        if (rhs_i == 0) begin
          result_o <= remainder_i ? lhs_i : 32'hffff_ffff;
          done_o <= 1;
        end else begin
          numerator_q <= lhs_negative ? -lhs_i : lhs_i;
          denominator_q <= rhs_negative ? -rhs_i : rhs_i;
          quotient_q <= 0;
          remainder_q <= 0;
          select_remainder_q <= remainder_i;
          negate_q <= remainder_i ? lhs_negative : lhs_negative ^ rhs_negative;
          count_q <= 32;
        end
      end else if (busy_o) begin
        numerator_q <= {numerator_q[30:0], 1'b0};
        quotient_q <= next_quotient;
        remainder_q <= next_remainder;
        count_q <= count_q - 1'b1;
        if (count_q == 1) begin
          if (negate_q) begin
            finalize_q <= 1;
          end else begin
            result_o <= magnitude;
            done_o <= 1;
          end
        end
      end
    end
  end
endmodule
