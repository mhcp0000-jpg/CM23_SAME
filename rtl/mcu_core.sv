module mcu_core #(
  parameter bit PIPELINED = 1'b0,
  parameter logic [31:0] RESET_PC = 32'h8000_0000,
  parameter bit DEBUG = 1'b0,
  parameter bit REDIRECT_FETCH = 1'b0,
  parameter bit EARLY_DECODE = 1'b0,
  parameter bit ONEHOT_RF = 1'b0,
  parameter bit EARLY_PMP = 1'b0,
  parameter bit EARLY_CONTROL = 1'b0,
  parameter bit LATCH_OPERANDS = 1'b0
) (
  input  logic clk_i, rst_ni,
  output logic if_valid_o,
  output logic [31:0] if_addr_o,
  input  logic if_ready_i,
  // The low halfword starts at if_addr_o. Fault bits follow each halfword.
  input  logic [31:0] if_data_i,
  input  logic [1:0] if_fault_i,
  output logic d_valid_o, d_write_o,
  output logic [31:0] d_addr_o, d_wdata_o,
  output logic [3:0] d_strb_o,
  output logic [1:0] d_size_o,
  input  logic d_ready_i, d_fault_i,
  input  logic [31:0] d_rdata_i,
  // Optional split read port. Only reads can use this completion channel.
  input  logic sram_accept_i, sram_rsp_valid_i, sram_rsp_fault_i,
  input  logic [31:0] sram_rsp_data_i,
  input  logic irq_software_i, irq_timer_i, irq_external_i,
  output logic retire_valid_o, trap_valid_o,
  output logic [31:0] retire_pc_o, retire_insn_o, retire_wdata_o,
  output logic [4:0] retire_rd_o,
  output logic [31:0] trap_cause_o,
  input logic dbg_halt_i, dbg_resume_i, dbg_reg_write_i,
  input logic [15:0] dbg_reg_i,
  input logic [31:0] dbg_wdata_i,
  output logic dbg_halted_o,
  output logic [31:0] dbg_rdata_o
);
`ifdef FORMAL
  logic formal_past_valid = 0;
`endif
  logic [31:0] registers [1:31];
  logic [31:0] pc_q, raw_q, insn, expanded, sequential_pc, next_pc;
  logic valid_q, fetch_fault_q, second_fault_q, compressed_q, compressed_illegal;
  logic sleeping_q, transaction_q;
  logic halted_q, stepping_q, step_issued_q, debug_stop, debug_block, debug_break;
  logic debug_trigger, trigger_hit_q;
  logic [4:0] trigger_enable_q;
  logic [31:0] trigger_addr_q, trigger_control;
  logic dcsr_step_q, dcsr_ebreakm_q, dcsr_ebreaku_q;
  logic [2:0] debug_cause_q;
  logic debug_gpr_write, gpr_write;
  logic [4:0] gpr_write_addr;
  logic [31:0] gpr_write_data;
  logic [31:0] insn_q, wb_pc_q, wb_raw_q, wb_value_q, wb_address_q;
  logic expand_error, expand_error_q, wb_valid_q, wb_load_q, wb_count_q;
  logic [4:0] wb_rd_q, x_rd;
  logic [2:0] wb_funct3_q;
  logic [31:0] x_value, wb_read;
  logic wb_retire, wb_fault, x_ready, split_read, split_issue, irq_boundary;
  logic load_dependency, use_rs1, use_rs2, serial_instruction, deferred_fault_q;
  logic instret_increment;
  logic [31:0] mtvec_q, mscratch_q, mepc_q, mcause_q, mtval_q, mie_q, mip;
  logic mie_enable_q, mpie_q, machine_q, mpp_machine_q, mprv_q;
  logic [63:0] pmpcfg_q;
  logic [239:0] pmpaddr_q;
  logic pmpcfg_select, pmpaddr_select, fetch_probe, pmp_blocked_fetch;
  logic [2:0] pmp_allow;
  logic [1:0] mpp;
  logic data_machine, instruction_pmp_ok;
  logic [32:0] instruction_last_parcel, incoming_second_parcel;
  logic instruction_pmp_q;
  logic [2:0] inhibit_q;
  logic [63:0] cycle_q, instret_q;
  logic [63:0] cycle_next, instret_next;
  logic [6:0] cycle_full_q, instret_full_q;
  logic [31:0] a, b, imm_i, imm_s, imm_b, imm_j, result, address, load_value, trap_value;
  logic [31:0] rf_a, rf_b;
  logic [31:0] rs1_select_q, rs2_select_q;
  logic [31:0] operand_a_q, operand_b_q, incoming_a, incoming_b;
  logic [4:0] incoming_rs1, incoming_rs2;
  localparam int OP_LUI=0, OP_AUIPC=1, OP_JAL=2, OP_JALR=3, OP_BRANCH=4,
                 OP_LOAD=5, OP_STORE=6, OP_IMM=7, OP_REG=8, OP_FENCE=9, OP_SYSTEM=10;
  logic [10:0] operation, operation_q;
  logic [4:0] rs1, rs2, rd;
  logic [2:0] funct3;
  logic [6:0] funct7;
  logic [11:0] csr;
  logic [31:0] csr_old, csr_new, csr_operand;
  logic csr_known, csr_write, csr_do_write;
  logic debug_csr_write, csr_commit;
  logic legal, reg_write, mem, store, divide, return_trap, sleep, fence_i;
  logic exception, interrupt_pending, interrupt_take, finish, take_trap;
  logic redirect_needed;
  logic branch_taken, branch_legal, branch_less, branch_equal, unsigned_less;
  logic jump_direct, jump_indirect, return_pc, sequential_select, branch_select;
  logic debug_pc_write;
  logic wb_rs1_match_q, wb_rs2_match_q;
  logic [31:0] fetched_insn;
  logic [4:0] incoming_wb_rd;
  logic [31:0] instruction_bytes;
  logic [31:0] cause, irq_cause, trap_pc;
  logic [31:0] pending, decode_cause, decode_trap_value;
  logic [3:0] byte_mask;
  logic misaligned;
  logic div_busy, div_done, div_start;
  logic [31:0] div_result;
  logic signed [32:0] mul_a, mul_b;
  logic signed [65:0] product;

  function automatic logic [10:0] decode_opcode(input logic [6:0] opcode);
    logic [10:0] decoded;
    decoded[OP_LUI] = opcode == 7'h37;
    decoded[OP_AUIPC] = opcode == 7'h17;
    decoded[OP_JAL] = opcode == 7'h6f;
    decoded[OP_JALR] = opcode == 7'h67;
    decoded[OP_BRANCH] = opcode == 7'h63;
    decoded[OP_LOAD] = opcode == 7'h03;
    decoded[OP_STORE] = opcode == 7'h23;
    decoded[OP_IMM] = opcode == 7'h13;
    decoded[OP_REG] = opcode == 7'h33;
    decoded[OP_FENCE] = opcode == 7'h0f;
    decoded[OP_SYSTEM] = opcode == 7'h73;
    return decoded;
  endfunction

  // The retire enable arrives late in EX. The lower-byte-full flags are
  // registered alongside their counters, limiting carry propagation to a
  // single byte even when the full 64-bit counter wraps.
  function automatic logic [63:0] advance_counter(input logic [63:0] value,
                                                   input logic [6:0] full,
                                                   input logic enable);
    logic [63:0] next_value;
    logic [7:0] carry;
    carry[0] = enable;
    for (int byte_index = 1; byte_index < 8; byte_index++) begin
      logic lower_full;
      lower_full = 1;
      for (int lower = 0; lower < byte_index; lower++)
        lower_full &= full[lower];
      carry[byte_index] = enable && lower_full;
    end
    for (int byte_index = 0; byte_index < 8; byte_index++)
      next_value[byte_index*8 +: 8] = value[byte_index*8 +: 8] + 8'(carry[byte_index]);
    return next_value;
  endfunction

  always_comb begin
    cycle_next = advance_counter(cycle_q, cycle_full_q, !inhibit_q[0]);
    instret_next = advance_counter(instret_q, instret_full_q, instret_increment);
    if (!take_trap && csr_commit) begin
      case (csr)
        12'hb00: cycle_next = {cycle_q[63:32], csr_new};
        12'hb80: cycle_next = {csr_new, cycle_q[31:0]};
        12'hb02: instret_next = {instret_q[63:32], csr_new};
        12'hb82: instret_next = {csr_new, instret_q[31:0]};
        default: ;
      endcase
    end
  end

  rv_c_expander #(.XLEN(32)) u_compressed (
    .compressed_i((PIPELINED || EARLY_DECODE) ? if_data_i[15:0] : raw_q[15:0]),
    .instruction_o(expanded), .illegal_o(expand_error)
  );
  mcu_divider u_divider (
    .clk_i, .rst_ni, .start_i(div_start), .signed_i(!funct3[0]),
    .remainder_i(funct3[1]), .lhs_i(a), .rhs_i(b),
    .busy_o(div_busy), .done_o(div_done), .result_o(div_result)
  );

  assign mpp = mpp_machine_q ? 2'b11 : 2'b00;
  assign pmpcfg_select = csr == 12'h3a0 || csr == 12'h3a1;
  assign pmpaddr_select = csr[11:3] == 9'h076;
  assign data_machine = machine_q && (!mprv_q || mpp_machine_q);
  assign d_size_o = funct3[1:0];
  assign pmp_blocked_fetch = fetch_probe && !pmp_allow[2];
  // The first parcel was authorized when the fetch request was accepted.
  // Validate the second halfword of a 32-bit instruction independently.
  assign instruction_last_parcel = {1'b0, pc_q} + (compressed_q ? 33'd0 : 33'd2);
  assign incoming_second_parcel = {1'b0, if_addr_o} + 33'd2;
  assign instruction_pmp_ok = EARLY_PMP ? instruction_pmp_q :
                              (pmp_allow[1] && !instruction_last_parcel[32]);

  mcu_pmp #(.NATURAL_WORD_ACCESS(1'b1)) u_pmp (
    .pmpcfg_i(pmpcfg_q), .pmpaddr_i(pmpaddr_q), .check_valid_i(3'b111),
    .check_address_i({if_addr_o,
                      EARLY_PMP ? incoming_second_parcel[31:0] : instruction_last_parcel[31:0], address}),
    .check_size_i({3'd1, 3'd1, 1'b0, d_size_o}),
    .check_access_i({3'b100, 3'b100, store ? 3'b010 : 3'b001}),
    .check_machine_i({machine_q, machine_q, data_machine}),
    .allow_o(pmp_allow), .matched_o(), .fault_address_o()
  );

  for (genvar entry = 0; entry < 8; entry++) begin : g_pmp_csr
    wire [7:0] cfg = pmpcfg_q[entry*8 +: 8];
    wire [7:0] cfg_write = csr_new[(entry % 4)*8 +: 8];
    wire [2:0] permissions = cfg_write[1:0] == 2'b10 ? 3'b000 : cfg_write[2:0];
    wire bound_locked;
    if (entry < 7)
      assign bound_locked = pmpcfg_q[(entry+1)*8+7] &&
                            pmpcfg_q[(entry+1)*8+3 +: 2] == 2'b01;
    else
      assign bound_locked = 1'b0;

`ifdef FORMAL
    always @(posedge clk_i) begin
      if (formal_past_valid && rst_ni && $past(rst_ni)) begin
        if ($past(cfg[7])) assert (cfg == $past(cfg));
        if ($past(cfg[7] || bound_locked))
          assert (pmpaddr_q[entry*30 +: 30] == $past(pmpaddr_q[entry*30 +: 30]));
      end
    end
`endif
    always_ff @(posedge clk_i) begin
      if (!rst_ni) begin
        pmpcfg_q[entry*8 +: 8] <= 0;
        pmpaddr_q[entry*30 +: 30] <= 0;
      end else if (csr_commit && !cfg[7]) begin
        if (pmpcfg_select && csr[0] == 1'(entry / 4))
          pmpcfg_q[entry*8 +: 8] <= {cfg_write[7], 2'b00, cfg_write[4:3], permissions};
        if (pmpaddr_select && csr[2:0] == 3'(entry) && !bound_locked)
          pmpaddr_q[entry*30 +: 30] <= csr_new[29:0];
      end
    end
  end

  assign insn = (PIPELINED || EARLY_DECODE) ? insn_q : (compressed_q ? expanded : raw_q);
  assign operation = EARLY_CONTROL && (PIPELINED || EARLY_DECODE) ? operation_q : decode_opcode(insn[6:0]);
  assign compressed_illegal = (PIPELINED || EARLY_DECODE) ? expand_error_q : expand_error;
  assign rs1 = insn[19:15];
  assign rs2 = insn[24:20];
  assign rd = insn[11:7];
  assign funct3 = insn[14:12];
  assign funct7 = insn[31:25];
  assign csr = dbg_halted_o && dbg_reg_i[15:12] == 0 ? dbg_reg_i[11:0] : insn[31:20];
  assign fetched_insn = if_data_i[1:0] == 2'b11 ? if_data_i : expanded;
  // The arriving EX instruction follows either the current EX issuer or,
  // when EX is empty, the occupied WB slot. Register its dependency tags.
  assign incoming_wb_rd = valid_q ? x_rd : wb_rd_q;
  assign incoming_rs1 = fetched_insn[19:15];
  assign incoming_rs2 = fetched_insn[24:20];
  assign incoming_a = incoming_rs1 == 0 ? 0 :
                      (gpr_write && gpr_write_addr == incoming_rs1 ? gpr_write_data : registers[incoming_rs1]);
  assign incoming_b = incoming_rs2 == 0 ? 0 :
                      (gpr_write && gpr_write_addr == incoming_rs2 ? gpr_write_data : registers[incoming_rs2]);
  if (LATCH_OPERANDS && !PIPELINED && EARLY_DECODE) begin : g_latched_rf
    // Read operands in IF and capture them at the existing IF/EX boundary.
    // A retiring instruction's result bypasses into that same boundary, so
    // an immediate dependency neither sees stale data nor adds a bubble.
    assign rf_a = operand_a_q;
    assign rf_b = operand_b_q;
  end else if (ONEHOT_RF && (PIPELINED || EARLY_DECODE)) begin : g_onehot_rf
    // Decode read addresses at the IF/EX boundary. The EX read uses a
    // parallel one-hot reduction, avoiding an address decoder on its path.
    for (genvar bit_index = 0; bit_index < 32; bit_index++) begin : g_bit
      wire [31:1] selected_a, selected_b;
      for (genvar reg_index = 1; reg_index < 32; reg_index++) begin : g_reg
        assign selected_a[reg_index] = rs1_select_q[reg_index] && registers[reg_index][bit_index];
        assign selected_b[reg_index] = rs2_select_q[reg_index] && registers[reg_index][bit_index];
      end
      assign rf_a[bit_index] = |selected_a;
      assign rf_b[bit_index] = |selected_b;
    end
  end else begin : g_indexed_rf
    assign rf_a = rs1 == 0 ? 0 : registers[rs1];
    assign rf_b = rs2 == 0 ? 0 : registers[rs2];
  end
  assign a = PIPELINED && wb_valid_q && !wb_load_q && wb_rs1_match_q ? wb_value_q : rf_a;
  assign b = PIPELINED && wb_valid_q && !wb_load_q && wb_rs2_match_q ? wb_value_q : rf_b;

  assign use_rs1 = operation[OP_LOAD] || operation[OP_STORE] || operation[OP_BRANCH] ||
                   operation[OP_JALR] || operation[OP_IMM] || operation[OP_REG];
  assign use_rs2 = operation[OP_STORE] || operation[OP_BRANCH] || operation[OP_REG];
  assign serial_instruction = operation[OP_SYSTEM] || fence_i;
  assign load_dependency = wb_load_q && ((use_rs1 && wb_rs1_match_q) || (use_rs2 && wb_rs2_match_q));
  // A successful response drains the WB slot and lets an independent EX issue.
  // Only registered ALU results feed the operand muxes above.
  assign wb_retire = PIPELINED && rst_ni && wb_valid_q &&
                     (!wb_load_q || (sram_rsp_valid_i && !sram_rsp_fault_i));
  assign wb_fault = PIPELINED && rst_ni && wb_valid_q && wb_load_q &&
                    sram_rsp_valid_i && sram_rsp_fault_i;
  assign x_ready = !PIPELINED || !wb_valid_q ||
                   (wb_retire && !load_dependency && !serial_instruction);
  // Accept only SRAM reads on the split channel. Store/MMIO use d_ready_i.
  assign split_read = PIPELINED && !store && sram_accept_i;
  assign split_issue = finish && mem && split_read;
  assign instret_increment = PIPELINED ? (wb_retire && wb_count_q) : (finish && !inhibit_q[2]);
  assign imm_i = {{20{insn[31]}}, insn[31:20]};
  assign imm_s = {{20{insn[31]}}, insn[31:25], insn[11:7]};
  assign imm_b = {{19{insn[31]}}, insn[31], insn[7], insn[30:25], insn[11:8], 1'b0};
  assign imm_j = {{11{insn[31]}}, insn[31], insn[19:12], insn[20], insn[30:21], 1'b0};
  assign instruction_bytes = compressed_q ? 32'd2 : 32'd4;
  assign sequential_pc = pc_q + instruction_bytes;
  assign unsigned_less = a < b;
  assign branch_equal = a == b;
  assign branch_less = a[31] == b[31] ? unsigned_less : a[31];
  assign branch_legal = funct3[2] || !funct3[1];
  assign branch_taken = branch_legal &&
      ((funct3[2] ? (funct3[1] ? unsigned_less : branch_less) : branch_equal) ^ funct3[0]);
  assign jump_direct = operation[OP_JAL];
  assign jump_indirect = operation[OP_JALR];
  assign branch_select = operation[OP_BRANCH] && branch_taken;
  assign return_pc = insn == 32'h3020_0073;
  assign sequential_select = !(jump_direct || jump_indirect || branch_select || return_pc);
  assign next_pc = ({32{sequential_select}} & sequential_pc) |
                   ({32{jump_direct}} & (pc_q + imm_j)) |
                   ({32{jump_indirect}} & (address & 32'hffff_fffe)) |
                   ({32{branch_select}} & (pc_q + imm_b)) |
                   ({32{return_pc}} & mepc_q);
  assign redirect_needed = jump_indirect || return_pc ||
                           (jump_direct && imm_j != instruction_bytes) ||
                           (branch_select && imm_b != instruction_bytes);
  assign mul_a = $signed({(funct3 != 3'b011) && a[31], a});
  assign mul_b = $signed({(funct3 < 3'b010) && b[31], b});
  assign product = mul_a * mul_b;

  assign mip = {20'b0, irq_external_i, 3'b0, irq_timer_i, 3'b0, irq_software_i, 3'b0};
  assign pending = mip & mie_q;
  assign interrupt_pending = |pending;
  assign irq_cause = pending[11] ? 32'h8000_000b :
                     pending[3] ? 32'h8000_0003 : 32'h8000_0007;
  assign irq_boundary = rst_ni && !debug_block && !(DEBUG && stepping_q) &&
                        (mie_enable_q || !machine_q) && interrupt_pending && !transaction_q && !deferred_fault_q;
  assign interrupt_take = irq_boundary && (!PIPELINED || !wb_valid_q);

  always_comb begin
    csr_known = 1;
    case (csr)
      12'h300: csr_old = {14'b0, mprv_q, 4'b0, mpp, 3'b0, mpie_q, 3'b0, mie_enable_q, 3'b0};
      12'h301: csr_old = 32'h4010_1104;
      12'h304: csr_old = mie_q;
      12'h305: csr_old = mtvec_q;
      12'h306: csr_old = 0;
      12'h310: csr_old = 0;
      12'h320: csr_old = {29'b0, inhibit_q};
      12'h340: csr_old = mscratch_q;
      12'h341: csr_old = mepc_q;
      12'h342: csr_old = mcause_q;
      12'h343: csr_old = mtval_q;
      12'h344: csr_old = mip;
      12'h7a0: begin csr_old = 0; csr_known = DEBUG; end
      12'h7a1: begin csr_old = trigger_control; csr_known = DEBUG; end
      12'h7a2: begin csr_old = trigger_addr_q; csr_known = DEBUG; end
      12'h7a4: begin csr_old = 4; csr_known = DEBUG; end
      12'hb00: csr_old = cycle_q[31:0];
      12'hb02: csr_old = instret_q[31:0];
      12'hb80: csr_old = cycle_q[63:32];
      12'hb82: csr_old = instret_q[63:32];
      12'hf11, 12'hf12, 12'hf13, 12'hf14, 12'hf15: csr_old = 0;
      default: begin
        csr_old = 0;
        // The upper eight slots of the 16-slot PMP CSR profile are WARL zero.
        csr_known = csr[11:2] == 10'h0e8 || csr[11:4] == 8'h3b;
        if (pmpcfg_select) csr_old = csr[0] ? pmpcfg_q[63:32] : pmpcfg_q[31:0];
        if (pmpaddr_select) csr_old = {2'b00, pmpaddr_q[csr[2:0]*30 +: 30]};
      end
    endcase
  end

  assign csr_operand = funct3[2] ? {27'b0, rs1} : a;
  assign csr_write = funct3[1:0] == 2'b01 || rs1 != 0;
  assign debug_csr_write = dbg_halted_o && dbg_reg_write_i && dbg_reg_i[15:12] == 0 &&
                           csr_known && csr[11:10] != 3;
  assign csr_commit = (finish && csr_do_write) || debug_csr_write;
  always_comb begin
    case (funct3[1:0])
      2'b10: csr_new = csr_old | csr_operand;
      2'b11: csr_new = csr_old & ~csr_operand;
      default: csr_new = csr_operand;
    endcase
    if (debug_csr_write) csr_new = dbg_wdata_i;
  end

  always_comb begin
    legal = 1;
    reg_write = 0;
    divide = 0;
    sleep = 0;
    fence_i = 0;
    return_trap = 0;
    csr_do_write = 0;
    result = 0;
    decode_cause = 2;
    decode_trap_value = compressed_q ? {16'b0, raw_q[15:0]} : raw_q;
    unique case (1'b1)
      operation[OP_LUI]: begin
        reg_write = 1;
        result = {insn[31:12], 12'b0};
      end
      operation[OP_AUIPC]: begin
        reg_write = 1;
        result = pc_q + {insn[31:12], 12'b0};
      end
      operation[OP_JAL]: begin
        reg_write = 1;
        result = sequential_pc;
      end
      operation[OP_JALR]: begin
        legal = funct3 == 0;
        reg_write = 1;
        result = sequential_pc;
      end
      operation[OP_BRANCH]: begin
        legal = branch_legal;
      end
      operation[OP_LOAD]: begin
        legal = funct3 <= 2 || funct3 == 4 || funct3 == 5;
        reg_write = 1;

      end
      operation[OP_STORE]: begin
        legal = funct3 <= 2;

      end
      operation[OP_IMM]: begin
        reg_write = 1;
        case (funct3)
          0: result = address;
          1: begin
            legal = funct7 == 0;
            result = a << rs2;
          end
          2: result = {31'b0, $signed(a) < $signed(imm_i)};
          3: result = {31'b0, a < imm_i};
          4: result = a ^ imm_i;
          5: begin
            legal = funct7 == 0 || funct7 == 7'h20;
            if (funct7[5]) result = $unsigned($signed(a) >>> rs2);
            else result = a >> rs2;
          end
          6: result = a | imm_i;
          7: result = a & imm_i;
        endcase
      end
      operation[OP_REG]: begin
        reg_write = 1;
        if (funct7 == 1) begin
          divide = funct3[2];
          case (funct3)
            0: result = product[31:0];
            1, 2, 3: result = product[63:32];
            default: result = div_result;
          endcase
        end else begin
          legal = funct7 == 0 || (funct7 == 7'h20 && (funct3 == 0 || funct3 == 5));
          case (funct3)
            0: result = funct7[5] ? a - b : a + b;
            1: result = a << b[4:0];
            2: result = {31'b0, branch_less};
            3: result = {31'b0, unsigned_less};
            4: result = a ^ b;
            5: begin
              if (funct7[5]) result = $unsigned($signed(a) >>> b[4:0]);
              else result = a >> b[4:0];
            end
            6: result = a | b;
            7: result = a & b;
          endcase
        end
      end
      operation[OP_FENCE]: begin
        legal = funct3 == 0 || funct3 == 1;
        fence_i = funct3 == 1;
      end
      operation[OP_SYSTEM]: begin
        if (funct3 == 0) begin
          case (insn)
            32'h0000_0073, 32'h0010_0073: begin
              legal = 0;
              decode_cause = insn[20] ? 32'd3 : (machine_q ? 32'd11 : 32'd8);
              decode_trap_value = insn[20] ? pc_q : 0;
            end
            32'h3020_0073: begin
              legal = machine_q;
              return_trap = 1;
            end
            32'h1050_0073: begin
              legal = machine_q;
              sleep = 1;
            end
            default: legal = 0;
          endcase
        end else begin
          legal = machine_q && funct3 != 4 && csr_known && !(csr_write && csr[11:10] == 3);
          csr_do_write = csr_write;
          reg_write = 1;
          result = csr_old;
        end
      end
      default: legal = 0;
    endcase

  end

  assign mem = operation[OP_LOAD] || operation[OP_STORE];
  assign store = operation[OP_STORE];
  assign address = a + (operation[OP_STORE] ? imm_s : imm_i);

  always_comb begin
    cause = decode_cause;
    trap_value = decode_trap_value;
    // Exception priority follows the instruction's architectural order.
    if (deferred_fault_q) begin
      cause = store ? 32'd7 : 32'd5;
      trap_value = address;
    end else if (fetch_fault_q || second_fault_q || !instruction_pmp_ok) begin
      cause = 1;
      trap_value = fetch_fault_q ? pc_q : pc_q + 32'd2;
    end else if (compressed_q && compressed_illegal) begin
      cause = 2;
      trap_value = {16'b0, raw_q[15:0]};
    end else if (legal && mem && misaligned) begin
      cause = store ? 32'd6 : 32'd4;
      trap_value = address;
    end else if (legal && mem && (!pmp_allow[0] || (!split_read && d_ready_i && d_fault_i))) begin
      cause = store ? 32'd7 : 32'd5;
      trap_value = address;
    end
  end

  always_comb begin
    case (funct3[1:0])
      0: begin
        byte_mask = 4'b0001;
        misaligned = 0;
      end
      1: begin
        byte_mask = 4'b0011;
        misaligned = address[0];
      end
      default: begin
        byte_mask = 4'b1111;
        misaligned = |address[1:0];
      end
    endcase
  end

  function automatic logic [31:0] load_data(
    input logic [31:0] word_value, input logic [1:0] lane, input logic [2:0] kind
  );
    logic [31:0] shifted;
    shifted = word_value >> {lane, 3'b000};
    case (kind)
      0: return {{24{shifted[7]}}, shifted[7:0]};
      1: return {{16{shifted[15]}}, shifted[15:0]};
      4: return {24'b0, shifted[7:0]};
      5: return {16'b0, shifted[15:0]};
      default: return shifted;
    endcase
  endfunction
  assign load_value = load_data(d_rdata_i, address[1:0], funct3);
  assign wb_read = load_data(sram_rsp_data_i, wb_address_q[1:0], wb_funct3_q);

  assign dbg_halted_o = DEBUG && halted_q;
  assign debug_gpr_write = dbg_halted_o && dbg_reg_write_i &&
                           dbg_reg_i > 16'h1000 && dbg_reg_i < 16'h1020;
  // The hart and debugger share a single physical register-file write port.
  assign gpr_write = debug_gpr_write || (retire_valid_o && retire_rd_o != 0);
  assign gpr_write_addr = debug_gpr_write ? dbg_reg_i[4:0] : retire_rd_o;
  assign gpr_write_data = debug_gpr_write ? dbg_wdata_i : retire_wdata_o;
  assign debug_break = valid_q && !step_issued_q && !fetch_fault_q && !second_fault_q &&
                       instruction_pmp_ok && !(compressed_q && compressed_illegal) &&
                       insn == 32'h0010_0073 && (machine_q ? dcsr_ebreakm_q : dcsr_ebreaku_q);
  // One debugger-owned mcontrol trigger: exact address, before timing, action 1.
  assign trigger_control = 32'h2800_0000 |
                           (trigger_hit_q ? 32'h0010_0000 : 32'b0) |
                           ((|trigger_enable_q[2:0]) ? 32'h0000_1000 : 32'b0) |
                           {25'b0, trigger_enable_q[4], 2'b0, trigger_enable_q[3:0]};
  assign debug_trigger = DEBUG && valid_q && !step_issued_q &&
                         !fetch_fault_q && !second_fault_q && instruction_pmp_ok &&
                         !(compressed_q && compressed_illegal) &&
                         (machine_q ? trigger_enable_q[4] : trigger_enable_q[3]) &&
                         ((trigger_enable_q[2] && pc_q == trigger_addr_q) ||
                          (mem && legal && !misaligned && pmp_allow[0] && address == trigger_addr_q &&
                           (store ? trigger_enable_q[1] : trigger_enable_q[0])));
  assign debug_stop = DEBUG && !halted_q && !transaction_q && !deferred_fault_q &&
                      (dbg_halt_i || debug_trigger || debug_break || step_issued_q);
  assign debug_block = DEBUG && (halted_q || debug_stop);
  always_comb begin
    dbg_rdata_o = 0;
    if (dbg_halted_o) begin
      case (dbg_reg_i)
        16'h07b0: begin
          dbg_rdata_o[31:28] = 4;
          dbg_rdata_o[15] = dcsr_ebreakm_q;
          dbg_rdata_o[12] = dcsr_ebreaku_q;
          dbg_rdata_o[8:6] = debug_cause_q;
          dbg_rdata_o[2] = dcsr_step_q;
          dbg_rdata_o[1:0] = machine_q ? 2'b11 : 2'b00;
        end
        16'h07b1: dbg_rdata_o = pc_q;
        default: if (dbg_reg_i > 16'h1000 && dbg_reg_i < 16'h1020)
          dbg_rdata_o = registers[dbg_reg_i[4:0]];
        else if (dbg_reg_i[15:12] == 0 && csr_known)
          dbg_rdata_o = csr_old;
      endcase
    end
  end

  assign d_valid_o = rst_ni && !debug_block && valid_q && !irq_boundary && x_ready && legal && mem &&
                     !fetch_fault_q && !second_fault_q && !(compressed_q && compressed_illegal) &&
                     !misaligned && pmp_allow[0] && instruction_pmp_ok && !deferred_fault_q;
  assign d_write_o = store;
  assign d_addr_o = address;
  assign d_strb_o = store ? byte_mask << address[1:0] : 4'b0;
  assign d_wdata_o = b << {address[1:0], 3'b000};
  assign exception = deferred_fault_q || !legal || fetch_fault_q || second_fault_q || !instruction_pmp_ok ||
                     (compressed_q && compressed_illegal) ||
                     (mem && (misaligned || !pmp_allow[0] || (!split_read && d_ready_i && d_fault_i)));
  assign div_start = rst_ni && !debug_block && valid_q && divide && !exception &&
                     !irq_boundary && x_ready && !div_busy && !div_done;
  assign finish = rst_ni && !debug_block && valid_q && !irq_boundary && x_ready && !exception &&
                  (!mem || split_read || d_ready_i) && (!divide || div_done);
  assign take_trap = wb_fault || interrupt_take ||
                     (rst_ni && !debug_block && valid_q && exception && (!PIPELINED || !wb_valid_q));
  assign trap_cause_o = wb_fault ? 32'd5 : (interrupt_take ? irq_cause : cause);
  assign trap_valid_o = take_trap;
  assign trap_pc = {mtvec_q[31:2], 2'b0} +
                   ((interrupt_take && mtvec_q[0]) ? {25'b0, irq_cause[4:0], 2'b0} : 32'b0);
  assign x_rd = reg_write ? rd : 5'b0;
  assign x_value = x_rd == 0 ? 32'b0 : (mem ? load_value : result);
  assign retire_valid_o = PIPELINED ? wb_retire : finish;
  assign retire_pc_o = PIPELINED && (wb_retire || wb_fault) ? wb_pc_q : pc_q;
  assign retire_insn_o = PIPELINED ? wb_raw_q : (compressed_q ? {16'b0, raw_q[15:0]} : raw_q);
  assign retire_rd_o = PIPELINED ? wb_rd_q : x_rd;
  assign retire_wdata_o = PIPELINED ? (wb_rd_q == 0 ? 32'b0 : (wb_load_q ? wb_read : wb_value_q)) : x_value;

  // Fetch sequentially alongside execution. The fetch port is a stateless probe.
  assign if_addr_o = valid_q ? (REDIRECT_FETCH ? next_pc : sequential_pc) : pc_q;
  assign fetch_probe = rst_ni && !debug_block && !sleeping_q && !take_trap &&
                       (!valid_q || (finish && (REDIRECT_FETCH || (PIPELINED ? !redirect_needed : next_pc == sequential_pc)) && !sleep && !fence_i &&
                        !return_trap && !(csr_do_write && (pmpcfg_select || pmpaddr_select))));
  assign if_valid_o = fetch_probe && pmp_allow[2];
  assign debug_pc_write = DEBUG && halted_q && dbg_reg_write_i && dbg_reg_i == 16'h07b1 &&
                          !take_trap && !finish;

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      pc_q <= RESET_PC;
      halted_q <= 0;
      stepping_q <= 0;
      step_issued_q <= 0;
      dcsr_step_q <= 0;
      dcsr_ebreakm_q <= 0;
      dcsr_ebreaku_q <= 0;
      debug_cause_q <= 0;
      trigger_hit_q <= 0;
      trigger_enable_q <= 0;
      trigger_addr_q <= 0;
      valid_q <= 0;
      sleeping_q <= 0;
      transaction_q <= 0;
      raw_q <= 0;
      insn_q <= 0;
      operation_q <= 0;
      rs1_select_q <= 1;
      rs2_select_q <= 1;
      operand_a_q <= 0;
      operand_b_q <= 0;
      wb_rs1_match_q <= 0;
      wb_rs2_match_q <= 0;
      expand_error_q <= 0;
      wb_valid_q <= 0;
      deferred_fault_q <= 0;
      wb_load_q <= 0;
      wb_count_q <= 0;
      wb_rd_q <= 0;
      wb_pc_q <= 0;
      wb_address_q <= 0;
      wb_raw_q <= 0;
      wb_value_q <= 0;
      wb_funct3_q <= 0;
      compressed_q <= 0;
      fetch_fault_q <= 0;
      second_fault_q <= 0;
      instruction_pmp_q <= 0;
      mtvec_q <= 0;
      mscratch_q <= 0;
      mepc_q <= 0;
      mcause_q <= 0;
      mtval_q <= 0;
      mie_q <= 0;
      mie_enable_q <= 0;
      mpie_q <= 0;
      machine_q <= 1;
      mpp_machine_q <= 0;
      mprv_q <= 0;
      inhibit_q <= 0;
      cycle_q <= 0;
      instret_q <= 0;
      cycle_full_q <= 0;
      instret_full_q <= 0;
    end else begin
      // Trap, architectural retirement, and a halted debugger are the only
      // PC update owners; the one-hot data terms keep the late write enable
      // out of a chain of 32-bit priority multiplexers.
      pc_q <= ({32{take_trap}} & trap_pc) |
              ({32{finish && !take_trap}} & next_pc) |
              ({32{debug_pc_write}} & {dbg_wdata_i[31:1], 1'b0}) |
              ({32{!take_trap && !finish && !debug_pc_write}} & pc_q);
      if (DEBUG) begin
        if (debug_stop && (!PIPELINED || !wb_valid_q)) begin
          halted_q <= 1;
          valid_q <= 0;
          sleeping_q <= 0;
          stepping_q <= 0;
          step_issued_q <= 0;
          debug_cause_q <= debug_trigger ? 3'd2 : (debug_break ? 3'd1 : (dbg_halt_i ? 3'd3 : 3'd4));
          if (debug_trigger) trigger_hit_q <= 1;
        end
        if (halted_q && dbg_resume_i) begin
          halted_q <= 0;
          stepping_q <= dcsr_step_q;
        end
        if (stepping_q && (finish || take_trap)) step_issued_q <= 1;
        if (halted_q && dbg_reg_write_i) begin
          case (dbg_reg_i)
            16'h07a1: begin
              trigger_hit_q <= dbg_wdata_i[20];
              // Unsupported match, timing, size and action encodings disable
              // the trigger rather than silently matching another address.
              if (dbg_wdata_i[31:27] == 5'b00101 &&
                  dbg_wdata_i[19:7] == 13'h020)
                trigger_enable_q <= {dbg_wdata_i[6], dbg_wdata_i[3:0]};
              else
                trigger_enable_q <= 0;
            end
            16'h07a2: trigger_addr_q <= dbg_wdata_i;
            16'h07b0: begin
              dcsr_step_q <= dbg_wdata_i[2];
              dcsr_ebreaku_q <= dbg_wdata_i[12];
              dcsr_ebreakm_q <= dbg_wdata_i[15];
              machine_q <= dbg_wdata_i[1:0] == 2'b11;
            end
            16'h07b1: ;
            default: ;
          endcase
        end
      end
      cycle_q <= cycle_next;
      instret_q <= instret_next;
      for (int byte_index = 0; byte_index < 7; byte_index++) begin
        cycle_full_q[byte_index] <= &cycle_next[byte_index*8 +: 8];
        instret_full_q[byte_index] <= &instret_next[byte_index*8 +: 8];
      end
      if (PIPELINED && (wb_retire || wb_fault)) wb_valid_q <= 0;
      if (gpr_write) registers[gpr_write_addr] <= gpr_write_data;
      if (sleeping_q && interrupt_pending) sleeping_q <= 0;
      if (div_start || (d_valid_o && !split_read && !d_ready_i)) transaction_q <= 1;
      if (PIPELINED && wb_valid_q && d_valid_o && !split_read && d_ready_i && d_fault_i)
        deferred_fault_q <= 1;
      if (take_trap) begin
        deferred_fault_q <= 0;
        valid_q <= 0;
        sleeping_q <= 0;
        transaction_q <= 0;
        machine_q <= 1;
        mpp_machine_q <= machine_q;
        mpie_q <= mie_enable_q;
        mie_enable_q <= 0;
        mepc_q <= wb_fault ? wb_pc_q : pc_q;
        mcause_q <= trap_cause_o;
        mtval_q <= wb_fault ? wb_address_q : (interrupt_take ? 0 : trap_value);
      end else begin
        if (finish) begin
          valid_q <= 0;
          transaction_q <= 0;
          if (PIPELINED) begin
            wb_valid_q <= 1;
            wb_load_q <= split_issue;
            wb_count_q <= !inhibit_q[2] &&
                          !(csr_do_write && (csr == 12'hb02 || csr == 12'hb82));
            wb_pc_q <= pc_q;
            wb_raw_q <= compressed_q ? {16'b0, raw_q[15:0]} : raw_q;
            wb_rd_q <= x_rd;
            wb_value_q <= x_value;
            wb_address_q <= address;
            wb_funct3_q <= funct3;
          end
          if (sleep && !interrupt_pending) sleeping_q <= 1;
          if (return_trap) begin
            machine_q <= mpp_machine_q;
            mpp_machine_q <= 0;
            if (!mpp_machine_q) mprv_q <= 0;
            mie_enable_q <= mpie_q;
            mpie_q <= 1;
          end
        end
        if (csr_commit) begin
            case (csr)
              12'h300: begin
                mie_enable_q <= csr_new[3];
                mpie_q <= csr_new[7];
                mpp_machine_q <= csr_new[12:11] == 2'b11;
                mprv_q <= csr_new[17];
              end
              12'h304: mie_q <= csr_new & 32'h0000_0888;
              12'h305: mtvec_q <= {csr_new[31:2], 1'b0, csr_new[1:0] == 1};
              12'h320: inhibit_q <= csr_new[2:0] & 3'b101;
              12'h340: mscratch_q <= csr_new;
              12'h341: mepc_q <= {csr_new[31:1], 1'b0};
              12'h342: mcause_q <= csr_new;
              12'h343: mtval_q <= csr_new;
              default: ;
            endcase
        end
        if (pmp_blocked_fetch) begin
          valid_q <= 1;
          raw_q <= 32'h0000_0001;
          insn_q <= 32'h0000_0013;
          operation_q <= decode_opcode(7'h13);
          rs1_select_q <= 1;
          rs2_select_q <= 1;
          operand_a_q <= 0;
          operand_b_q <= 0;
          wb_rs1_match_q <= 0;
          wb_rs2_match_q <= 0;
          expand_error_q <= 0;
          compressed_q <= 1;
          fetch_fault_q <= 1;
          second_fault_q <= 0;
          instruction_pmp_q <= 0;
        end else if (if_valid_o && if_ready_i) begin
          valid_q <= 1;
          raw_q <= if_data_i;
          insn_q <= fetched_insn;
          operation_q <= decode_opcode(fetched_insn[6:0]);
          rs1_select_q <= 32'd1 << fetched_insn[19:15];
          rs2_select_q <= 32'd1 << fetched_insn[24:20];
          operand_a_q <= incoming_a;
          operand_b_q <= incoming_b;
          wb_rs1_match_q <= incoming_wb_rd != 0 && incoming_wb_rd == fetched_insn[19:15];
          wb_rs2_match_q <= incoming_wb_rd != 0 && incoming_wb_rd == fetched_insn[24:20];
          expand_error_q <= expand_error;
          compressed_q <= if_data_i[1:0] != 2'b11;
          fetch_fault_q <= if_fault_i[0];
          second_fault_q <= if_data_i[1:0] == 2'b11 && if_fault_i[1];
          instruction_pmp_q <= if_data_i[1:0] != 2'b11 ||
                               (!incoming_second_parcel[32] && pmp_allow[1]);
        end
      end
    end
  end
`ifdef FORMAL
  always @(posedge clk_i) begin
    formal_past_valid <= 1;
    if (!formal_past_valid) assume (!rst_ni);
    if (formal_past_valid && rst_ni) begin
      assert (!(retire_valid_o && trap_valid_o));
      if ($past(rst_ni)) begin
        for (int byte_index = 0; byte_index < 7; byte_index++) begin
          assert (cycle_full_q[byte_index] == (&cycle_q[byte_index*8 +: 8]));
          assert (instret_full_q[byte_index] == (&instret_q[byte_index*8 +: 8]));
        end
        assert (advance_counter(cycle_q, cycle_full_q, !inhibit_q[0]) ==
                cycle_q + 64'(!inhibit_q[0]));
        assert (advance_counter(instret_q, instret_full_q, instret_increment) ==
                instret_q + 64'(instret_increment));
      end
      if (DEBUG && dbg_halted_o) begin
        assert (!valid_q && !wb_valid_q && !transaction_q);
        assert (!if_valid_o && !d_valid_o && !retire_valid_o && !trap_valid_o);
      end
      if (PIPELINED) begin
        if (sram_rsp_valid_i) assume (wb_valid_q && wb_load_q);
        assert (!wb_fault || (!d_valid_o && !finish));
        assert (!wb_valid_q || !load_dependency || !finish);
        assert (!split_issue || !wb_valid_q || wb_retire);
        if (valid_q && wb_valid_q) begin
          assert (wb_rs1_match_q == (wb_rd_q != 0 && wb_rd_q == rs1));
          assert (wb_rs2_match_q == (wb_rd_q != 0 && wb_rd_q == rs2));
        end
      end
      if (ONEHOT_RF && (PIPELINED || EARLY_DECODE) && valid_q) begin
        assert (rs1_select_q == (32'd1 << rs1));
        assert (rs2_select_q == (32'd1 << rs2));
      end
      if (EARLY_CONTROL && (PIPELINED || EARLY_DECODE) && valid_q)
        assert (operation_q == decode_opcode(insn[6:0]));
      if (LATCH_OPERANDS && !PIPELINED && EARLY_DECODE && valid_q) begin
        assert (operand_a_q == (rs1 == 0 ? 32'b0 : registers[rs1]));
        assert (operand_b_q == (rs2 == 0 ? 32'b0 : registers[rs2]));
      end
      assert (!if_valid_o || !if_addr_o[0]);
      assert (!retire_valid_o || !retire_pc_o[0]);
      assert (retire_rd_o != 0 || retire_wdata_o == 0);
      assert (!d_valid_o || (!misaligned && pmp_allow[0] && instruction_pmp_ok));
      assert (!if_valid_o || pmp_allow[2]);
      assert (PIPELINED || !retire_valid_o || instruction_pmp_ok);
      if ($past(rst_ni && pmp_blocked_fetch)) begin
        assert (valid_q);
        assert (fetch_fault_q);
      end
      assert (!d_valid_o || !trap_valid_o || (!d_write_o || d_fault_i));
      if ($past(rst_ni && d_valid_o && !split_read && !d_ready_i)) begin
        assert (d_valid_o);
        assert (d_addr_o == $past(d_addr_o));
        assert (d_write_o == $past(d_write_o));
        assert (d_strb_o == $past(d_strb_o));
        if (d_write_o) assert (d_wdata_o == $past(d_wdata_o));
      end
      if ($past(rst_ni && trap_valid_o)) assert (!valid_q);
    end
  end
`endif
endmodule
