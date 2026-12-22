module clk_gate (
    input  wire clk_in,
    input  wire en,
    output wire clk_out
);
    reg en_latched;

    always @(*) begin
        if (!clk_in)
            en_latched = en;
    end

    assign clk_out = clk_in & en_latched;
endmodule
