interface rv32_observation_if(input logic clk);
    logic rst_n;
    logic retire_valid, retire_valid2;
    logic [31:0] retire_pc, retire_instr, retire_rd_data;
    logic retire_rd_we;
    logic [4:0] retire_rd;
    logic retire_mem_we;
    logic [31:0] retire_mem_addr, retire_mem_data;
    logic [3:0] retire_mem_strb;
    logic retire_trap;
    logic [31:0] retire_cause, retire_tval;
    logic [31:0] retire_pc2, retire_instr2, retire_rd_data2;
    logic retire_rd_we2;
    logic [4:0] retire_rd2;
    logic retire_mem_we2;
    logic [31:0] retire_mem_addr2, retire_mem_data2;
    logic [3:0] retire_mem_strb2;
    logic retire_trap2;
    logic [31:0] retire_cause2, retire_tval2;
    logic d_read, d_write, d_waitrequest;
    logic [31:0] d_addr, d_wdata;
    logic [3:0] d_wstrb;
    logic i_read, i_waitrequest, i_redirect;
    logic [31:0] i_addr;

    // Backend wrapper populates these from OOO scheduler/ROB control. Keep
    // the event interface independent of internal array layout and capacity.
    logic [13:0] ooo_event_mask;
    int unsigned ooo_occupancy_pct, ooo_unit_kind;
    logic [31:0] ooo_event_pc;

    logic alu_sample_valid;
    logic [4:0] alu_op;
    logic [31:0] alu_lhs, alu_rhs, alu_old_rd, alu_imm, alu_pc, alu_result;
    logic alu_use_immediate, alu_use_pc;
    int unsigned alu_lhs_class, alu_rhs_class;

    clocking monitor_cb @(posedge clk);
        input rst_n;
        input retire_valid, retire_pc, retire_instr, retire_rd_we, retire_rd;
        input retire_rd_data, retire_mem_we, retire_mem_addr, retire_mem_data;
        input retire_mem_strb, retire_trap, retire_cause, retire_tval;
        input d_read, d_write, d_waitrequest, d_addr, d_wdata, d_wstrb;
        input i_read, i_waitrequest, i_addr;
        input retire_valid2, retire_pc2, retire_instr2, retire_rd_we2, retire_rd2;
        input retire_rd_data2, retire_mem_we2, retire_mem_addr2, retire_mem_data2;
        input retire_mem_strb2, retire_trap2, retire_cause2, retire_tval2;
        input ooo_event_mask, ooo_occupancy_pct, ooo_unit_kind, ooo_event_pc;
        input alu_sample_valid, alu_op, alu_lhs, alu_rhs, alu_old_rd, alu_imm, alu_pc, alu_result;
        input alu_use_immediate, alu_use_pc, alu_lhs_class, alu_rhs_class;
    endclocking
endinterface
