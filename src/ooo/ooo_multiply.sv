`ifndef OOO_MULTIPLY_SV
`define OOO_MULTIPLY_SV
`include "cpu_pkg.sv"

// One multiplier shared by all RV32M products and the custom three-source MAC.
// SPLIT_PARTIAL_PRODUCTS is an experimental timing candidate; the in-order
// core keeps it disabled until it passes functional and timing closure checks.
// The default implementation has three elastic registered stages.
module ooo_multiply #(
    parameter int TAG_WIDTH = 11,
    parameter int unsigned DATA_WIDTH = 32,
    parameter bit SPLIT_PARTIAL_PRODUCTS = 1'b0
)(
    input  logic clk,
    input  logic rst_n,
    input  logic req_valid,
    output logic req_ready,
    input  logic [DATA_WIDTH-1:0] req_a,
    input  logic [DATA_WIDTH-1:0] req_b,
    input  logic [DATA_WIDTH-1:0] req_c,
    input  cpu_pkg::alu_op_e req_op,
    input  logic [TAG_WIDTH-1:0] req_tag,
    output logic resp_valid,
    input  logic resp_ready,
    output logic [DATA_WIDTH-1:0] resp_result,
    output logic [TAG_WIDTH-1:0] resp_tag
);
    import cpu_pkg::*;
    localparam int PRODUCT_WIDTH = 2 * DATA_WIDTH;
    logic [4:0] valid;
    logic prepare_ready, product_ready, result_ready;
    logic signed [DATA_WIDTH:0] a_prepared, b_prepared;
    logic [DATA_WIDTH-1:0] accumulator_prepared, accumulator_product;
    logic [PRODUCT_WIDTH-1:0] product;
    alu_op_e op_prepared, op_product;
    logic [TAG_WIDTH-1:0] tag_prepared, tag_product;

    initial begin
        if (TAG_WIDTH < 1) $fatal(1, "ooo_multiply TAG_WIDTH must be positive");
    end

    assign req_ready = SPLIT_PARTIAL_PRODUCTS ? split_ready[0] : prepare_ready;
    assign resp_valid = valid[SPLIT_PARTIAL_PRODUCTS ? 4 : 2];

    logic [4:0] split_ready;
    localparam int CHUNK_WIDTH = (DATA_WIDTH + 2) / 3;
    logic signed [3*CHUNK_WIDTH-1:0] a_split, b_split;
    logic signed [CHUNK_WIDTH:0] a_chunk [0:2], b_chunk [0:2];
    logic [PRODUCT_WIDTH-1:0] partial_product [0:8];
    logic [PRODUCT_WIDTH-1:0] csa_sum, csa_carry;
    logic [PRODUCT_WIDTH-1:0] csa_s0, csa_c0, csa_s1, csa_c1;
    logic [PRODUCT_WIDTH-1:0] csa_s2, csa_c2, csa_s3, csa_c3;
    logic [PRODUCT_WIDTH-1:0] csa_s4, csa_c4, csa_s5, csa_c5;
    logic [PRODUCT_WIDTH-1:0] csa_s6, csa_c6;
    logic [PRODUCT_WIDTH-1:0] product_split;
    logic [PRODUCT_WIDTH-1:0] csa_sum_reg, csa_carry_reg;
    logic [DATA_WIDTH-1:0] accumulator_partial, accumulator_csa, accumulator_split;
    alu_op_e op_partial, op_csa, op_split;
    logic [TAG_WIDTH-1:0] tag_partial, tag_csa, tag_split;

    function automatic logic [PRODUCT_WIDTH-1:0] compress_sum(
        input logic [PRODUCT_WIDTH-1:0] x,
        input logic [PRODUCT_WIDTH-1:0] y,
        input logic [PRODUCT_WIDTH-1:0] z
    );
        return x ^ y ^ z;
    endfunction

    function automatic logic [PRODUCT_WIDTH-1:0] compress_carry(
        input logic [PRODUCT_WIDTH-1:0] x,
        input logic [PRODUCT_WIDTH-1:0] y,
        input logic [PRODUCT_WIDTH-1:0] z
    );
        return ((x & y) | (x & z) | (y & z)) << 1;
    endfunction

    always_comb begin
        a_split = {{(3*CHUNK_WIDTH-(DATA_WIDTH+1)){a_prepared[DATA_WIDTH]}}, a_prepared};
        b_split = {{(3*CHUNK_WIDTH-(DATA_WIDTH+1)){b_prepared[DATA_WIDTH]}}, b_prepared};
        for (int i = 0; i < 2; i++) begin
            a_chunk[i] = $signed({1'b0, a_split[i*CHUNK_WIDTH +: CHUNK_WIDTH]});
            b_chunk[i] = $signed({1'b0, b_split[i*CHUNK_WIDTH +: CHUNK_WIDTH]});
        end
        a_chunk[2] = $signed({a_split[3*CHUNK_WIDTH-1], a_split[3*CHUNK_WIDTH-1 -: CHUNK_WIDTH]});
        b_chunk[2] = $signed({b_split[3*CHUNK_WIDTH-1], b_split[3*CHUNK_WIDTH-1 -: CHUNK_WIDTH]});
    end

    always_comb begin
        csa_s0 = compress_sum(partial_product[0], partial_product[1], partial_product[2]);
        csa_c0 = compress_carry(partial_product[0], partial_product[1], partial_product[2]);
        csa_s1 = compress_sum(partial_product[3], partial_product[4], partial_product[5]);
        csa_c1 = compress_carry(partial_product[3], partial_product[4], partial_product[5]);
        csa_s2 = compress_sum(partial_product[6], partial_product[7], partial_product[8]);
        csa_c2 = compress_carry(partial_product[6], partial_product[7], partial_product[8]);
        csa_s3 = compress_sum(csa_s0, csa_c0, csa_s1);
        csa_c3 = compress_carry(csa_s0, csa_c0, csa_s1);
        csa_s4 = compress_sum(csa_c1, csa_s2, csa_c2);
        csa_c4 = compress_carry(csa_c1, csa_s2, csa_c2);
        csa_s5 = compress_sum(csa_s3, csa_c3, csa_s4);
        csa_c5 = compress_carry(csa_s3, csa_c3, csa_s4);
        csa_s6 = compress_sum(csa_c4, csa_s5, csa_c5);
        csa_c6 = compress_carry(csa_c4, csa_s5, csa_c5);
        csa_sum = csa_s6;
        csa_carry = csa_c6;
    end

    assign result_ready = !valid[2] || resp_ready;
    assign product_ready = !valid[1] || result_ready;
    assign prepare_ready = !valid[0] || product_ready;
    assign split_ready[4] = !valid[4] || resp_ready;
    assign split_ready[3] = !valid[3] || split_ready[4];
    assign split_ready[2] = !valid[2] || split_ready[3];
    assign split_ready[1] = !valid[1] || split_ready[2];
    assign split_ready[0] = !valid[0] || split_ready[1];

    generate
        if (SPLIT_PARTIAL_PRODUCTS) begin : g_split_product
            always_ff @(posedge clk) begin
                if (!rst_n) begin
                    valid <= '0;
                end else begin
                    if (split_ready[0]) begin
                        valid[0] <= req_valid;
                        if (req_valid) begin
                            a_prepared <= $signed({((req_op == ALU_MULH || req_op == ALU_MULHSU) && req_a[DATA_WIDTH-1]), req_a});
                            b_prepared <= $signed({((req_op == ALU_MULH) && req_b[DATA_WIDTH-1]), req_b});
                            accumulator_prepared <= req_c;
                            op_prepared <= req_op;
                            tag_prepared <= req_tag;
                        end
                    end
                    if (split_ready[1]) begin
                        valid[1] <= valid[0];
                        if (valid[0]) begin
                            for (int i = 0; i < 3; i++) begin
                                for (int j = 0; j < 3; j++) begin
                                    partial_product[i*3+j] <=
                                        (PRODUCT_WIDTH'($signed(a_chunk[i]) * $signed(b_chunk[j]))) << ((i+j)*CHUNK_WIDTH);
                                end
                            end
                            accumulator_partial <= accumulator_prepared;
                            op_partial <= op_prepared;
                            tag_partial <= tag_prepared;
                        end
                    end
                    if (split_ready[2]) begin
                        valid[2] <= valid[1];
                        if (valid[1]) begin
                            csa_sum_reg <= csa_sum;
                            csa_carry_reg <= csa_carry;
                            accumulator_csa <= accumulator_partial;
                            op_csa <= op_partial;
                            tag_csa <= tag_partial;
                        end
                    end
                    if (split_ready[3]) begin
                        valid[3] <= valid[2];
                        if (valid[2]) begin
                            product_split <= csa_sum_reg + csa_carry_reg;
                            accumulator_split <= accumulator_csa;
                            op_split <= op_csa;
                            tag_split <= tag_csa;
                        end
                    end
                    if (split_ready[4]) begin
                        valid[4] <= valid[3];
                        if (valid[3]) begin
                            case (op_split)
                                ALU_MULH, ALU_MULHSU, ALU_MULHU:
                                    resp_result <= product_split[PRODUCT_WIDTH-1:DATA_WIDTH];
                                ALU_MAC: resp_result <= product_split[DATA_WIDTH-1:0] + accumulator_split;
                                default: resp_result <= product_split[DATA_WIDTH-1:0];
                            endcase
                            resp_tag <= tag_split;
                        end
                    end
                end
            end
        end else begin : g_single_product
            always_ff @(posedge clk) begin
                if (!rst_n) begin
                    valid <= '0;
                end else begin
                    if (prepare_ready) begin
                        valid[0] <= req_valid;
                        if (req_valid) begin
                            a_prepared <= $signed({((req_op == ALU_MULH || req_op == ALU_MULHSU) && req_a[DATA_WIDTH-1]), req_a});
                            b_prepared <= $signed({((req_op == ALU_MULH) && req_b[DATA_WIDTH-1]), req_b});
                            accumulator_prepared <= req_c;
                            op_prepared <= req_op;
                            tag_prepared <= req_tag;
                        end
                    end
                    if (product_ready) begin
                        valid[1] <= valid[0];
                        if (valid[0]) begin
                            product <= PRODUCT_WIDTH'(a_prepared * b_prepared);
                            accumulator_product <= accumulator_prepared;
                            op_product <= op_prepared;
                            tag_product <= tag_prepared;
                        end
                    end
                    if (result_ready) begin
                        valid[2] <= valid[1];
                        if (valid[1]) begin
                            case (op_product)
                                ALU_MULH, ALU_MULHSU, ALU_MULHU:
                                    resp_result <= product[PRODUCT_WIDTH-1:DATA_WIDTH];
                                ALU_MAC: resp_result <= product[DATA_WIDTH-1:0] + accumulator_product;
                                default: resp_result <= product[DATA_WIDTH-1:0];
                            endcase
                            resp_tag <= tag_product;
                        end
                    end
                end
            end
        end
    endgenerate
endmodule
`endif
