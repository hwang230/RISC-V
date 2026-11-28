`timescale 1ns/1ps
module rv32_uvm_tb;
    import uvm_pkg::*;
    import rv32_uvm_pkg::*;

    parameter int ROB_ENTRIES = 32;
    parameter int PHYS_REGS = 64;
    parameter int INT_ENTRIES = 8;
    parameter int MUL_ENTRIES = 4;
    parameter int DIV_ENTRIES = 2;
    parameter int MEM_ENTRIES = 4;
    parameter int L1_LATENCY = 1;
    parameter int L2_LATENCY = 5;
    parameter int DRAM_LATENCY = 80;
    parameter bit REGISTER_DMEM_RESPONSE = 1'b0;

    logic clk = 1'b0;
    always #5 clk = ~clk;
    rv32_observation_if obs(clk);
    rv32_alu_if alu_vif(clk, obs.rst_n);
    string image_path;
    int i;

`ifdef UVM_OOO
    ooo_core #(
        .ROB_ENTRIES(ROB_ENTRIES), .PHYS_REGS(PHYS_REGS),
        .INT_ENTRIES(INT_ENTRIES), .MUL_ENTRIES(MUL_ENTRIES),
        .DIV_ENTRIES(DIV_ENTRIES), .MEM_ENTRIES(MEM_ENTRIES),
        .L1_LATENCY(L1_LATENCY), .L2_LATENCY(L2_LATENCY), .DRAM_LATENCY(DRAM_LATENCY)
    ) dut (
        .clk(clk), .rst_n(obs.rst_n),
        .retire_valid(obs.retire_valid), .retire_pc(obs.retire_pc),
        .retire_instr(obs.retire_instr), .retire_rd_we(obs.retire_rd_we),
        .retire_rd(obs.retire_rd), .retire_rd_data(obs.retire_rd_data),
        .retire_mem_we(obs.retire_mem_we), .retire_mem_addr(obs.retire_mem_addr),
        .retire_mem_data(obs.retire_mem_data), .retire_mem_strb(obs.retire_mem_strb),
        .retire_trap(obs.retire_trap), .retire_cause(obs.retire_cause),
        .retire_tval(obs.retire_tval), .retire_valid2(obs.retire_valid2),
        .retire_pc2(obs.retire_pc2), .retire_instr2(obs.retire_instr2),
        .retire_rd_we2(obs.retire_rd_we2), .retire_rd2(obs.retire_rd2),
        .retire_rd_data2(obs.retire_rd_data2), .retire_mem_we2(obs.retire_mem_we2),
        .retire_mem_addr2(obs.retire_mem_addr2), .retire_mem_data2(obs.retire_mem_data2),
        .retire_mem_strb2(obs.retire_mem_strb2), .retire_trap2(obs.retire_trap2),
        .retire_cause2(obs.retire_cause2), .retire_tval2(obs.retire_tval2)
    );

    always_comb begin
        bit head_completed, younger_completed;
        head_completed = 0;
        younger_completed = 0;
        obs.ooo_event_mask = '0;
        obs.ooo_unit_kind = dut.issue_fire ? int'(dut.issue_unit) : int'(dut.decoded_unit);
        obs.ooo_event_pc = dut.issue_fire ? dut.selected.pc : dut.instr_pc;
        obs.ooo_occupancy_pct = (100 * int'(dut.rob_count)) / ROB_ENTRIES;
        if (dut.dispatch_fire && !dut.dispatch_fire2) obs.ooo_event_mask[OOO_EVT_DISPATCH_1] = 1;
        if (dut.dispatch_fire2) obs.ooo_event_mask[OOO_EVT_DISPATCH_2] = 1;
        if (dut.issue_fire && !dut.issue_fire2) obs.ooo_event_mask[OOO_EVT_ISSUE_1] = 1;
        if (dut.issue_fire2) obs.ooo_event_mask[OOO_EVT_ISSUE_2] = 1;
        if (dut.retire_valid && !dut.retire_valid2) obs.ooo_event_mask[OOO_EVT_RETIRE_1] = 1;
        if (dut.retire_valid2) obs.ooo_event_mask[OOO_EVT_RETIRE_2] = 1;
        if (int'(dut.rob_count) >= ((ROB_ENTRIES*3)/4) && int'(dut.rob_count) < ROB_ENTRIES)
            obs.ooo_event_mask[OOO_EVT_ROB_NEAR_FULL] = 1;
        if (int'(dut.rob_count) == ROB_ENTRIES) obs.ooo_event_mask[OOO_EVT_ROB_FULL] = 1;
        if (dut.instr_valid && !dut.dispatch_fire && dut.dispatch_slot < 0)
            obs.ooo_event_mask[OOO_EVT_IQ_BACKPRESSURE] = 1;
        if (dut.instr_valid && dut.dispatch_writes && !dut.free_found)
            obs.ooo_event_mask[OOO_EVT_PHYS_REG_PRESSURE] = 1;
        // A younger accepted completion overtakes an unfinished ROB head
        // only when the head is also absent from this cycle's completions.
        if (dut.rob_count != 0 && dut.rob[dut.rob_head].valid &&
            !dut.rob[dut.rob_head].done) begin
            for (int unit_id = 0; unit_id < 4; unit_id++) begin
                if (dut.completion_accept[unit_id]) begin
                    if (dut.completion[unit_id].rob_tag == dut.rob_head)
                        head_completed = 1;
                    else
                        younger_completed = 1;
                end
            end
            obs.ooo_event_mask[OOO_EVT_OUT_OF_ORDER_COMPLETE] =
                younger_completed && !head_completed;
        end
        if (dut.recover_event) obs.ooo_event_mask[OOO_EVT_BRANCH_RECOVERY] = 1;
        if (dut.retire_trap) obs.ooo_event_mask[OOO_EVT_EXCEPTION_RECOVERY] = 1;
        if (dut.dispatch_fire && dut.decoded_serial) obs.ooo_event_mask[OOO_EVT_CSR_SERIALIZE] = 1;

        obs.alu_sample_valid = |dut.unit_issue_valid;
        obs.alu_op = dut.unit_instruction[0].op;
        obs.alu_lhs = dut.alu_a;
        obs.alu_rhs = dut.alu_b;
        obs.alu_old_rd = dut.unit_operand3[0];
        obs.alu_imm = dut.unit_instruction[0].imm;
        obs.alu_pc = dut.unit_instruction[0].pc;
        obs.alu_result = dut.alu_value;
        obs.alu_use_immediate = dut.unit_instruction[0].src_imm;
        obs.alu_use_pc = dut.unit_instruction[0].src_pc;
        obs.alu_lhs_class = operand_class(obs.alu_lhs, obs.alu_rhs);
        obs.alu_rhs_class = operand_class(obs.alu_rhs, obs.alu_lhs);
        if (dut.unit_issue_valid[1]) begin
            obs.alu_op = dut.unit_instruction[1].op;
            obs.alu_lhs = dut.unit_operand1[1]; obs.alu_rhs = dut.unit_operand2[1];
            obs.alu_old_rd = dut.unit_operand3[1]; obs.alu_pc = dut.unit_instruction[1].pc;
            obs.alu_imm = dut.unit_instruction[1].imm; obs.alu_result = dut.mul_data;
            obs.alu_use_immediate = dut.unit_instruction[1].src_imm;
            obs.alu_use_pc = dut.unit_instruction[1].src_pc;
            obs.alu_lhs_class = operand_class(obs.alu_lhs, obs.alu_rhs);
            obs.alu_rhs_class = operand_class(obs.alu_rhs, obs.alu_lhs);
        end else if (dut.unit_issue_valid[2]) begin
            obs.alu_op = dut.unit_instruction[2].op;
            obs.alu_lhs = dut.unit_operand1[2]; obs.alu_rhs = dut.unit_operand2[2];
            obs.alu_old_rd = dut.unit_operand3[2]; obs.alu_pc = dut.unit_instruction[2].pc;
            obs.alu_imm = dut.unit_instruction[2].imm; obs.alu_result = dut.div_data;
            obs.alu_use_immediate = dut.unit_instruction[2].src_imm;
            obs.alu_use_pc = dut.unit_instruction[2].src_pc;
            obs.alu_lhs_class = operand_class(obs.alu_lhs, obs.alu_rhs);
            obs.alu_rhs_class = operand_class(obs.alu_rhs, obs.alu_lhs);
        end else if (dut.unit_issue_valid[3]) begin
            obs.alu_op = dut.unit_instruction[3].op;
            obs.alu_lhs = dut.unit_operand1[3]; obs.alu_rhs = dut.unit_instruction[3].imm;
            obs.alu_old_rd = dut.unit_operand3[3]; obs.alu_pc = dut.unit_instruction[3].pc;
            obs.alu_imm = dut.unit_instruction[3].imm;
            obs.alu_result = dut.effective_address;
            obs.alu_use_immediate = 1; obs.alu_use_pc = 0;
            obs.alu_lhs_class = operand_class(obs.alu_lhs, obs.alu_rhs);
            obs.alu_rhs_class = operand_class(obs.alu_rhs, obs.alu_lhs);
        end
    end

    function automatic int unsigned operand_class(input logic [31:0] value, input logic [31:0] other);
        if (value == 0) return OPERAND_ZERO;
        if (value == 1) return OPERAND_ONE;
        if (value == 32'h8000_0000) return OPERAND_SIGNED_MIN;
        if (value == 32'h7fff_ffff) return OPERAND_SIGNED_MAX;
        if (value == '1) return OPERAND_ALL_ONES;
        if (value == other) return OPERAND_EQUAL;
        return OPERAND_RANDOM;
    endfunction
`else
    core #(.L1_LATENCY(L1_LATENCY), .L2_LATENCY(L2_LATENCY), .DRAM_LATENCY(DRAM_LATENCY),
           .REGISTER_DMEM_RESPONSE(REGISTER_DMEM_RESPONSE)) dut (
        .clk(clk), .rst_n(obs.rst_n),
        .retire_valid(obs.retire_valid), .retire_pc(obs.retire_pc),
        .retire_instr(obs.retire_instr), .retire_rd_we(obs.retire_rd_we),
        .retire_rd(obs.retire_rd), .retire_rd_data(obs.retire_rd_data),
        .retire_mem_we(obs.retire_mem_we), .retire_mem_addr(obs.retire_mem_addr),
        .retire_mem_data(obs.retire_mem_data), .retire_mem_strb(obs.retire_mem_strb),
        .retire_trap(obs.retire_trap), .retire_cause(obs.retire_cause),
        .retire_tval(obs.retire_tval)
    );
    assign obs.retire_valid2 = 0;
    assign obs.retire_pc2 = 0; assign obs.retire_instr2 = 0;
    assign obs.retire_rd_we2 = 0; assign obs.retire_rd2 = 0; assign obs.retire_rd_data2 = 0;
    assign obs.retire_mem_we2 = 0; assign obs.retire_mem_addr2 = 0; assign obs.retire_mem_data2 = 0;
    assign obs.retire_mem_strb2 = 0; assign obs.retire_trap2 = 0;
    assign obs.retire_cause2 = 0; assign obs.retire_tval2 = 0;
    assign obs.ooo_event_mask = '0; assign obs.ooo_occupancy_pct = 0;
    assign obs.ooo_unit_kind = 0; assign obs.ooo_event_pc = 0;
    assign obs.alu_sample_valid = dut.memory_advance && dut.execute_valid;
    assign obs.alu_op = dut.id_ex_alu_op;
    assign obs.alu_lhs = dut.execute_rs1_val;
    assign obs.alu_rhs = dut.execute_rs2_val;
    assign obs.alu_old_rd = dut.execute_rd_old_val;
    assign obs.alu_imm = dut.id_ex_imm_out;
    assign obs.alu_pc = dut.id_ex_instr_pc;
    assign obs.alu_result = dut.alu_result;
    assign obs.alu_use_immediate = dut.id_ex_alu_src_imm;
    assign obs.alu_use_pc = dut.id_ex_alu_src_pc;
    assign obs.alu_lhs_class = operand_class(obs.alu_lhs, obs.alu_rhs);
    assign obs.alu_rhs_class = operand_class(obs.alu_rhs, obs.alu_lhs);

    function automatic int unsigned operand_class(input logic [31:0] value, input logic [31:0] other);
        if (value == 0) return OPERAND_ZERO;
        if (value == 1) return OPERAND_ONE;
        if (value == 32'h8000_0000) return OPERAND_SIGNED_MIN;
        if (value == 32'h7fff_ffff) return OPERAND_SIGNED_MAX;
        if (value == '1) return OPERAND_ALL_ONES;
        if (value == other) return OPERAND_EQUAL;
        return OPERAND_RANDOM;
    endfunction
`endif

    assign obs.d_read = dut.d_read;
    assign obs.d_write = dut.d_write;
    assign obs.d_waitrequest = dut.d_waitrequest;
    assign obs.d_addr = dut.d_addr;
    assign obs.d_wdata = dut.d_wdata;
    assign obs.d_wstrb = dut.d_wstrb;
    assign obs.i_read = dut.i_read;
    assign obs.i_waitrequest = dut.i_waitrequest;
    assign obs.i_addr = dut.i_addr;
`ifdef UVM_OOO
    assign obs.i_redirect = dut.jump_en;
`else
    assign obs.i_redirect = dut.redirect_pending;
`endif

    // State encodings follow the corresponding RTL state_t declarations.
    covergroup memory_fsm_cg @(posedge clk);
        option.per_instance = 1;
        l1i_state: coverpoint dut.u_memory_system.l1i.state iff (obs.rst_n) {
            bins states[] = {[0:3]};
        }
        l1d_state: coverpoint dut.u_memory_system.l1d.state iff (obs.rst_n) {
            bins states[] = {[0:7]};
        }
        l2_state: coverpoint dut.u_memory_system.l2.state iff (obs.rst_n) {
            bins states[] = {[0:7]};
        }
        dram_state: coverpoint dut.u_memory_system.dram.state iff (obs.rst_n) {
            bins states[] = {[0:4]};
        }
    endgroup
    memory_fsm_cg memory_fsm_cov = new();

    rv32_retire_assertions assertions(obs);
    cp_core_pc_immediate: cover property (@(posedge clk) disable iff (!obs.rst_n)
        obs.alu_sample_valid && obs.alu_use_pc && obs.alu_use_immediate);

    alu #(.DATA_WIDTH(32), .ADDR_WIDTH(32)) standalone_alu (
        .rs1_val(alu_vif.lhs), .rs2_val(alu_vif.rhs),
        .rd_old_val(alu_vif.old_rd), .pc_val(alu_vif.pc),
        .imm_val(alu_vif.immediate),
        .cur_id_alu_op(cpu_pkg::alu_op_e'(alu_vif.alu_op)),
        .cur_id_alu_src_imm(alu_vif.use_immediate),
        .cur_id_alu_src_pc(alu_vif.use_pc),
        .alu_result(alu_vif.result), .alu_addr(alu_vif.address_result),
        .arithmetic_addr(), .branch_taken()
    );

    alu_div #(.DATA_WIDTH(32), .TAG_WIDTH(8)) standalone_divider (
        .clk(clk), .rst_n(obs.rst_n),
        .req_valid(alu_vif.div_req_valid), .req_ready(alu_vif.div_req_ready),
        .req_dividend(alu_vif.div_lhs), .req_divisor(alu_vif.div_rhs),
        .req_signed(alu_vif.div_signed), .req_remainder(alu_vif.div_remainder),
        .req_tag(alu_vif.div_req_tag), .resp_valid(alu_vif.div_resp_valid),
        .resp_ready(alu_vif.div_resp_ready), .resp_result(alu_vif.div_result),
        .resp_tag(alu_vif.div_resp_tag)
    );

    initial begin
        obs.rst_n = 0;
        if (!$value$plusargs("image=%s", image_path)) $fatal(1, "missing +image=<program.hex>");
        for (i=0; i<262144; i++) dut.u_memory_system.dram.memory[i] = 0;
        $readmemh(image_path, dut.u_memory_system.dram.memory);
        uvm_config_db#(virtual rv32_observation_if)::set(null, "uvm_test_top.env.agent.monitor", "vif", obs);
        uvm_config_db#(virtual rv32_alu_if)::set(null, "uvm_test_top.env.alu_agent.driver", "alu_vif", alu_vif);
`ifdef UVM_OOO
        uvm_config_db#(rv32_backend_e)::set(null, "uvm_test_top.env.agent.monitor", "backend", BACKEND_OOO);
`else
        uvm_config_db#(rv32_backend_e)::set(null, "uvm_test_top.env.agent.monitor", "backend", BACKEND_INORDER);
`endif
        run_test("rv32_core_test");
        $finish;
    end

    initial begin
        repeat (3) @(negedge clk);
        obs.rst_n = 1;
    end

    initial begin
        #200000000;
        $fatal(1, "UVM verification timed out");
    end
endmodule
