interface rv32_alu_if(input logic clk, input logic rst_n);
    logic [31:0] lhs, rhs, old_rd, pc, immediate;
    logic [4:0] alu_op;
    logic use_immediate, use_pc;
    logic [31:0] result, address_result;

    logic div_req_valid, div_req_ready, div_signed, div_remainder;
    logic [31:0] div_lhs, div_rhs;
    logic [7:0] div_req_tag, div_resp_tag;
    logic div_resp_valid, div_resp_ready;
    logic [31:0] div_result;

    clocking driver_cb @(negedge clk);
        output lhs, rhs, old_rd, pc, immediate, alu_op, use_immediate, use_pc;
        output div_req_valid, div_signed, div_remainder, div_lhs, div_rhs, div_req_tag;
        output div_resp_ready;
        input result, address_result, div_req_ready, div_resp_valid, div_resp_tag, div_result;
    endclocking
endinterface
