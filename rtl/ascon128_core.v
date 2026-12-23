module ascon128_core (
    input  wire         clk,       // Fast system clock (gated when idle)
    input  wire         rst_n,     // Active-low reset
    input  wire         start,     // 1-cycle pulse to begin encryption
    input  wire [127:0] key,       // 128-bit secret key
    input  wire [127:0] nonce,     // 128-bit nonce
    input  wire [63:0]  pt_in,     // 64-bit plaintext block (e.g., padded 32-bit alert)

    output reg  [63:0]  ct_out,    // 64-bit ciphertext output
    output reg  [127:0] tag_out,   // 128-bit authentication tag
    output reg          done,      // 1-cycle pulse when ct_out and tag_out are valid
    output wire         busy       // High while core is processing
);
    // ASCON-128 Initialization Vector: k=128, r=64, a=12, b=6
    localparam [63:0] ASCON_IV = 64'h80400c0600000000;

    // FSM states
    localparam [1:0] S_IDLE  = 2'd0,
                     S_INIT  = 2'd1,
                     S_FINAL = 2'd2,
                     S_DONE  = 2'd3;

    reg [1:0]  state;
    reg [3:0]  round_cnt;
    reg [63:0] x0, x1, x2, x3, x4;

    assign busy = (state != S_IDLE);

    // 64-bit right rotate helper
    function [63:0] rotr64;
        input [63:0] val;
        input [5:0]  sh;
        begin
            rotr64 = (val >> sh) | (val << (64 - sh));
        end
    endfunction

    // Round constant lookup for 12-round permutation (rounds 0..11)
    reg [7:0] rc;
    always @(*) begin
        case (round_cnt)
            4'd0:  rc = 8'hf0;
            4'd1:  rc = 8'he1;
            4'd2:  rc = 8'hd2;
            4'd3:  rc = 8'hc3;
            4'd4:  rc = 8'hb4;
            4'd5:  rc = 8'ha5;
            4'd6:  rc = 8'h96;
            4'd7:  rc = 8'h87;
            4'd8:  rc = 8'h78;
            4'd9:  rc = 8'h69;
            4'd10: rc = 8'h5a;
            4'd11: rc = 8'h4b;
            default: rc = 8'h00;
        endcase
    end

    // --- Single ASCON Permutation Round (Combinational) ---
    // 1. Add constant (p_C)
    wire [63:0] c0 = x0;
    wire [63:0] c1 = x1;
    wire [63:0] c2 = x2 ^ {56'd0, rc};
    wire [63:0] c3 = x3;
    wire [63:0] c4 = x4;

    // 2. Substitution layer (p_S) - standard ASCON 5-bit S-box
    wire [63:0] s0_a = c0 ^ c4;
    wire [63:0] s1_a = c1;
    wire [63:0] s2_a = c2 ^ c1;
    wire [63:0] s3_a = c3;
    wire [63:0] s4_a = c4 ^ c3;

    wire [63:0] t0 = (~s0_a) & s1_a;
    wire [63:0] t1 = (~s1_a) & s2_a;
    wire [63:0] t2 = (~s2_a) & s3_a;
    wire [63:0] t3 = (~s3_a) & s4_a;
    wire [63:0] t4 = (~s4_a) & s0_a;

    wire [63:0] s0_b = s0_a ^ t1;
    wire [63:0] s1_b = s1_a ^ t2;
    wire [63:0] s2_b = s2_a ^ t3;
    wire [63:0] s3_b = s3_a ^ t4;
    wire [63:0] s4_b = s4_a ^ t0;

    wire [63:0] p0 = s0_b ^ s4_b;
    wire [63:0] p1 = s1_b ^ s0_b;
    wire [63:0] p2 = ~s2_b;
    wire [63:0] p3 = s3_b ^ s2_b;
    wire [63:0] p4 = s4_b;

    // 3. Linear diffusion layer (p_L)
    wire [63:0] nx0 = p0 ^ rotr64(p0, 6'd19) ^ rotr64(p0, 6'd28);
    wire [63:0] nx1 = p1 ^ rotr64(p1, 6'd61) ^ rotr64(p1, 6'd39);
    wire [63:0] nx2 = p2 ^ rotr64(p2, 6'd1)  ^ rotr64(p2, 6'd6);
    wire [63:0] nx3 = p3 ^ rotr64(p3, 6'd10) ^ rotr64(p3, 6'd17);
    wire [63:0] nx4 = p4 ^ rotr64(p4, 6'd7)  ^ rotr64(p4, 6'd41);

    // --- Main Sequential FSM ---
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            round_cnt <= 4'd0;
            x0        <= 64'd0;
            x1        <= 64'd0;
            x2        <= 64'd0;
            x3        <= 64'd0;
            x4        <= 64'd0;
            ct_out    <= 64'd0;
            tag_out   <= 128'd0;
            done      <= 1'b0;
        end else begin
            done <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (start) begin
                        x0        <= ASCON_IV;
                        x1        <= key[127:64];
                        x2        <= key[63:0];
                        x3        <= nonce[127:64];
                        x4        <= nonce[63:0];
                        round_cnt <= 4'd0;
                        state     <= S_INIT;
                    end
                end

                S_INIT: begin
                    if (round_cnt == 4'd11) begin
                        // End of p^12 initialization: absorb key, domain sep, encrypt pt_in
                        x0        <= nx0 ^ pt_in;
                        x1        <= nx1 ^ key[127:64];
                        x2        <= nx2 ^ key[63:0];
                        x3        <= nx3 ^ key[127:64];
                        x4        <= nx4 ^ key[63:0] ^ 64'h1;
                        ct_out    <= nx0 ^ pt_in;
                        round_cnt <= 4'd0;
                        state     <= S_FINAL;
                    end else begin
                        x0        <= nx0;
                        x1        <= nx1;
                        x2        <= nx2;
                        x3        <= nx3;
                        x4        <= nx4;
                        round_cnt <= round_cnt + 1'b1;
                    end
                end

                S_FINAL: begin
                    if (round_cnt == 4'd11) begin
                        tag_out <= {(nx3 ^ key[127:64]), (nx4 ^ key[63:0])};
                        done    <= 1'b1;
                        state   <= S_DONE;
                    end else begin
                        x0        <= nx0;
                        x1        <= nx1;
                        x2        <= nx2;
                        x3        <= nx3;
                        x4        <= nx4;
                        round_cnt <= round_cnt + 1'b1;
                    end
                end

                S_DONE: begin
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
