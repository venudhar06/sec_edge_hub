module async_fifo #(
    parameter DATA_WIDTH = 16,
    parameter ADDR_WIDTH = 4
)(
    // Write domain (10 MHz sensor clock)
    input  wire                  wr_clk,
    input  wire                  wr_rst_n,
    input  wire                  wr_en,
    input  wire [DATA_WIDTH-1:0] wr_data,
    output reg                   full,

    // Read domain (50 MHz system clock)
    input  wire                  rd_clk,
    input  wire                  rd_rst_n,
    input  wire                  rd_en,
    output wire [DATA_WIDTH-1:0] rd_data,
    output reg                   empty
);

    localparam DEPTH = (1 << ADDR_WIDTH);

    // Dual-port memory array
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Binary and Gray-code pointers
    reg  [ADDR_WIDTH:0] wbin, wgray;
    reg  [ADDR_WIDTH:0] rbin, rgray;

    wire [ADDR_WIDTH:0] wbin_next  = wbin + {{ADDR_WIDTH{1'b0}}, (wr_en && !full)};
    wire [ADDR_WIDTH:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    wire [ADDR_WIDTH:0] rbin_next  = rbin + {{ADDR_WIDTH{1'b0}}, (rd_en && !empty)};
    wire [ADDR_WIDTH:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    // Synchronized pointers across clock domains
    wire [ADDR_WIDTH:0] rgray_sync_w;
    wire [ADDR_WIDTH:0] wgray_sync_r;

    cdc_sync #(.WIDTH(ADDR_WIDTH+1)) u_sync_r2w (
        .clk   (wr_clk),
        .rst_n (wr_rst_n),
        .d_in  (rgray),
        .d_out (rgray_sync_w)
    );

    cdc_sync #(.WIDTH(ADDR_WIDTH+1)) u_sync_w2r (
        .clk   (rd_clk),
        .rst_n (rd_rst_n),
        .d_in  (wgray),
        .d_out (wgray_sync_r)
    );

    // Full and empty next-state logic
    wire full_next  = (wgray_next == {~rgray_sync_w[ADDR_WIDTH:ADDR_WIDTH-1],
                                       rgray_sync_w[ADDR_WIDTH-2:0]});
    wire empty_next = (rgray_next == wgray_sync_r);

    // Write clock domain
    always @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            wbin  <= {(ADDR_WIDTH+1){1'b0}};
            wgray <= {(ADDR_WIDTH+1){1'b0}};
            full  <= 1'b0;
        end else begin
            if (wr_en && !full) begin
                mem[wbin[ADDR_WIDTH-1:0]] <= wr_data;
            end
            wbin  <= wbin_next;
            wgray <= wgray_next;
            full  <= full_next;
        end
    end

    // Read clock domain
    always @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            rbin  <= {(ADDR_WIDTH+1){1'b0}};
            rgray <= {(ADDR_WIDTH+1){1'b0}};
            empty <= 1'b1;
        end else begin
            rbin  <= rbin_next;
            rgray <= rgray_next;
            empty <= empty_next;
        end
    end

    // Combinational read data (FWFT - First-Word Fall-Through)
    assign rd_data = mem[rbin[ADDR_WIDTH-1:0]];

endmodule
