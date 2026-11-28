`ifndef ALU_MUL_ITERATIVE_SV
`define ALU_MUL_ITERATIVE_SV
`include "cpu_pkg.sv"

module alu_mul_iterative #(
    parameter int DATA_WIDTH = 32,
    parameter int TAG_WIDTH = 5
)(
    input  logic clk,
    input  logic rst_n,
    input  logic req_valid,
    output logic req_ready,
    input  logic [DATA_WIDTH-1:0] req_a, req_b, req_c,
    input  cpu_pkg::alu_op_e req_op,
    input  logic [TAG_WIDTH-1:0] req_tag,
    output logic resp_valid,
    input  logic resp_ready,
    output logic [DATA_WIDTH-1:0] resp_result,
    output logic [TAG_WIDTH-1:0] resp_tag
);
    import cpu_pkg::*;
    localparam int COUNT_WIDTH = (DATA_WIDTH > 1) ? $clog2(DATA_WIDTH) : 1;
    typedef enum logic [2:0] {IDLE, MULTIPLY, NEGATE, FORMAT, RESPONSE} state_t;
    state_t state;
    logic [COUNT_WIDTH-1:0] bit_index;
    logic [DATA_WIDTH-1:0] product_low, accumulator;
    logic signed [DATA_WIDTH:0] product_high, multiplicand;
    logic signed [DATA_WIDTH+1:0] addend, sum;
    logic negative_b, use_high, accumulate, last_bit;

    assign req_ready = (state == IDLE);
    assign resp_valid = (state == RESPONSE);
    assign last_bit = (bit_index == COUNT_WIDTH'(DATA_WIDTH - 1));
    assign addend = product_low[0] ? $signed({multiplicand[DATA_WIDTH], multiplicand}) : '0;
    assign sum = $signed({product_high[DATA_WIDTH], product_high}) + addend;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
        end else begin
            case (state)
                IDLE: if (req_valid) begin
                    multiplicand <= $signed({((req_op == ALU_MULH || req_op == ALU_MULHSU) &&
                                              req_a[DATA_WIDTH-1]), req_a});
                    negative_b <= (req_op == ALU_MULH) && req_b[DATA_WIDTH-1];
                    use_high <= req_op inside {ALU_MULH, ALU_MULHSU, ALU_MULHU};
                    accumulate <= (req_op == ALU_MAC);
                    accumulator <= req_c;
                    resp_tag <= req_tag;
                    product_high <= '0;
                    product_low <= req_b;
                    bit_index <= '0;
                    if (DATA_WIDTH == 1 && req_op == ALU_MULH && req_b[0]) state <= NEGATE;
                    else state <= MULTIPLY;
                end
                MULTIPLY: begin
                    // Shift the combined product after consuming the low bit.
                    product_high <= sum[DATA_WIDTH+1:1];
                    product_low <= (product_low >> 1) | (DATA_WIDTH'(sum[0]) << (DATA_WIDTH - 1));
                    bit_index <= bit_index + 1'b1;
                    if (last_bit) state <= FORMAT;
                    else if (negative_b && bit_index == COUNT_WIDTH'(DATA_WIDTH - 2))
                        state <= NEGATE;
                end
                NEGATE: begin
                    // The sign bit has negative weight. Negate in its own
                    // cycle so each product step uses a single addition.
                    multiplicand <= -multiplicand;
                    state <= MULTIPLY;
                end
                FORMAT: begin
                    if (use_high) resp_result <= product_high[DATA_WIDTH-1:0];
                    else if (accumulate) resp_result <= product_low + accumulator;
                    else resp_result <= product_low;
                    state <= RESPONSE;
                end
                RESPONSE: if (resp_ready) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`endif
