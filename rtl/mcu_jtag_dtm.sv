module mcu_jtag_dtm #(
  parameter logic [31:0] IDCODE = 32'h0000_0001
) (
  input logic clk_i, rst_ni, tck_i, tms_i, tdi_i,
  output logic tdo_o,
  output logic dmi_valid_o,
  output logic [6:0] dmi_addr_o,
  output logic [1:0] dmi_op_o,
  output logic [31:0] dmi_wdata_o,
  input logic [31:0] dmi_rdata_i
);
  typedef enum logic [3:0] {
    RESET, IDLE, SEL_DR, CAP_DR, SHIFT_DR, EXIT_DR, PAUSE_DR, EXIT2_DR, UPD_DR,
    SEL_IR, CAP_IR, SHIFT_IR, EXIT_IR, PAUSE_IR, EXIT2_IR, UPD_IR
  } tap_state;
  localparam logic [4:0] IR_IDCODE = 1, IR_DTMCS = 16, IR_DMI = 17;
  logic [3:0] state_q, next_state;
  logic [4:0] ir_q, ir_shift_q;
  logic [40:0] dr_shift_q, request_q;
  logic request_toggle_q, response_toggle_q, sticky_busy_q, discard_response_q;
  (* async_reg = "true" *) logic [1:0] req_sync_q, rsp_sync_q;
  logic [31:0] response_q;
  logic busy;

  assign busy = request_toggle_q != rsp_sync_q[1];
  assign dmi_valid_o = req_sync_q[1] != response_toggle_q;
  assign {dmi_addr_o, dmi_wdata_o, dmi_op_o} = request_q;

  always_comb begin
    case (state_q)
      RESET:    next_state = tms_i ? RESET : IDLE;
      IDLE:     next_state = tms_i ? SEL_DR : IDLE;
      SEL_DR:   next_state = tms_i ? SEL_IR : CAP_DR;
      CAP_DR:   next_state = tms_i ? EXIT_DR : SHIFT_DR;
      SHIFT_DR: next_state = tms_i ? EXIT_DR : SHIFT_DR;
      EXIT_DR:  next_state = tms_i ? UPD_DR : PAUSE_DR;
      PAUSE_DR: next_state = tms_i ? EXIT2_DR : PAUSE_DR;
      EXIT2_DR: next_state = tms_i ? UPD_DR : SHIFT_DR;
      UPD_DR:   next_state = tms_i ? SEL_DR : IDLE;
      SEL_IR:   next_state = tms_i ? RESET : CAP_IR;
      CAP_IR:   next_state = tms_i ? EXIT_IR : SHIFT_IR;
      SHIFT_IR: next_state = tms_i ? EXIT_IR : SHIFT_IR;
      EXIT_IR:  next_state = tms_i ? UPD_IR : PAUSE_IR;
      PAUSE_IR: next_state = tms_i ? EXIT2_IR : PAUSE_IR;
      EXIT2_IR: next_state = tms_i ? UPD_IR : SHIFT_IR;
      default:  next_state = tms_i ? SEL_DR : IDLE;
    endcase
  end

  always_ff @(negedge tck_i or negedge rst_ni) begin
    if (!rst_ni) tdo_o <= 0;
    else tdo_o <= state_q == SHIFT_IR ? ir_shift_q[0] :
                  state_q == SHIFT_DR && dr_shift_q[0];
  end

  always_ff @(posedge tck_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= RESET;
      ir_q <= IR_IDCODE;
      ir_shift_q <= 0;
      dr_shift_q <= 0;
      request_q <= 0;
      request_toggle_q <= 0;
      rsp_sync_q <= 0;
      sticky_busy_q <= 0;
      discard_response_q <= 0;
    end else begin
      rsp_sync_q <= {rsp_sync_q[0], response_toggle_q};
      state_q <= next_state;
      case (state_q)
        RESET: begin
          ir_q <= IR_IDCODE;
          sticky_busy_q <= 0;
        end
        CAP_IR: ir_shift_q <= 5'b00001;
        SHIFT_IR: ir_shift_q <= {tdi_i, ir_shift_q[4:1]};
        UPD_IR: ir_q <= ir_shift_q;
        CAP_DR: case (ir_q)
          IR_IDCODE: dr_shift_q <= {9'b0, IDCODE};
          IR_DTMCS: dr_shift_q <= {26'b0, 3'd2, (sticky_busy_q ? 2'b11 : 2'b00), 6'd7, 4'd1};
          IR_DMI: begin
            dr_shift_q <= {discard_response_q ? 7'b0 : request_q[40:34],
                           discard_response_q ? 32'b0 : response_q,
                           (busy || sticky_busy_q) ? 2'b11 : 2'b00};
            if (busy) sticky_busy_q <= 1;
          end
          default: dr_shift_q <= 0;
        endcase
        SHIFT_DR: case (ir_q)
          IR_IDCODE, IR_DTMCS: dr_shift_q[31:0] <= {tdi_i, dr_shift_q[31:1]};
          IR_DMI: dr_shift_q <= {tdi_i, dr_shift_q[40:1]};
          default: dr_shift_q[0] <= tdi_i;
        endcase
        UPD_DR: begin
          if (ir_q == IR_DTMCS && (dr_shift_q[17] || dr_shift_q[16])) sticky_busy_q <= 0;
          // Discard the old result without allowing a new request to overwrite
          // a CDC mailbox that the system clock has yet to acknowledge.
          if (ir_q == IR_DTMCS && dr_shift_q[17]) discard_response_q <= 1;
          if (ir_q == IR_DMI && (dr_shift_q[1:0] == 1 || dr_shift_q[1:0] == 2)) begin
            if (busy) sticky_busy_q <= 1;
            else if (!sticky_busy_q) begin
              request_q <= dr_shift_q;
              request_toggle_q <= !request_toggle_q;
              discard_response_q <= 0;
            end
          end
        end
        default: ;
      endcase
    end
  end

  // Both mailboxes remain stable until the receiving side acknowledges the toggle.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      req_sync_q <= 0;
      response_toggle_q <= 0;
      response_q <= 0;
    end else begin
      req_sync_q <= {req_sync_q[0], request_toggle_q};
      if (dmi_valid_o) begin
        response_q <= dmi_rdata_i;
        response_toggle_q <= req_sync_q[1];
      end
    end
  end
endmodule
