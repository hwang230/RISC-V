`include "cpu_pkg.sv"
`include "./alu/alu.sv"
`include "./alu/alu_div_iterative.sv"
`include "./alu/alu_mul_iterative.sv"
`ifndef CORE_ASIC_SYNTH
`ifndef CORE_STANDALONE
`include "./memory/memory_system.sv"
`endif
`endif
`include "decoder.sv"
`include "fetch.sv"
`include "regfile.sv"
`include "imm_gen.sv"

import cpu_pkg::*;

module core #(
    parameter int DATA_WIDTH = 32,
    parameter int ADDR_WIDTH = 32,
    parameter int L1_CACHE_SIZE = 64 * 1024,
    parameter int L2_CACHE_SIZE = 256 * 1024,
    parameter int L1_NUM_WAYS = 4,
    parameter int L2_NUM_WAYS = 4,
    parameter int L1_LATENCY = 1,
    parameter int L2_LATENCY = 5,
    parameter int DRAM_LATENCY = 80,
    parameter int DRAM_SIZE = 1024 * 1024,
    parameter bit REGISTER_DMEM_RESPONSE = 1'b0,
    parameter bit REGISTER_EXECUTE_OPERANDS = 1'b1
)(
    input logic clk,
    input logic rst_n,
    output logic retire_valid,
    output logic [31:0] retire_pc,
    output logic [31:0] retire_instr,
    output logic retire_rd_we,
    output logic [4:0] retire_rd,
    output logic [31:0] retire_rd_data,
    output logic retire_mem_we,
    output logic [31:0] retire_mem_addr,
    output logic [31:0] retire_mem_data,
    output logic [3:0] retire_mem_strb,
    output logic retire_trap,
    output logic [31:0] retire_cause,
    output logic [31:0] retire_tval
`ifdef CORE_ASIC_SYNTH
    , output logic                   i_read
    , output logic [ADDR_WIDTH-1:0]   i_addr
    , input  logic [DATA_WIDTH-1:0]   i_data
    , input  logic                   i_waitrequest
    , output logic                   d_read
    , output logic                   d_write
    , output logic [ADDR_WIDTH-1:0]   d_addr
    , output logic [DATA_WIDTH-1:0]   d_wdata
    , output logic [DATA_WIDTH/8-1:0] d_wstrb
    , input  logic [DATA_WIDTH-1:0]   d_rdata
    , input  logic                   d_waitrequest
`endif
);

`ifndef CORE_ASIC_SYNTH
    logic                    i_read;
    logic [ADDR_WIDTH-1:0]    i_addr;
    logic [DATA_WIDTH-1:0]    i_data;
    logic                    i_waitrequest;
    logic                    d_read;
    logic                    d_write;
    logic [ADDR_WIDTH-1:0]    d_addr;
    logic [DATA_WIDTH-1:0]    d_wdata;
    logic [DATA_WIDTH/8-1:0]  d_wstrb;
    logic [DATA_WIDTH-1:0]    d_rdata;
    logic                    d_waitrequest;
