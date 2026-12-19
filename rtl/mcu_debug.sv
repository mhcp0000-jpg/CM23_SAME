module mcu_debug #(
  parameter logic [31:0] RAM_BASE = 32'h8000_0000,
  parameter logic [31:0] RAM_BYTES = 32'h0004_0000
) (
  input logic clk_i, rst_ni,
  input logic dmi_valid_i,
  input logic [6:0] dmi_addr_i,
  input logic [1:0] dmi_op_i,
  input logic [31:0] dmi_wdata_i,
  output logic [31:0] dmi_rdata_o,
  output logic halt_o, resume_o, reg_write_o, ndmreset_o,
  output logic [15:0] reg_o,
  output logic [31:0] reg_wdata_o,
  input logic halted_i,
  input logic [31:0] reg_rdata_i,
  output logic bus_valid_o, bus_write_o,
  output logic [31:0] bus_addr_o, bus_wdata_o,
  output logic [1:0] bus_size_o,
  output logic [3:0] bus_strb_o,
  input logic bus_ready_i, bus_fault_i,
  input logic [31:0] bus_rdata_i,
  input logic retire_i, trap_i,
  input logic [31:0] pc_i, insn_i, cause_i
);
  logic active_q, halt_q, resumeack_q, havereset_q, ndmreset_q;
  logic control_write, resume_request, hart_halted, hart_running;
  logic [31:0] data_q;
  logic [2:0] cmderr_q, sberror_q;
  logic write_dmi, read_dmi, command, valid_reg, valid_command;
  logic sb_busy_q, sb_write_q, sb_read_addr_q, sb_read_data_q, sb_increment_q;
  logic sb_busy_error_q, sb_trigger, sb_store;
  logic [2:0] sb_size_q;
  logic [31:0] sb_addr_q, sb_wdata_q, sb_data_q, sb_request_addr;
  logic [63:0] trace [0:31];
  logic [5:0] trace_count_q;
  logic [4:0] trace_next_q, trace_index_q;
  logic trace_enable_q;
  logic [63:0] trace_read;

  assign write_dmi = dmi_valid_i && dmi_op_i == 2;
  assign read_dmi = dmi_valid_i && dmi_op_i == 1;
  assign control_write = write_dmi && dmi_addr_i == 7'h10;
  assign ndmreset_o = active_q && ndmreset_q;
  assign halt_o = active_q && halt_q;
  assign hart_halted = !ndmreset_o && halted_i;
  assign hart_running = !ndmreset_o && !halted_i;
  assign resume_request = control_write && active_q && dmi_wdata_i[0] &&
                          dmi_wdata_i[30] && !dmi_wdata_i[31];
  assign resume_o = resume_request && hart_halted && !dmi_wdata_i[1] && !sb_busy_q;
  assign command = write_dmi && dmi_addr_i == 7'h17 && active_q && cmderr_q == 0;
  assign reg_o = dmi_wdata_i[15:0];
  assign valid_reg = reg_o == 16'h07b0 || reg_o == 16'h07b1 ||
                     reg_o == 16'h0300 || reg_o == 16'h0301 ||
                     reg_o == 16'h0304 || reg_o == 16'h0305 ||
                     reg_o == 16'h0306 || reg_o == 16'h0310 || reg_o == 16'h0320 ||
                     (reg_o >= 16'h0340 && reg_o <= 16'h0344) ||
                     (reg_o >= 16'h03a0 && reg_o <= 16'h03a3) ||
                     (reg_o >= 16'h03b0 && reg_o <= 16'h03bf) ||
                     reg_o == 16'h0b00 || reg_o == 16'h0b02 ||
                     reg_o == 16'h0b80 || reg_o == 16'h0b82 ||
                     reg_o == 16'h07a0 || reg_o == 16'h07a1 || reg_o == 16'h07a2 ||
                     (!dmi_wdata_i[16] && (reg_o == 16'h07a4 ||
                       (reg_o >= 16'h0f11 && reg_o <= 16'h0f15))) ||
                     (reg_o >= 16'h1000 && reg_o < 16'h1020);
  assign valid_command = dmi_wdata_i[31:23] == 0 && dmi_wdata_i[19:18] == 0 &&
                         (!dmi_wdata_i[17] || dmi_wdata_i[22:20] == 2);
  assign reg_write_o = command && hart_halted && valid_command && valid_reg &&
                       dmi_wdata_i[17:16] == 2'b11;
  assign reg_wdata_o = data_q;

  assign sb_store = write_dmi && dmi_addr_i == 7'h3c;
  assign sb_trigger = sb_store || (write_dmi && dmi_addr_i == 7'h39 && sb_read_addr_q) ||
                      (read_dmi && dmi_addr_i == 7'h3c && sb_read_data_q);
  assign sb_request_addr = write_dmi && dmi_addr_i == 7'h39 ? dmi_wdata_i : sb_addr_q;
  assign bus_valid_o = sb_busy_q;
  assign bus_write_o = sb_write_q;
  assign bus_addr_o = sb_addr_q;
  assign bus_wdata_o = sb_wdata_q << {sb_addr_q[1:0], 3'b0};
  assign bus_size_o = sb_size_q[1:0];
  assign bus_strb_o = !sb_write_q ? 4'b0 :
                      (sb_size_q == 0 ? 4'b0001 : sb_size_q == 1 ? 4'b0011 : 4'b1111) << sb_addr_q[1:0];
  assign trace_read = {1'b0, trace_index_q} < trace_count_q ? trace[trace_index_q] : 64'b0;

  always_comb begin
    dmi_rdata_o = 0;
    case (dmi_addr_i)
      7'h10: dmi_rdata_o[1:0] = {ndmreset_o, active_q};
      7'h11: begin
        dmi_rdata_o[3:0] = 2;
        dmi_rdata_o[7] = 1;
        dmi_rdata_o[9:8] = {2{hart_halted}};
        dmi_rdata_o[11:10] = {2{hart_running}};
        dmi_rdata_o[13:12] = {2{ndmreset_o}};
        dmi_rdata_o[17:16] = {2{resumeack_q}};
        dmi_rdata_o[19:18] = {2{havereset_q}};
      end
      default: if (active_q) begin
        case (dmi_addr_i)
          7'h04: dmi_rdata_o = data_q;
          7'h16: dmi_rdata_o = {21'b0, cmderr_q, 4'b0, 4'd1};
          7'h38: dmi_rdata_o = {3'd1, 6'b0, sb_busy_error_q, sb_busy_q, sb_read_addr_q,
                             sb_size_q, sb_increment_q, sb_read_data_q, sberror_q,
                             7'd32, 5'b00111};
          7'h39: dmi_rdata_o = sb_addr_q;
          7'h3c: dmi_rdata_o = sb_data_q;
          7'h70: dmi_rdata_o = {15'b0, trace_count_q, trace_next_q, 5'b0, trace_enable_q};
          7'h71: dmi_rdata_o[4:0] = trace_index_q;
          7'h72: dmi_rdata_o = trace_read[63:32];
          7'h73: dmi_rdata_o = trace_read[31:0];
          default: ;
        endcase
      end
    endcase
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      trace_next_q <= 0;
      trace_count_q <= 0;
      trace_index_q <= 0;
      trace_enable_q <= 0;
    end else if (active_q && write_dmi && dmi_addr_i == 7'h70 && dmi_wdata_i[1]) begin
      trace_next_q <= 0;
      trace_count_q <= 0;
      trace_enable_q <= dmi_wdata_i[0];
    end else begin
      if (active_q && write_dmi && dmi_addr_i == 7'h70)
        trace_enable_q <= dmi_wdata_i[0];
      if (active_q && write_dmi && dmi_addr_i == 7'h71)
        trace_index_q <= dmi_wdata_i[4:0];
      if (trace_enable_q && (retire_i || trap_i)) begin
        trace[trace_next_q] <= {pc_i[31:1], trap_i, trap_i ? cause_i : insn_i};
        trace_next_q <= trace_next_q + 1'b1;
        if (trace_count_q != 32) trace_count_q <= trace_count_q + 1'b1;
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) active_q <= 0;
    else if (control_write && !sb_busy_q) active_q <= dmi_wdata_i[0];
    if (!rst_ni) havereset_q <= 1;
    else if (ndmreset_o) havereset_q <= 1;
    else if (control_write && active_q && dmi_wdata_i[0] && dmi_wdata_i[28])
      havereset_q <= 0;
    if (!rst_ni || !active_q) begin
      halt_q <= 0;
      ndmreset_q <= 0;
      resumeack_q <= 0;
      data_q <= 0;
      cmderr_q <= 0;
      sb_addr_q <= 0;
      sb_wdata_q <= 0;
      sb_data_q <= 0;
      sb_busy_q <= 0;
      sb_write_q <= 0;
      sb_read_addr_q <= 0;
      sb_read_data_q <= 0;
      sb_increment_q <= 0;
      sb_busy_error_q <= 0;
      sb_size_q <= 2;
      sberror_q <= 0;
    end else begin
      if (control_write) begin
        halt_q <= dmi_wdata_i[31] && dmi_wdata_i[0];
        ndmreset_q <= dmi_wdata_i[1] && dmi_wdata_i[0];
      end
      if (resume_request || ndmreset_o) resumeack_q <= resume_o;
      if (write_dmi && dmi_addr_i == 7'h04) data_q <= dmi_wdata_i;
      if (write_dmi && dmi_addr_i == 7'h16) cmderr_q <= cmderr_q & ~dmi_wdata_i[10:8];
      if (command) begin
        if (!valid_command) cmderr_q <= 2;
        else if (!hart_halted) cmderr_q <= 4;
        else if (dmi_wdata_i[17] && !valid_reg) cmderr_q <= 3;
        else if (dmi_wdata_i[17:16] == 2'b10) data_q <= reg_rdata_i;
      end
      if (bus_valid_o && bus_ready_i) begin
        sb_busy_q <= 0;
        if (bus_fault_i) sberror_q <= 2;
        else begin
          if (!sb_write_q) begin
            case (sb_size_q)
              0: sb_data_q <= (bus_rdata_i >> {sb_addr_q[1:0], 3'b0}) & 32'hff;
              1: sb_data_q <= (bus_rdata_i >> {sb_addr_q[1:0], 3'b0}) & 32'hffff;
              default: sb_data_q <= bus_rdata_i;
            endcase
          end
          if (sb_increment_q) sb_addr_q <= sb_addr_q + (32'd1 << sb_size_q);
        end
      end
      if (sb_busy_q) begin
        if ((write_dmi && (dmi_addr_i == 7'h38 || dmi_addr_i == 7'h39)) ||
            ((write_dmi || read_dmi) && dmi_addr_i == 7'h3c)) sb_busy_error_q <= 1;
      end else begin
        if (write_dmi && dmi_addr_i == 7'h38) begin
          sb_read_addr_q <= dmi_wdata_i[20];
          sb_size_q <= dmi_wdata_i[19:17];
          sb_increment_q <= dmi_wdata_i[16];
          sb_read_data_q <= dmi_wdata_i[15];
          sberror_q <= sberror_q & ~dmi_wdata_i[14:12];
          if (dmi_wdata_i[22]) sb_busy_error_q <= 0;
        end
        if (write_dmi && dmi_addr_i == 7'h39) sb_addr_q <= dmi_wdata_i;
        if (sb_trigger && !sb_busy_error_q && sberror_q == 0) begin
          if (sb_size_q > 2) sberror_q <= 4;
          else if ((sb_request_addr & ((32'd1 << sb_size_q) - 1)) != 0) sberror_q <= 3;
          else if (!hart_halted || sb_request_addr < RAM_BASE || RAM_BYTES < (32'd1 << sb_size_q) ||
                   sb_request_addr - RAM_BASE > RAM_BYTES - (32'd1 << sb_size_q)) sberror_q <= 2;
          else begin
            sb_busy_q <= 1;
            sb_write_q <= sb_store;
            sb_wdata_q <= dmi_wdata_i;
          end
        end
      end
      if (ndmreset_o || (control_write && dmi_wdata_i[0] && dmi_wdata_i[1]))
        sb_busy_q <= 0;
    end
  end
endmodule
