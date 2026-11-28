// Single-request radix-2 divider for the in-order execute stage.
module alu_div_iterative #(
    parameter int unsigned DATA_WIDTH = 32,
    parameter int unsigned TAG_WIDTH = 5
)(
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    req_valid,
    output logic                    req_ready,
    input  logic [DATA_WIDTH-1:0]   req_dividend,
    input  logic [DATA_WIDTH-1:0]   req_divisor,
    input  logic                    req_signed,
    input  logic                    req_remainder,
    input  logic [TAG_WIDTH-1:0]    req_tag,
    output logic                    resp_valid,
    input  logic                    resp_ready,
    output logic [DATA_WIDTH-1:0]   resp_result,
    output logic [TAG_WIDTH-1:0]    resp_tag
);
    localparam int COUNT_WIDTH = $clog2(DATA_WIDTH);

    typedef enum logic [1:0] {IDLE, DIVIDE, RESPOND} state_t;
    state_t state;
    logic [DATA_WIDTH-1:0] quotient, remainder, divisor;
    logic [COUNT_WIDTH-1:0] steps_left;
    logic [TAG_WIDTH-1:0] tag;
    logic select_remainder, negate_result;
    logic dividend_negative, divisor_negative;
    logic [DATA_WIDTH:0] trial_remainder, difference;
    logic subtract_fits;
    logic [DATA_WIDTH-1:0] magnitude;

    initial begin
        if (DATA_WIDTH < 2)
            $fatal(1, "alu_div_iterative DATA_WIDTH must be at least 2");
        if (TAG_WIDTH < 1)
            $fatal(1, "alu_div_iterative TAG_WIDTH must be positive");
    end

    assign req_ready = state == IDLE;
    assign resp_valid = state == RESPOND;
    assign resp_tag = resp_valid ? tag : '0;
    assign dividend_negative = req_signed && req_dividend[DATA_WIDTH-1];
    assign divisor_negative = req_signed && req_divisor[DATA_WIDTH-1];

    // The partial remainder is smaller than the divisor. After shifting and
    // subtracting, the extra bit therefore tells us whether the trial borrowed.
    assign trial_remainder = {remainder, quotient[DATA_WIDTH-1]};
    assign difference = trial_remainder - {1'b0, divisor};
    assign subtract_fits = !difference[DATA_WIDTH];

    assign magnitude = select_remainder ? remainder : quotient;
    assign resp_result = resp_valid ? (negate_result ? -magnitude : magnitude) : '0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
        end else begin
            case (state)
                IDLE: if (req_valid) begin
                    tag <= req_tag;
                    if (req_divisor == '0) begin
                        quotient <= req_remainder ? req_dividend : '1;
                        select_remainder <= 1'b0;
                        negate_result <= 1'b0;
                        state <= RESPOND;
                    end else begin
                        quotient <= dividend_negative ? -req_dividend : req_dividend;
                        remainder <= '0;
                        divisor <= divisor_negative ? -req_divisor : req_divisor;
                        select_remainder <= req_remainder;
                        // The unsigned magnitude of signed MIN fits in DATA_WIDTH,
                        // so MIN / -1 returns MIN and MIN % -1 returns zero.
                        negate_result <= req_remainder ? dividend_negative :
                                         dividend_negative ^ divisor_negative;
                        steps_left <= COUNT_WIDTH'(DATA_WIDTH - 1);
                        state <= DIVIDE;
                    end
                end
                DIVIDE: begin
                    quotient <= {quotient[DATA_WIDTH-2:0], subtract_fits};
                    remainder <= subtract_fits ? difference[DATA_WIDTH-1:0] :
                                                 trial_remainder[DATA_WIDTH-1:0];
                    steps_left <= steps_left - 1'b1;
                    if (steps_left == '0)
                        state <= RESPOND;
                end
                RESPOND: if (resp_ready)
                    state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
