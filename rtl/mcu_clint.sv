module mcu_clint #(
  parameter integer TICK_CYCLES = 1,
  localparam integer COUNTER_WIDTH = TICK_CYCLES <= 1 ? 1 : $clog2(TICK_CYCLES)
) (
  input  logic clk_i, rst_ni,
  input  logic access_i, write_i,
  input  logic [15:0] offset_i,
  input  logic [31:0] wdata_i,
  output logic [31:0] rdata_o,
  output logic fault_o,
  output logic msip_o, mtip_o
);
  logic [COUNTER_WIDTH-1:0] divider_q;
  logic [63:0] mtime_q, mtimecmp_q, next_time;
  logic tick;

  initial begin
    if (TICK_CYCLES < 1) $fatal(1, "TICK_CYCLES must be positive");
  end

  assign tick = divider_q == COUNTER_WIDTH'(TICK_CYCLES - 1);
  assign mtip_o = mtime_q >= mtimecmp_q;
  always_comb begin
    fault_o = 0;
    case (offset_i)
      16'h0000: rdata_o = {31'b0, msip_o};
      16'h4000: rdata_o = mtimecmp_q[31:0];
      16'h4004: rdata_o = mtimecmp_q[63:32];
      16'hbff8: rdata_o = mtime_q[31:0];
      16'hbffc: rdata_o = mtime_q[63:32];
      default: begin
        fault_o = 1;
        rdata_o = 0;
      end
    endcase

    // An MMIO write to mtime takes precedence over this cycle's tick.
    next_time = mtime_q + 64'(tick);
    if (access_i && write_i) begin
      case (offset_i)
        16'hbff8: next_time = {mtime_q[63:32], wdata_i};
        16'hbffc: next_time = {wdata_i, mtime_q[31:0]};
        default: ;
      endcase
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      divider_q <= 0;
      mtime_q <= 0;
      mtimecmp_q <= '1;
      msip_o <= 0;
    end else begin
      divider_q <= tick ? '0 : divider_q + 1'b1;
      mtime_q <= next_time;
      if (access_i && write_i) begin
        case (offset_i)
          16'h0000: msip_o <= wdata_i[0];
          16'h4000: mtimecmp_q[31:0] <= wdata_i;
          16'h4004: mtimecmp_q[63:32] <= wdata_i;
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
    if (past_valid && rst_ni && $past(rst_ni)) begin
      if ($past(access_i && write_i && offset_i == 16'h0000)) assert (msip_o == $past(wdata_i[0]));
      else assert (msip_o == $past(msip_o));

      if ($past(access_i && write_i && offset_i == 16'h4000))
        assert (mtimecmp_q[31:0] == $past(wdata_i));
      else assert (mtimecmp_q[31:0] == $past(mtimecmp_q[31:0]));

      if ($past(access_i && write_i && offset_i == 16'h4004))
        assert (mtimecmp_q[63:32] == $past(wdata_i));
      else assert (mtimecmp_q[63:32] == $past(mtimecmp_q[63:32]));

      if (!$past(access_i && write_i && (offset_i == 16'hbff8 || offset_i == 16'hbffc)))
        assert (mtime_q == $past(mtime_q) + 64'($past(tick)));
      assert (mtip_o == (mtime_q >= mtimecmp_q));
    end
  end
`endif
endmodule