`endif

    localparam int BYTE_LANES        = DATA_WIDTH / 8;
    localparam int BYTE_OFFSET_BITS  = $clog2(BYTE_LANES);

    localparam logic [1:0] WB_ALU    = 2'b00;
    localparam logic [1:0] WB_LOAD   = 2'b01;
    localparam logic [1:0] WB_PC4    = 2'b10;
    localparam logic [1:0] WB_IMM    = 2'b11;

    localparam logic [1:0] MEM_BYTE  = 2'b00;
    localparam logic [1:0] MEM_HALF  = 2'b01;
    localparam logic [1:0] MEM_WORD  = 2'b10;

    localparam logic [1:0] FWD_REG   = 2'b00;
    localparam logic [1:0] FWD_MEMWB = 2'b01;
    localparam logic [1:0] FWD_EXMEM = 2'b10;
    localparam logic [1:0] FWD_DMEM  = 2'b11;

    // ------------------------------------------------------------------------
    // Fetch stage
    // ------------------------------------------------------------------------
    logic                  jump_en;
    logic [ADDR_WIDTH-1:0] jump_target;
    logic                  redirect_pending;
    logic [ADDR_WIDTH-1:0] redirect_target;
    logic                  branch_update_valid;
    logic [ADDR_WIDTH-1:0] branch_update_pc;
    logic                  branch_update_taken;
    logic [DATA_WIDTH-1:0] instr;
    logic                  instr_valid;
    logic [ADDR_WIDTH-1:0] instr_pc;
    logic                  instr_pred_taken;
    logic                  pipeline_stall;
    logic                  hazard_stall;
    logic                  front_stall;

    fetch #(.REGISTER_BHT_UPDATE(1'b1)) u_fetch (
        .clk(clk),
        .rst_n(rst_n),
        // Fetch may continue filling its FIFO while the in-order backend is
        // blocked by a data-side wait. The FIFO and redirect logic provide
        // the required backpressure/flush behavior.
        .stall(1'b0),
        .jump_en(redirect_pending),
        .jump_target(redirect_target),
        .branch_update_valid(branch_update_valid),
        .branch_update_pc(branch_update_pc),
        .branch_update_taken(branch_update_taken),
        .consume(decode_enable),
        .consume_second(1'b0),
        .i_read(i_read),
        .i_addr(i_addr),
        .i_data(i_data),
        .i_waitrequest(i_waitrequest),
        .instr(instr),
        .instr_valid(instr_valid),
        .instr_pc(instr_pc),
        .instr_pred_taken(instr_pred_taken),
        .instr_second(),
        .instr_second_valid(),
        .instr_second_pc(),
        .instr_second_pred_taken()
    );

    // ------------------------------------------------------------------------
    // Decode stage
    // ------------------------------------------------------------------------
    opcode_e cur_opcode;
    logic [2:0] cur_funct3;
    logic [6:0] cur_funct7;

    assign cur_opcode = opcode_e'(instr[6:0]);
    assign cur_funct3 = instr[14:12];
    assign cur_funct7 = instr[31:25];

    alu_op_e    cur_id_alu_op;
    logic       cur_id_mem_read;
    logic       cur_id_mem_write;
    logic       cur_id_reg_write;
    logic       cur_id_mem_to_reg_write;
    logic       cur_id_alu_src_imm;
    logic       cur_id_alu_src_pc;
    logic       cur_id_branch;
    logic       cur_id_jump;
    logic       cur_id_jalr;
    logic       cur_id_uses_rs1;
    logic       cur_id_uses_rs2;
    logic       cur_id_uses_rd_old;
    imm_src_e   cur_id_imm_type;
    logic [1:0] cur_id_wb_sel;
    logic [1:0] cur_id_mem_size;
    logic       cur_id_mem_unsigned;
    logic       cur_id_illegal_instr;

    decoder u_decoder (
        .cur_opcode(cur_opcode),
        .cur_funct3(cur_funct3),
        .cur_funct7(cur_funct7),
        .cur_id_alu_op(cur_id_alu_op),
        .cur_id_mem_read(cur_id_mem_read),
        .cur_id_mem_write(cur_id_mem_write),
        .cur_id_reg_write(cur_id_reg_write),
        .cur_id_mem_to_reg_write(cur_id_mem_to_reg_write),
        .cur_id_alu_src_imm(cur_id_alu_src_imm),
        .cur_id_alu_src_pc(cur_id_alu_src_pc),
        .cur_id_branch(cur_id_branch),
        .cur_id_jump(cur_id_jump),
        .cur_id_jalr(cur_id_jalr),
        .cur_id_uses_rs1(cur_id_uses_rs1),
        .cur_id_uses_rs2(cur_id_uses_rs2),
        .cur_id_uses_rd_old(cur_id_uses_rd_old),
        .cur_id_imm_type(cur_id_imm_type),
        .cur_id_wb_sel(cur_id_wb_sel),
        .cur_id_mem_size(cur_id_mem_size),
        .cur_id_mem_unsigned(cur_id_mem_unsigned),
        .cur_id_illegal_instr(cur_id_illegal_instr)
    );

    logic [DATA_WIDTH-1:0] imm_out;

    imm_gen u_imm_gen (
        .instr(instr),
        .imm_type(cur_id_imm_type),
        .imm_out(imm_out)
    );

    // Register-file read values are captured into ID/EX below.
    logic [DATA_WIDTH-1:0] rs1_val;
    logic [DATA_WIDTH-1:0] rs2_val;
    logic [DATA_WIDTH-1:0] rd_old_val;

    // ------------------------------------------------------------------------
    // Register file
    // ------------------------------------------------------------------------
    regfile #(
        .ADDR_WIDTH(5),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_regfile (
        .clk(clk),
        .we(mem_wb_valid && mem_wb_reg_write),
        .rs1_addr(instr[19:15]),
        .rs2_addr(instr[24:20]),
        .rd_old_addr(instr[11:7]),
        .rd_addr(mem_wb_rd),
        .rd_data(wb_data),
        .rs1_data(rs1_val),
        .rs2_data(rs2_val),
        .rd_old_data(rd_old_val)
    );

    // ------------------------------------------------------------------------
    // Execute stage
    // ------------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] alu_result;
    logic [ADDR_WIDTH-1:0] jalr_addr;

    alu #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .COMBINATIONAL_MULTIPLY(1'b0)
    ) u_alu (
        .rs1_val(execute_rs1_val),
        .rs2_val(execute_rs2_val),
        .rd_old_val(execute_rd_old_val),
        .pc_val(DATA_WIDTH'(id_ex_instr_pc)),
        .imm_val(id_ex_imm_out),
        .cur_id_alu_op(id_ex_alu_op),
        .cur_id_alu_src_imm(!REGISTER_EXECUTE_OPERANDS && id_ex_alu_src_imm),
        .cur_id_alu_src_pc(!REGISTER_EXECUTE_OPERANDS && id_ex_alu_src_pc),
        .alu_result(alu_result),
        .alu_addr(),
        .arithmetic_addr(jalr_addr),
        .branch_taken(branch_update_taken)
    );

    // ------------------------------------------------------------------------
    // Memory stage
    // ------------------------------------------------------------------------
`ifndef CORE_ASIC_SYNTH
    memory_system #(
        .L1_CACHE_SIZE(L1_CACHE_SIZE),
        .L2_CACHE_SIZE(L2_CACHE_SIZE),
`ifdef CORE_STANDALONE
        .NUM_WAYS(L1_NUM_WAYS),
`else
        .L1_NUM_WAYS(L1_NUM_WAYS),
        .L2_NUM_WAYS(L2_NUM_WAYS),
