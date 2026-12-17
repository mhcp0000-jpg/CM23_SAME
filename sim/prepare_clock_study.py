"""Prepare isolated RTL timing-study variants below build/clock-study."""

from pathlib import Path
from shutil import copytree, ignore_patterns
import subprocess

BASELINE = "37412e30e1ae4bdd2fa9a60ec34856df55e5ef22"

if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    for name in ("baseline", "decode", "mmio", "both"):
        target = root / "build/clock-study" / name
        for part in ("rtl", "sim", "sw", "tests", "synth"):
            copytree(root / part, target / part, dirs_exist_ok=True,
                     ignore=ignore_patterns("__pycache__"))
        for name in ("mcu_core.sv", "mcu_soc.sv"):
            old_rtl = subprocess.check_output(["git", "show", f"{BASELINE}:rtl/{name}"], cwd=root)
            (target / "rtl" / name).write_bytes(old_rtl)
        bench = target / "sim/mcu_tb.sv"
        sv = bench.read_text()
        sv = sv.replace(", .PIPELINED(PIPELINE != 0)", "")
        sv = sv.replace("mcu_core #(.PIPELINED(PIPELINE != 0)) dut", "mcu_core dut")
        obsolete_ports = (".sram_accept_i(", ".sram_rsp_fault_i(", ".jtag_tck_i(",
                          ".dbg_halt_i(", ".dbg_reg_i(", ".local_mmio_busy_o(")
        sv = "".join(line for line in sv.splitlines(keepends=True)
                     if not any(port in line for port in obsolete_ports))
        bench.write_text(sv)

    for name in ("decode", "both"):
        p = root / "build/clock-study" / name / "rtl/mcu_core.sv"
        s = p.read_text()
        s = s.replace("  logic sleeping_q, transaction_q;", "  logic sleeping_q, transaction_q;\n  logic [31:0] decoded_q;\n  logic expand_illegal;")
        s = s.replace(".compressed_i(raw_q[15:0]), .instruction_o(expanded), .illegal_o(compressed_illegal)",
                      ".compressed_i(if_data_i[15:0]), .instruction_o(expanded), .illegal_o(expand_illegal)")
        s = s.replace("assign insn = compressed_q ? expanded : raw_q;", "assign insn = decoded_q;")
        s = s.replace("      raw_q <= 0;", "      raw_q <= 0;\n      decoded_q <= 0;\n      compressed_illegal <= 0;")
        s = s.replace("          raw_q <= 32'h0000_0001;", "          raw_q <= 32'h0000_0001;\n          decoded_q <= 32'h0000_0013;\n          compressed_illegal <= 0;")
        s = s.replace("          raw_q <= if_data_i;", """          raw_q <= if_data_i;
              decoded_q <= if_data_i[1:0] != 2'b11 ? expanded : if_data_i;
              compressed_illegal <= expand_illegal;""")
        p.write_text(s)

    for name in ("mmio", "both"):
        p = root / "build/clock-study" / name / "rtl/mcu_soc.sv"
        s = p.read_text()
        s = s.replace("  logic clint_fault, plic_fault, msip, mtip, meip;", """  logic clint_fault, plic_fault, msip, mtip, meip;
      logic mmio_pending_q, mmio_fault_q, mmio_launch;
      logic [31:0] mmio_rdata_q;""")
        a = s.index("  always_comb begin\n    core_ready")
        b = s.index("  mcu_clint", a)
        s = s[:a] + """  assign mmio_launch = core_valid && (clint_selected || plic_selected) && !mmio_pending_q;
      assign core_ready = (clint_selected || plic_selected) ? mmio_pending_q : d_ready_i;
      assign core_fault = (clint_selected || plic_selected) ? mmio_fault_q : d_fault_i;
      assign core_rdata = (clint_selected || plic_selected) ? mmio_rdata_q : d_rdata_i;

      always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
          mmio_pending_q <= 0;
          mmio_fault_q <= 0;
          mmio_rdata_q <= 0;
        end else if (mmio_pending_q) begin
          mmio_pending_q <= 0;
        end else if (mmio_launch) begin
          mmio_pending_q <= 1;
          mmio_fault_q <= !word_access || (clint_selected ? clint_fault : plic_fault);
          mmio_rdata_q <= clint_selected ? clint_rdata : plic_rdata;
        end
      end

    """ + s[b:]
        s = s.replace(".access_i(core_valid && clint_selected && word_access)", ".access_i(mmio_launch && clint_selected && word_access)")
        s = s.replace(".access_i(core_valid && plic_selected && word_access)", ".access_i(mmio_launch && plic_selected && word_access)")
        p.write_text(s)
