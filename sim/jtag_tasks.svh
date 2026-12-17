  task automatic pulse(input bit mode, input bit data, output logic sampled);
    tms = mode;
    tdi = data;
    #17;
    sampled = tdo;
    tck = 1;
    #17;
    tck = 0;
    #1;
  endtask
  task automatic tick(input bit mode);
    logic ignored;
    pulse(mode, 0, ignored);
  endtask
  task automatic select_ir(input logic [4:0] ir);
    logic ignored;
    tick(1); tick(1); tick(0); tick(0);
    for (int i = 0; i < 5; i++) pulse(i == 4, ir[i], ignored);
    tick(1); tick(0);
  endtask
  task automatic scan(input int bits, input logic [40:0] payload, output logic [40:0] result);
    logic sampled;
    tick(1); tick(0); tick(0);
    result = 0;
    for (int i = 0; i < bits; i++) begin
      pulse(i == bits - 1, payload[i], sampled);
      result[i] = sampled;
    end
    tick(1); tick(0);
  endtask
  task automatic dmi(input logic [1:0] op, input logic [6:0] addr,
                     input logic [31:0] data, output logic [31:0] value);
    logic [40:0] result;
    scan(41, {addr, data, op}, result);
    repeat (4) tick(0);
    scan(41, 0, result);
    if (result[1:0] !== 0) $fatal(1, "DMI status %h address %h", result[1:0], addr);
    value = result[33:2];
  endtask
  task automatic wr(input logic [6:0] addr, input logic [31:0] data);
    logic [31:0] ignored;
    dmi(2, addr, data, ignored);
  endtask
  task automatic rd(input logic [6:0] addr, output logic [31:0] value);
    dmi(1, addr, 0, value);
  endtask
