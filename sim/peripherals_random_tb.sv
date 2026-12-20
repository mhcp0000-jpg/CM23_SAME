module peripherals_random_tb #(
  parameter integer CYCLES = 100000,
  parameter integer TICKS = 1,
  parameter logic [31:0] SEED = 32'h7f65_4321
);
  logic clk = 0, rst_n = 0;
  always #5 clk = !clk;
  logic paccess, pwrite, pfault, meip;
  logic [21:0] poffset;
  logic [31:0] pwdata, prdata;
  logic [8:1] sources;
  logic caccess, cwrite, cfault, msip, mtip;
  logic [15:0] coffset;
  logic [31:0] cwdata, crdata;
  mcu_plic #(.SOURCES(8)) plic (
    .clk_i(clk), .rst_ni(rst_n), .access_i(paccess), .write_i(pwrite), .offset_i(poffset),
    .wdata_i(pwdata), .source_i(sources), .rdata_o(prdata), .fault_o(pfault), .meip_o(meip));
  mcu_clint #(.TICK_CYCLES(TICKS)) clint (
    .clk_i(clk), .rst_ni(rst_n), .access_i(caccess), .write_i(cwrite), .offset_i(coffset),
    .wdata_i(cwdata), .rdata_o(crdata), .fault_o(cfault), .msip_o(msip), .mtip_o(mtip));

  logic [8:1] pending, service, enables;
  integer priorities[1:8], threshold, timer_divider;
  logic [63:0] timer_value, compare_value;
  logic software_interrupt;
  logic [31:0] state = SEED;
  integer claims[1:8], completions[1:8];
  integer ties = 0, resets = 0, p_faults = 0, c_faults = 0, rollovers = 0;
  integer irq_cycles = 0, timer_irq_cycles = 0;

  function automatic logic [31:0] rng(input logic [31:0] s);
    logic [31:0] x;
    x = s ^ (s << 13); x ^= x >> 17; return x ^ (x << 5);
  endfunction

  task automatic reset_model;
    pending = 0; service = 0; enables = 0; threshold = 0;
    for (int id = 1; id <= 8; id++) priorities[id] = 0;
    timer_value = 0; compare_value = '1; timer_divider = 0; software_interrupt = 0;
  endtask

  task automatic check_and_update;
    integer winner, best, tied;
    logic [31:0] pexpected, cexpected;
    logic expected_pfault, expected_cfault;
    logic [8:1] next_pending, next_service;
    logic [63:0] next_time;
    winner = 0; best = 0; tied = 0;
    // Scan in reverse numerical order and replace ties, independently
    // implementing the lowest-ID rule instead of the RTL forward scan.
    for (int id = 8; id >= 1; id--) begin
      if (pending[id] && enables[id] && priorities[id] > 0 && priorities[id] >= best) begin
        tied = priorities[id] == best ? tied + 1 : 1;
        best = priorities[id]; winner = id;
      end
    end
    if (tied > 1) ties++;
    pexpected = 0; expected_pfault = 0;
    if (poffset >= 4 && poffset <= 32 && poffset % 4 == 0)
      pexpected = 32'(priorities[poffset/4]);
    else case (poffset)
      22'h0: pexpected = 0;
      22'h1000: pexpected[8:1] = pending;
      22'h2000: pexpected[8:1] = enables;
      22'h200000: pexpected = 32'(threshold);
      22'h200004: pexpected = 32'(winner);
      default: expected_pfault = 1;
    endcase
    cexpected = 0; expected_cfault = 0;
    case (coffset)
      16'h0: cexpected[0] = software_interrupt;
      16'h4000: cexpected = compare_value[31:0];
      16'h4004: cexpected = compare_value[63:32];
      16'hbff8: cexpected = timer_value[31:0];
      16'hbffc: cexpected = timer_value[63:32];
      default: expected_cfault = 1;
    endcase
    if (prdata !== pexpected || pfault !== expected_pfault || meip !== (best > threshold))
      $fatal(1, "PLIC offset=%h actual=%h expected=%h irq=%b winner=%0d", poffset, prdata, pexpected, meip, winner);
    if (crdata !== cexpected || cfault !== expected_cfault || msip !== software_interrupt ||
        mtip !== (timer_value >= compare_value))
      $fatal(1, "CLINT offset=%h actual=%h expected=%h time=%h compare=%h", coffset, crdata, cexpected, timer_value, compare_value);
    if (pfault) p_faults++;
    if (cfault) c_faults++;
    if (meip) irq_cycles++;
    if (mtip) timer_irq_cycles++;

    next_pending = pending | (sources & ~service);
    next_service = service;
    if (paccess && !pwrite && poffset == 22'h200004 && winner != 0) begin
      next_pending[winner] = 0; next_service[winner] = 1; claims[winner]++;
    end
    if (paccess && pwrite && poffset == 22'h200004 && pwdata >= 1 && pwdata <= 8 && enables[pwdata]) begin
      if (service[pwdata]) completions[pwdata]++;
      next_service[pwdata] = 0;
    end
    pending = next_pending; service = next_service;
    if (paccess && pwrite) begin
      if (poffset >= 4 && poffset <= 32 && poffset % 4 == 0) priorities[poffset/4] = int'(pwdata[2:0]);
      else if (poffset == 22'h2000) enables = pwdata[8:1];
      else if (poffset == 22'h200000) threshold = int'(pwdata[2:0]);
    end
    next_time = timer_value;
    if (timer_divider == TICKS-1) begin
      next_time = timer_value + 1;
      timer_divider = 0;
    end else timer_divider++;
    if (caccess && cwrite) case (coffset)
      16'h0: software_interrupt = cwdata[0];
      16'h4000: compare_value[31:0] = cwdata;
      16'h4004: compare_value[63:32] = cwdata;
      16'hbff8: next_time = {timer_value[63:32], cwdata};
      16'hbffc: next_time = {cwdata, timer_value[31:0]};
      default: ;
    endcase
    if (timer_value[31:0] == 32'hffffffff && next_time[31:0] == 0) rollovers++;
    timer_value = next_time;
  endtask

  initial begin
    paccess = 0; pwrite = 0; poffset = 0; pwdata = 0; sources = 0;
    caccess = 0; cwrite = 0; coffset = 0; cwdata = 0;
    for (int id = 1; id <= 8; id++) begin claims[id] = 0; completions[id] = 0; end
    reset_model();
    repeat (3) @(negedge clk);
    for (int i = 0; i < CYCLES; i++) begin
      rst_n = (i % 4096) != 0;
      state = rng(state);
      paccess = state[7:5] != 0; pwrite = state[8];
      sources = state[23:16] & state[31:24];
      case (state[3:0])
        0,1,2,3,4,5,6,7: poffset = 22'(4*(int'(state[2:0])+1));
        8: poffset = 22'h1000;
        9: poffset = 22'h2000;
        10: poffset = 22'h200000;
        11,12,13: poffset = 22'h200004;
        14: poffset = 0;
        default: poffset = 22'h4000;
      endcase
      pwdata = rng(state);
      if (poffset == 22'h200004 && state[9]) pwdata = {28'b0, state[13:10]};
      state = rng(state);
      caccess = state[7:5] != 0; cwrite = state[8];
      case (state[2:0])
        0: coffset = 16'h0;
        1: coffset = 16'h4000;
        2: coffset = 16'h4004;
        3,4: coffset = 16'hbff8;
        5: coffset = 16'hbffc;
        default: coffset = 16'h1234;
      endcase
      cwdata = state[10:9] == 0 ? '1 : (state[10:9] == 1 ? 0 : rng(state));
      #1;
      if (rst_n) check_and_update();
      else begin resets++; reset_model(); end
      @(negedge clk);
    end
    for (int id = 1; id <= 8; id++) begin
      if (claims[id] < 10 || completions[id] < 10)
        $fatal(1, "Insufficient PLIC source %0d claims=%0d completions=%0d", id, claims[id], completions[id]);
      $display("PLIC_SOURCE %0d claims=%0d completions=%0d", id, claims[id], completions[id]);
    end
    if (ties == 0 || p_faults == 0 || c_faults == 0 || rollovers == 0 || irq_cycles == 0 || timer_irq_cycles == 0)
      $fatal(1, "Missing peripheral boundary events");
    $display("PASS peripherals random cycles=%0d timer_div=%0d ties=%0d resets=%0d PLIC_faults=%0d CLINT_faults=%0d rollovers=%0d PLIC_irq=%0d timer_irq=%0d",
             CYCLES, TICKS, ties, resets, p_faults, c_faults, rollovers, irq_cycles, timer_irq_cycles);
    $finish;
  end
endmodule
