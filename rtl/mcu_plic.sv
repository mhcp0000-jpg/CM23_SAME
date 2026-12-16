module mcu_plic #(
  parameter integer SOURCES = 8,
  localparam integer SOURCE_BITS = $clog2(SOURCES + 1)
) (
  input  logic clk_i, rst_ni,
  input  logic access_i, write_i,
  input  logic [21:0] offset_i,
  input  logic [31:0] wdata_i,
  input  logic [SOURCES:1] source_i,
  output logic [31:0] rdata_o,
  output logic fault_o,
  output logic meip_o
);
  logic [SOURCES:1] pending_q, service_q, enable_q;
  logic [2:0] priority_q [1:SOURCES];
  logic [2:0] threshold_q, best_priority;
  logic [SOURCE_BITS-1:0] winner, priority_index;
  logic priority_register, claim, complete;
  localparam logic [21:0] CLAIM_OFFSET = 22'h200004;

  initial begin
    if (SOURCES < 1 || SOURCES > 31) $fatal(1, "PLIC supports 1 to 31 sources");
  end

  always_comb begin
    winner = 0;
    best_priority = 0;
    for (integer source = 1; source <= SOURCES; source++) begin
      if (enable_q[source] && pending_q[source] && priority_q[source] > best_priority) begin
        winner = SOURCE_BITS'(source);
        best_priority = priority_q[source];
      end
    end
  end
  assign meip_o = best_priority > threshold_q;
  assign priority_register = offset_i >= 4 && offset_i <= 22'(4 * SOURCES) && offset_i[1:0] == 0;
  assign priority_index = offset_i[2 +: SOURCE_BITS];
  assign claim = access_i && !write_i && offset_i == CLAIM_OFFSET;
  assign complete = access_i && write_i && offset_i == CLAIM_OFFSET;

  always_comb begin
    fault_o = 0;
    rdata_o = 0;
    if (priority_register) rdata_o[2:0] = priority_q[priority_index];
    else begin
      case (offset_i)
        22'h000000: ;
        22'h001000: rdata_o[SOURCES:1] = pending_q;
        22'h002000: rdata_o[SOURCES:1] = enable_q;
        22'h200000: rdata_o[2:0] = threshold_q;
        CLAIM_OFFSET: rdata_o[SOURCE_BITS-1:0] = winner;
        default: fault_o = 1;
      endcase
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      pending_q <= 0;
      service_q <= 0;
      enable_q <= 0;
      threshold_q <= 0;
      for (integer source = 1; source <= SOURCES; source++) priority_q[source] <= 0;
    end else begin
      for (integer source = 1; source <= SOURCES; source++) begin
        if (source_i[source] && !service_q[source]) pending_q[source] <= 1;
        if (claim && winner == SOURCE_BITS'(source)) begin
          pending_q[source] <= 0;
          service_q[source] <= 1;
        end
        if (complete && wdata_i == 32'(source) && enable_q[source])
          service_q[source] <= 0;
      end
      if (access_i && write_i) begin
        if (priority_register) priority_q[priority_index] <= wdata_i[2:0];
        case (offset_i)
          22'h002000: enable_q <= wdata_i[SOURCES:1];
          22'h200000: threshold_q <= wdata_i[2:0];
          default: ;
        endcase
      end
    end
  end

`ifdef FORMAL
  logic past_valid = 0;
  always @(posedge clk_i) begin
    past_valid <= 1;
    if (!past_valid) assume (!rst_ni);
    if (past_valid && rst_ni) begin
      assert ((pending_q & service_q) == 0);
      assert (!meip_o || winner != 0);
      assert (winner == 0 || (pending_q[winner] && enable_q[winner]));
    end
  end
  for (genvar source = 1; source <= SOURCES; source++) begin : g_claim_properties
    always @(posedge clk_i) begin
      if (past_valid && rst_ni && $past(rst_ni)) begin
        if ($past(claim && winner == SOURCE_BITS'(source)))
          assert (!pending_q[source] && service_q[source]);
        if ($past(pending_q[source] && !(claim && winner == SOURCE_BITS'(source))))
          assert (pending_q[source]);
        if ($past(service_q[source] && !(complete && wdata_i == 32'(source) && enable_q[source])))
          assert (service_q[source]);
        if (pending_q[source] && enable_q[source]) begin
          assert (best_priority >= priority_q[source]);
          if (priority_q[source] != 0 && best_priority == priority_q[source])
            assert (winner <= SOURCE_BITS'(source));
        end
      end
    end
  end
`endif
endmodule