`endif
        .L1_LATENCY(L1_LATENCY),
        .L2_LATENCY(L2_LATENCY),
        .DRAM_LATENCY(DRAM_LATENCY),
        .DRAM_SIZE(DRAM_SIZE)
    ) u_memory_system (
        .clk(clk),
        .rst_n(rst_n),
        .i_read(i_read),
        .i_addr(i_addr),
        .i_data(i_data),
        .i_waitrequest(i_waitrequest),
        .d_read(d_read),
        .d_write(d_write),
        .d_addr(d_addr),
        .d_wdata(d_wdata),
        .d_wstrb(d_wstrb),
        .d_rdata(d_rdata),
        .d_waitrequest(d_waitrequest)
    );
`endif

    // ------------------------------------------------------------------------
    // Pipeline registers
    // ------------------------------------------------------------------------

    // ID/EX: decoded instruction and operands consumed by execute.
    logic                  id_ex_valid;
    logic [4:0]            id_ex_rd;
    logic [4:0]            id_ex_rs1_addr;
    logic [4:0]            id_ex_rs2_addr;
    logic [DATA_WIDTH-1:0] id_ex_rs1_val;
    logic [DATA_WIDTH-1:0] id_ex_rs2_val;
    logic [DATA_WIDTH-1:0] id_ex_rd_old_val;
    logic [DATA_WIDTH-1:0] id_ex_imm_out;
    logic [ADDR_WIDTH-1:0] id_ex_instr_pc;
    alu_op_e               id_ex_alu_op;
    logic                  id_ex_alu_src_imm;
    logic                  id_ex_alu_src_pc;
    logic                  id_ex_branch;
    logic                  id_ex_pred_taken;
    logic                  id_ex_jump;
    logic                  id_ex_jalr;
    logic                  id_ex_mem_read;
    logic                  id_ex_mem_write;
    logic                  id_ex_mem_to_reg_write;
    logic [1:0]            id_ex_mem_size;
    logic                  id_ex_mem_unsigned;
    logic                  id_ex_reg_write;
    logic [1:0]            id_ex_wb_sel;
    logic                  id_ex_illegal_instr;

    // Forwarding and hazard controls.
    logic [DATA_WIDTH-1:0] execute_rs1_val;
    logic [DATA_WIDTH-1:0] execute_rs2_val;
    logic [DATA_WIDTH-1:0] execute_rd_old_val;
    logic [DATA_WIDTH-1:0] ex_mem_forward_data;
    logic [DATA_WIDTH-1:0] ex_mem_load_forward_data;
    logic [DATA_WIDTH-1:0] decode_rs1_capture;
    logic [DATA_WIDTH-1:0] decode_rs2_capture;
    logic [DATA_WIDTH-1:0] decode_rd_old_capture;
    logic [1:0]            forward_rs1_sel;
    logic [1:0]            forward_rs2_sel;
    logic [1:0]            forward_rd_old_sel;

    // EX/MEM: execute results and controls consumed by data memory.
    logic                  ex_mem_valid;
    logic [4:0]            ex_mem_rd;
    logic [DATA_WIDTH-1:0] ex_mem_alu_result;
    logic [DATA_WIDTH-1:0] ex_mem_rs2_val;
    logic [DATA_WIDTH-1:0] ex_mem_imm_out;
    logic [ADDR_WIDTH-1:0] ex_mem_instr_pc;
    logic                  ex_mem_mem_read;
    logic                  ex_mem_mem_write;
    logic                  ex_mem_mem_to_reg_write;
    logic [1:0]            ex_mem_mem_size;
    logic                  ex_mem_mem_unsigned;
    logic                  ex_mem_reg_write;
    logic [1:0]            ex_mem_wb_sel;
    logic                  ex_mem_illegal_instr;

    // MEM/WB: values and controls consumed by writeback.
    logic                  mem_wb_valid;
    logic [4:0]            mem_wb_rd;
    logic [DATA_WIDTH-1:0] mem_wb_alu_result;
    logic [DATA_WIDTH-1:0] mem_wb_d_rdata;
    logic [DATA_WIDTH-1:0] mem_wb_imm_out;
    logic [ADDR_WIDTH-1:0] mem_wb_instr_pc;
    logic                  mem_wb_mem_to_reg_write;
    logic [1:0]            mem_wb_mem_size;
    logic                  mem_wb_mem_unsigned;
    logic                  mem_wb_reg_write;
    logic [1:0]            mem_wb_sel;
    logic                  mem_wb_illegal_instr;

    // Writeback formatting.
    logic [DATA_WIDTH-1:0] wb_data;

    // Common architectural observation interface shared with ooo_core.
    // These metadata registers never feed pipeline control or execution.
    logic [31:0] id_ex_instr, ex_mem_instr, mem_wb_instr;
    logic mem_wb_store;
    logic [31:0] mem_wb_store_addr, mem_wb_store_data;
    logic [3:0] mem_wb_store_strb;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            id_ex_instr <= 0;
            ex_mem_instr <= 0;
            mem_wb_instr <= 0;
            mem_wb_store <= 0;
            mem_wb_store_addr <= 0;
            mem_wb_store_data <= 0;
            mem_wb_store_strb <= 0;
        end else begin
            if (decode_enable) id_ex_instr <= instr[31:0];
            if (memory_advance) begin
                ex_mem_instr <= id_ex_instr;
                mem_wb_instr <= ex_mem_instr;
                mem_wb_store <= ex_mem_valid && ex_mem_mem_write;
                mem_wb_store_addr <= 32'(d_addr);
                mem_wb_store_data <= 32'(d_wdata);
                mem_wb_store_strb <= 4'(d_wstrb);
            end
        end
    end
    assign retire_valid = rst_n && mem_wb_valid;
    assign retire_pc = 32'(mem_wb_instr_pc);
    assign retire_instr = mem_wb_instr;
    assign retire_rd_we = retire_valid && mem_wb_reg_write && mem_wb_rd != 0;
    assign retire_rd = mem_wb_rd;
    assign retire_rd_data = 32'(wb_data);
    assign retire_mem_we = retire_valid && mem_wb_store;
    assign retire_mem_addr = mem_wb_store_addr;
    assign retire_mem_data = mem_wb_store_data;
    assign retire_mem_strb = mem_wb_store_strb;
    assign retire_trap = 1'b0;
    assign retire_cause = 0;
    assign retire_tval = 0;
    logic [DATA_WIDTH-1:0] load_data_formatted;
    logic [7:0]             load_byte;
    logic [15:0]            load_half;
    logic [31:0]            load_word;
    // Pipeline advance controls.
    // A data-side wait request stalls the front end and holds EX/MEM. A
    // load-use hazard stalls only the front end and inserts an ID/EX bubble.
    logic fetch_enable;
    logic decode_enable;
    logic memory_advance;
    logic operands_prepared, prepare_operands, operand_hold, execute_valid;
    logic [DATA_WIDTH-1:0] forwarded_rs1, forwarded_rs2, forwarded_rd_old;
    logic id_ex_is_div, id_ex_is_mul, id_ex_is_multicycle;
    logic multicycle_hold, multicycle_pending, multicycle_issue;
    logic multicycle_resp_ready, multicycle_result_accept;
    logic div_req_valid;
    logic div_req_ready;
    logic div_resp_valid;
    logic [DATA_WIDTH-1:0] div_resp_result;
    logic [4:0] div_resp_tag;
    logic div_req_signed;
    logic div_req_remainder;
    logic mul_req_valid, mul_req_ready, mul_resp_valid;
    logic [DATA_WIDTH-1:0] mul_resp_result;
    logic [4:0] mul_resp_tag;

    // ------------------------------------------------------------------------
    // Memory request and pipeline control signals
    // ------------------------------------------------------------------------
    logic dmem_request, dmem_complete, dmem_wait;
    logic [DATA_WIDTH-1:0] dmem_load_formatted;

    assign dmem_request = ex_mem_valid && (ex_mem_mem_read || ex_mem_mem_write);
    assign d_read  = ex_mem_valid && ex_mem_mem_read && !dmem_complete;
    assign d_write = ex_mem_valid && ex_mem_mem_write && !dmem_complete;
    assign d_addr  = ex_mem_alu_result;
    assign pipeline_stall = rst_n && dmem_wait;

    if (REGISTER_DMEM_RESPONSE) begin : g_registered_dmem_response
        // Hold EX/MEM through acceptance. Drop the bus request immediately
        // after acceptance so the extra cycle cannot replay a store.
        assign dmem_wait = dmem_request && !dmem_complete;
        always_ff @(posedge clk) begin
            if (!rst_n) begin
                dmem_complete <= 1'b0;
                ex_mem_load_forward_data <= '0;
            end else if (dmem_request && !dmem_complete && !d_waitrequest) begin
                dmem_complete <= 1'b1;
                ex_mem_load_forward_data <= dmem_load_formatted;
            end else begin
                dmem_complete <= 1'b0;
            end
        end
    end else begin : g_direct_dmem_response
        assign dmem_complete = 1'b0;
        assign dmem_wait = d_waitrequest;
        assign ex_mem_load_forward_data = dmem_load_formatted;
    end
    assign front_stall = pipeline_stall || hazard_stall;

    assign id_ex_is_div = (id_ex_alu_op == ALU_DIV) ||
                          (id_ex_alu_op == ALU_DIVU) ||
                          (id_ex_alu_op == ALU_REM) ||
                          (id_ex_alu_op == ALU_REMU);
    assign id_ex_is_mul = id_ex_alu_op inside {ALU_MUL, ALU_MULH, ALU_MULHSU, ALU_MULHU, ALU_MAC};
    assign id_ex_is_multicycle = id_ex_is_div || id_ex_is_mul;
    assign div_req_signed = (id_ex_alu_op == ALU_DIV) || (id_ex_alu_op == ALU_REM);
    assign div_req_remainder = (id_ex_alu_op == ALU_REM) || (id_ex_alu_op == ALU_REMU);

    // Keep the instruction in ID/EX until its result advances. An older
    // memory request must finish before sampling forwarded operands.
    assign operand_hold = REGISTER_EXECUTE_OPERANDS && id_ex_valid && !operands_prepared;
    assign prepare_operands = memory_advance && operand_hold && !redirect_pending;
    assign execute_valid = id_ex_valid && !operand_hold && !redirect_pending;
    assign multicycle_issue = memory_advance && execute_valid && !multicycle_pending;
    assign div_req_valid = multicycle_issue && id_ex_is_div;
    assign mul_req_valid = multicycle_issue && id_ex_is_mul;
    assign multicycle_resp_ready = multicycle_pending && !pipeline_stall;
    assign multicycle_result_accept = multicycle_resp_ready && (div_resp_valid || mul_resp_valid);
    assign multicycle_hold = id_ex_valid && id_ex_is_multicycle && !multicycle_result_accept;

    alu_div_iterative #(.DATA_WIDTH(DATA_WIDTH), .TAG_WIDTH(5)) u_divider (
        .clk(clk),
        .rst_n(rst_n),
        .req_valid(div_req_valid),
        .req_ready(div_req_ready),
        .req_dividend(execute_rs1_val),
        .req_divisor(execute_rs2_val),
        .req_signed(div_req_signed),
        .req_remainder(div_req_remainder),
        .req_tag(id_ex_rd),
        .resp_valid(div_resp_valid),
        .resp_ready(multicycle_resp_ready),
        .resp_result(div_resp_result),
        .resp_tag(div_resp_tag)
    );

    alu_mul_iterative #(.DATA_WIDTH(DATA_WIDTH), .TAG_WIDTH(5)) u_multiply (
        .clk(clk),
        .rst_n(rst_n),
        .req_valid(mul_req_valid),
        .req_ready(mul_req_ready),
        .req_a(execute_rs1_val),
        .req_b(execute_rs2_val),
        .req_c(execute_rd_old_val),
        .req_op(id_ex_alu_op),
        .req_tag(id_ex_rd),
        .resp_valid(mul_resp_valid),
        .resp_ready(multicycle_resp_ready),
        .resp_result(mul_resp_result),
        .resp_tag(mul_resp_tag)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            multicycle_pending <= 1'b0;
        end else if ((div_req_valid && div_req_ready) || (mul_req_valid && mul_req_ready)) begin
            multicycle_pending <= 1'b1;
        end else if (multicycle_result_accept) begin
            multicycle_pending <= 1'b0;
        end
    end

    assign branch_update_valid = memory_advance && execute_valid &&
                                 id_ex_branch && !id_ex_illegal_instr;
    assign branch_update_pc = id_ex_instr_pc;

    // A load-use dependency no longer needs a dedicated bubble. The load is
    // allowed into EX/MEM, and the dependent instruction is held there until
    // the data-side response is available for direct forwarding into EX.
    // Keep hazard_stall as the externally visible *actual* stall metric; it is
    // zero for dependencies handled by the data-response bypass.
    assign hazard_stall = 1'b0;

    // Format a load response while it is still on the data-cache interface.
    // This is the same operation used for MEM/WB writeback, but it is needed
    // one stage earlier for a dependent instruction executing behind a load.
    always_comb begin
        dmem_load_formatted = '0;
        case (ex_mem_mem_size)
            MEM_BYTE: begin
                if (ex_mem_mem_unsigned)
                    dmem_load_formatted = {{(DATA_WIDTH-8){1'b0}},
                                                 d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 8]};
                else
                    dmem_load_formatted = {{(DATA_WIDTH-8){d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) + 7]}},
                                                 d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 8]};
            end

            MEM_HALF: begin
                if (ex_mem_mem_unsigned)
                    dmem_load_formatted = {{(DATA_WIDTH-16){1'b0}},
                                                 d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 16]};
                else
                    dmem_load_formatted = {{(DATA_WIDTH-16){d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) + 15]}},
                                                 d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 16]};
            end

            MEM_WORD: begin
                dmem_load_formatted = {{(DATA_WIDTH-32){d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) + 31]}},
                                             d_rdata[(ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 32]};
            end

            default: begin
                dmem_load_formatted = '0;
            end
        endcase
    end

    always_comb begin
        ex_mem_forward_data = '0;
        case (ex_mem_wb_sel)
            WB_ALU: ex_mem_forward_data = ex_mem_alu_result;
            WB_LOAD: ex_mem_forward_data = ex_mem_load_forward_data;
            WB_PC4: ex_mem_forward_data = DATA_WIDTH'(ex_mem_instr_pc) + DATA_WIDTH'(4);
            WB_IMM: ex_mem_forward_data = ex_mem_imm_out;
            default: ex_mem_forward_data = '0;
        endcase

        // Capture the youngest already-produced value when an instruction
        // enters ID/EX. This matters when a following instruction is then
        // held behind a long data miss: the producer may leave MEM/WB before
        // the held instruction finally executes.
        decode_rs1_capture = rs1_val;
        decode_rs2_capture = rs2_val;
        decode_rd_old_capture = rd_old_val;

        if (mem_wb_valid && mem_wb_reg_write && mem_wb_rd != 5'd0) begin
            if (mem_wb_rd == instr[19:15]) decode_rs1_capture = wb_data;
            if (mem_wb_rd == instr[24:20]) decode_rs2_capture = wb_data;
            if (mem_wb_rd == instr[11:7]) decode_rd_old_capture = wb_data;
        end

        if (ex_mem_valid && ex_mem_reg_write && ex_mem_rd != 5'd0 &&
            (!ex_mem_mem_read || !dmem_wait)) begin
            if (ex_mem_rd == instr[19:15])
                decode_rs1_capture = ex_mem_mem_read ? ex_mem_load_forward_data : ex_mem_forward_data;
            if (ex_mem_rd == instr[24:20])
                decode_rs2_capture = ex_mem_mem_read ? ex_mem_load_forward_data : ex_mem_forward_data;
            if (ex_mem_rd == instr[11:7])
                decode_rd_old_capture = ex_mem_mem_read ? ex_mem_load_forward_data : ex_mem_forward_data;
        end

        forward_rs1_sel = FWD_REG;
        forward_rs2_sel = FWD_REG;
        forward_rd_old_sel = FWD_REG;

        if (id_ex_valid && ex_mem_valid && ex_mem_reg_write &&
            (ex_mem_rd != 5'd0)) begin
            if (ex_mem_mem_read) begin
                // Forward only after the current EX/MEM load response is ready.
                if (!dmem_wait) begin
                    if (ex_mem_rd == id_ex_rs1_addr)
                        forward_rs1_sel = FWD_DMEM;
                    if (ex_mem_rd == id_ex_rs2_addr)
                        forward_rs2_sel = FWD_DMEM;
                    if (ex_mem_rd == id_ex_rd)
                        forward_rd_old_sel = FWD_DMEM;
                end
            end else begin
                if (ex_mem_rd == id_ex_rs1_addr)
                    forward_rs1_sel = FWD_EXMEM;
                if (ex_mem_rd == id_ex_rs2_addr)
                    forward_rs2_sel = FWD_EXMEM;
                if (ex_mem_rd == id_ex_rd)
                    forward_rd_old_sel = FWD_EXMEM;
            end
        end

        if (id_ex_valid && mem_wb_valid && mem_wb_reg_write &&
            (mem_wb_rd != 5'd0)) begin
            if ((forward_rs1_sel == FWD_REG) && (mem_wb_rd == id_ex_rs1_addr))
                forward_rs1_sel = FWD_MEMWB;
            if ((forward_rs2_sel == FWD_REG) && (mem_wb_rd == id_ex_rs2_addr))
                forward_rs2_sel = FWD_MEMWB;
            if ((forward_rd_old_sel == FWD_REG) && (mem_wb_rd == id_ex_rd))
                forward_rd_old_sel = FWD_MEMWB;
        end

        case (forward_rs1_sel)
            FWD_EXMEM: forwarded_rs1 = ex_mem_forward_data;
            FWD_DMEM: forwarded_rs1 = ex_mem_load_forward_data;
            FWD_MEMWB: forwarded_rs1 = wb_data;
            default: forwarded_rs1 = id_ex_rs1_val;
        endcase

        case (forward_rs2_sel)
            FWD_EXMEM: forwarded_rs2 = ex_mem_forward_data;
            FWD_DMEM: forwarded_rs2 = ex_mem_load_forward_data;
            FWD_MEMWB: forwarded_rs2 = wb_data;
            default: forwarded_rs2 = id_ex_rs2_val;
        endcase

        case (forward_rd_old_sel)
            FWD_EXMEM: forwarded_rd_old = ex_mem_forward_data;
            FWD_DMEM: forwarded_rd_old = ex_mem_load_forward_data;
            FWD_MEMWB: forwarded_rd_old = wb_data;
            default: forwarded_rd_old = id_ex_rd_old_val;
        endcase
    end

    assign execute_rs1_val = REGISTER_EXECUTE_OPERANDS ? id_ex_rs1_val : forwarded_rs1;
    assign execute_rs2_val = REGISTER_EXECUTE_OPERANDS ? id_ex_rs2_val : forwarded_rs2;
    assign execute_rd_old_val = REGISTER_EXECUTE_OPERANDS ? id_ex_rd_old_val : forwarded_rd_old;

    always_ff @(posedge clk) begin
        if (!rst_n || redirect_pending || (memory_advance && !operand_hold && !multicycle_hold))
            operands_prepared <= 1'b0;
        else if (prepare_operands)
            operands_prepared <= 1'b1;
    end

    // Format store data and byte enables for the addressed memory lanes.
    always_comb begin
        d_wdata = '0;
        d_wstrb = '0;

        case (ex_mem_mem_size)
            MEM_BYTE: begin
                d_wdata[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8 +: 8]
                    = ex_mem_rs2_val[7:0];
                d_wstrb[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0]] = 1'b1;
            end

            MEM_HALF: begin
                d_wdata[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8 +: 16]
                    = ex_mem_rs2_val[15:0];
                d_wstrb[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] +: 2] = 2'b11;
            end

            MEM_WORD: begin
                d_wdata[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] * 8 +: 32]
                    = ex_mem_rs2_val[31:0];
                d_wstrb[ex_mem_alu_result[BYTE_OFFSET_BITS-1:0] +: 4] = 4'b1111;
            end

            default: begin
                d_wdata = '0;
                d_wstrb = '0;
            end
        endcase
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // ID/EX reset
            id_ex_valid              <= 1'b0;
            id_ex_rd                 <= 5'b0;
            id_ex_rs1_addr           <= 5'b0;
            id_ex_rs2_addr           <= 5'b0;
            id_ex_rs1_val            <= '0;
            id_ex_rs2_val            <= '0;
            id_ex_rd_old_val         <= '0;
            id_ex_imm_out            <= '0;
            id_ex_instr_pc           <= '0;
            id_ex_alu_op             <= ALU_ADD;
            id_ex_alu_src_imm        <= 1'b0;
            id_ex_alu_src_pc         <= 1'b0;
            id_ex_branch             <= 1'b0;
            id_ex_pred_taken         <= 1'b0;
            id_ex_jump               <= 1'b0;
            id_ex_jalr               <= 1'b0;
            id_ex_mem_read           <= 1'b0;
            id_ex_mem_write          <= 1'b0;
            id_ex_mem_to_reg_write   <= 1'b0;
            id_ex_mem_size           <= MEM_WORD;
            id_ex_mem_unsigned       <= 1'b0;
            id_ex_reg_write          <= 1'b0;
            id_ex_wb_sel             <= WB_ALU;
            id_ex_illegal_instr      <= 1'b0;

            // EX/MEM reset
            ex_mem_valid             <= 1'b0;
            ex_mem_rd                <= 5'b0;
            ex_mem_alu_result        <= '0;
            ex_mem_rs2_val           <= '0;
            ex_mem_imm_out           <= '0;
            ex_mem_instr_pc          <= '0;
            ex_mem_mem_read          <= 1'b0;
            ex_mem_mem_write         <= 1'b0;
            ex_mem_mem_to_reg_write  <= 1'b0;
            ex_mem_mem_size          <= MEM_WORD;
            ex_mem_mem_unsigned      <= 1'b0;
            ex_mem_reg_write         <= 1'b0;
            ex_mem_wb_sel            <= WB_ALU;
            ex_mem_illegal_instr     <= 1'b0;

            // MEM/WB reset
            mem_wb_valid              <= 1'b0;
            mem_wb_rd                 <= 5'b0;
            mem_wb_alu_result         <= '0;
            mem_wb_d_rdata            <= '0;
            mem_wb_imm_out            <= '0;
            mem_wb_instr_pc           <= '0;
            mem_wb_mem_to_reg_write   <= 1'b0;
            mem_wb_mem_size           <= MEM_WORD;
            mem_wb_mem_unsigned       <= 1'b0;
            mem_wb_reg_write          <= 1'b0;
            mem_wb_sel                <= WB_ALU;
            mem_wb_illegal_instr      <= 1'b0;

        end else begin
            // ID/EX: accept a decoded instruction, or insert a bubble when
            // the front end is stalled or execute redirects the fetch PC.
            if (redirect_pending) begin
                id_ex_valid <= 1'b0;
            end else if (prepare_operands) begin
                // Reuse the operand latches for the forwarding stage. The
                // store payload shares the MAC accumulator latch, freeing
                // rs2 to hold the selected immediate for address generation.
                id_ex_rs1_val <= id_ex_alu_src_pc ? DATA_WIDTH'(id_ex_instr_pc) : forwarded_rs1;
                id_ex_rs2_val <= id_ex_alu_src_imm ? id_ex_imm_out : forwarded_rs2;
                id_ex_rd_old_val <= id_ex_mem_write ? forwarded_rs2 : forwarded_rd_old;
            end else if (decode_enable) begin
                id_ex_valid <= 1'b1;
                id_ex_wb_sel <= cur_id_wb_sel;
                id_ex_reg_write <= cur_id_reg_write;
                id_ex_rd <= instr[11:7];
                id_ex_rs1_addr <= instr[19:15];
                id_ex_rs2_addr <= instr[24:20];
                id_ex_imm_out <= imm_out;
                id_ex_instr_pc <= instr_pc;
                // Decode and register writeback sample the same edge. Bypass
                // WB here so ID/EX does not capture the pre-write register value.
                id_ex_rs1_val <= decode_rs1_capture;
                id_ex_rs2_val <= decode_rs2_capture;
                id_ex_rd_old_val <= decode_rd_old_capture;
                id_ex_alu_op <= cur_id_alu_op;
                id_ex_alu_src_imm <= cur_id_alu_src_imm;
                id_ex_alu_src_pc <= cur_id_alu_src_pc;
                id_ex_branch <= cur_id_branch;
                id_ex_pred_taken <= instr_pred_taken;
                id_ex_jump <= cur_id_jump;
                id_ex_jalr <= cur_id_jalr;
                id_ex_mem_to_reg_write <= cur_id_mem_to_reg_write;
                id_ex_mem_read <= cur_id_mem_read;
                id_ex_mem_write <= cur_id_mem_write;
                id_ex_mem_size <= cur_id_mem_size;
                id_ex_mem_unsigned <= cur_id_mem_unsigned;
                id_ex_illegal_instr <= cur_id_illegal_instr;
            end else if (!pipeline_stall && !operand_hold && !multicycle_hold) begin
                // No fetched instruction this cycle: insert a bubble.
                id_ex_valid <= 1'b0;

                if (hazard_stall) begin
                    // Clear the remaining ID/EX state so a redirected or
                    // stalled instruction cannot create side effects later.
                    id_ex_rd                 <= 5'b0;
                    id_ex_rs1_addr           <= 5'b0;
                    id_ex_rs2_addr           <= 5'b0;
                    id_ex_rs1_val            <= '0;
                    id_ex_rs2_val            <= '0;
                    id_ex_rd_old_val         <= '0;
                    id_ex_imm_out            <= '0;
                    id_ex_instr_pc           <= '0;
                    id_ex_alu_op             <= ALU_ADD;
                    id_ex_alu_src_imm        <= 1'b0;
                    id_ex_alu_src_pc         <= 1'b0;
                    id_ex_branch             <= 1'b0;
                    id_ex_pred_taken         <= 1'b0;
                    id_ex_jump               <= 1'b0;
                    id_ex_jalr               <= 1'b0;
                    id_ex_mem_read           <= 1'b0;
                    id_ex_mem_write          <= 1'b0;
                    id_ex_mem_to_reg_write  <= 1'b0;
                    id_ex_mem_size           <= MEM_WORD;
                    id_ex_mem_unsigned       <= 1'b0;
                    id_ex_reg_write          <= 1'b0;
                    id_ex_wb_sel             <= WB_ALU;
                    id_ex_illegal_instr      <= 1'b0;
                end
            end

            // EX/MEM: advance only when the data-side request is not stalled.
            if (memory_advance) begin
                if (redirect_pending || operand_hold) begin
                    ex_mem_valid <= 1'b0;
                end else if (id_ex_valid && id_ex_is_multicycle) begin
                    // Older instructions drain while the multiplier or divider
                    // runs. Advance the held instruction once its result returns.
                    ex_mem_valid <= multicycle_result_accept;
                    ex_mem_wb_sel <= id_ex_wb_sel;
                    ex_mem_reg_write <= multicycle_result_accept && id_ex_reg_write;
                    ex_mem_rd <= id_ex_is_div ? div_resp_tag : mul_resp_tag;
                    ex_mem_imm_out <= id_ex_imm_out;
                    ex_mem_instr_pc <= id_ex_instr_pc;
                    ex_mem_alu_result <= multicycle_result_accept ?
                                         (id_ex_is_div ? div_resp_result : mul_resp_result) : '0;
                    ex_mem_mem_to_reg_write <= 1'b0;
                    ex_mem_mem_read <= 1'b0;
                    ex_mem_mem_write <= 1'b0;
                    ex_mem_mem_size <= id_ex_mem_size;
                    ex_mem_mem_unsigned <= id_ex_mem_unsigned;
                    ex_mem_illegal_instr <= id_ex_illegal_instr;
                    ex_mem_rs2_val <= '0;
                end else begin
                    ex_mem_valid <= id_ex_valid;
                    ex_mem_wb_sel <= id_ex_wb_sel;
                    ex_mem_reg_write <= id_ex_reg_write;
                    ex_mem_rd <= id_ex_rd;
                    ex_mem_imm_out <= id_ex_imm_out;
                    ex_mem_instr_pc <= id_ex_instr_pc;
                    ex_mem_alu_result <= alu_result;
                    ex_mem_mem_to_reg_write <= id_ex_mem_to_reg_write;
                    ex_mem_mem_read <= id_ex_mem_read;
                    ex_mem_mem_write <= id_ex_mem_write;
                    ex_mem_mem_size <= id_ex_mem_size;
                    ex_mem_mem_unsigned <= id_ex_mem_unsigned;
                    ex_mem_illegal_instr <= id_ex_illegal_instr;
                    ex_mem_rs2_val <= REGISTER_EXECUTE_OPERANDS ? id_ex_rd_old_val : execute_rs2_val;
                end
            end

            // MEM/WB: capture the memory response and writeback metadata.
            if (memory_advance) begin
                mem_wb_valid <= ex_mem_valid;
                mem_wb_sel <= ex_mem_wb_sel;
                mem_wb_reg_write <= ex_mem_reg_write;
                mem_wb_rd <= ex_mem_rd;
                mem_wb_imm_out <= ex_mem_imm_out;
                mem_wb_instr_pc <= ex_mem_instr_pc;
                mem_wb_alu_result <= ex_mem_alu_result;
                mem_wb_mem_to_reg_write <= ex_mem_mem_to_reg_write;
                mem_wb_mem_size <= ex_mem_mem_size;
                mem_wb_mem_unsigned <= ex_mem_mem_unsigned;
                mem_wb_illegal_instr <= ex_mem_illegal_instr;
                // The registered response is already aligned and extended.
                mem_wb_d_rdata <= REGISTER_DMEM_RESPONSE ? ex_mem_load_forward_data : d_rdata;
            end else begin
                // The current MEM/WB instruction retires on this edge. Do not
                // keep it valid while an older memory request is stalled.
                mem_wb_valid <= 1'b0;
            end
        end    
    end

    // ------------------------------------------------------------------------
    // Control-flow resolution
    // ------------------------------------------------------------------------
    // The instruction decoded alongside a redirect may enter ID/EX. The
    // registered redirect squashes it before execute can update any state.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            redirect_pending <= 1'b0;
        end else begin
            redirect_pending <= jump_en;
            if (jump_en) redirect_target <= jump_target;
        end
    end

    // Fetch runs independently and fills its queue while the backend stalls.
    // Decode waits so ID/EX remains stable while the backend holds it.
    assign memory_advance = rst_n && !pipeline_stall;
    assign fetch_enable = memory_advance && !operand_hold && !multicycle_hold;
    assign decode_enable = fetch_enable && instr_valid && !redirect_pending;

    always_comb begin
        // Direct conditional branches use the prediction already applied in
        // fetch. Execute redirects only when the prediction was wrong.
        // JAL/JALR remain unconditional execute-time redirects.
        jump_en = 1'b0;
        jump_target = '0;

        // A control-flow instruction resolves only when it can advance. This
        // prevents a younger branch from redirecting fetch while an older
        // memory operation is holding EX/MEM.
        if (memory_advance && execute_valid && id_ex_jump) begin
            jump_en = 1'b1;

            if (id_ex_jalr) begin
                // JALR clears bit 0 of the computed target.
                jump_target = jalr_addr;
                jump_target[0] = 1'b0;
            end else begin
                // JAL target is the instruction PC plus its J immediate.
                jump_target = ADDR_WIDTH'(id_ex_instr_pc) +
                              ADDR_WIDTH'(id_ex_imm_out);
            end
        end else if (branch_update_valid &&
                     (id_ex_pred_taken != branch_update_taken)) begin
            jump_en = 1'b1;
            if (branch_update_taken) begin
                jump_target = ADDR_WIDTH'(id_ex_instr_pc) +
                              ADDR_WIDTH'(id_ex_imm_out);
            end else begin
                jump_target = ADDR_WIDTH'(id_ex_instr_pc) + ADDR_WIDTH'(4);
            end
        end

    end

    // ------------------------------------------------------------------------
    // Load formatting and writeback selection
    // ------------------------------------------------------------------------
    always_comb begin
        load_byte = mem_wb_d_rdata[(mem_wb_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 8];
        load_half = mem_wb_d_rdata[(mem_wb_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 16];
        load_word = mem_wb_d_rdata[(mem_wb_alu_result[BYTE_OFFSET_BITS-1:0] * 8) +: 32];
        load_data_formatted = '0;

        case (mem_wb_mem_size)
            MEM_BYTE: begin
                if (mem_wb_mem_unsigned)
                    load_data_formatted = {{(DATA_WIDTH-8){1'b0}}, load_byte};
                else
                    load_data_formatted = {{(DATA_WIDTH-8){load_byte[7]}}, load_byte};
            end

            MEM_HALF: begin
                if (mem_wb_mem_unsigned)
                    load_data_formatted = {{(DATA_WIDTH-16){1'b0}}, load_half};
                else
                    load_data_formatted = {{(DATA_WIDTH-16){load_half[15]}}, load_half};
            end

            MEM_WORD: begin
                load_data_formatted = {{(DATA_WIDTH-32){load_word[31]}}, load_word};
            end

            default: begin
                load_data_formatted = '0;
            end
        endcase

        wb_data = '0;

        case (mem_wb_sel)
            WB_ALU: begin
                wb_data = mem_wb_alu_result;
            end

            WB_LOAD: begin
                wb_data = REGISTER_DMEM_RESPONSE ? mem_wb_d_rdata : load_data_formatted;
            end

            WB_PC4: begin
                wb_data = DATA_WIDTH'(mem_wb_instr_pc) + DATA_WIDTH'(4);
            end

            WB_IMM: begin
                wb_data = mem_wb_imm_out;
            end
        endcase
    end
endmodule
