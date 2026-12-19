module asic_debug_remote_tb;
  logic clk = 0, rst_n = 1, tck = 0, tms = 1, tdi = 0, tdo;
  integer character;
  always #5 clk = !clk;

`ifdef ASIC_GATE_SIM
  mcu_asic_top dut (
`else
  mcu_asic_top #(.DEBUG(1)) dut (
`endif
    .clk_i(clk), .rst_ni(rst_n), .external_irq_i(8'b0),
    .jtag_tck_i(tck), .jtag_tms_i(tms), .jtag_tdi_i(tdi), .jtag_tdo_o(tdo), .ndmreset_o(),
    .retire_valid_o(), .trap_valid_o(), .retire_pc_o(), .retire_insn_o(),
    .retire_wdata_o(), .retire_rd_o(), .trap_cause_o()
  );

  initial begin
    #1 rst_n = 0;
    #40 rst_n = 1;
    forever begin
      character = $fgetc(32'h8000_0000);
      if (character < 0 || character == "Q") $finish;
      if (character >= "0" && character <= "7") begin
        tms = character[1];
        tdi = character[0];
        #11 tck = character[2];
        #11;
      end else if (character == "R") begin
        $write("%c", tdo ? "1" : "0");
        $fflush();
      end
    end
  end
endmodule
