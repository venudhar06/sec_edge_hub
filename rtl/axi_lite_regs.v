module axi_lite_regs #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32
) (
    input  wire                   aclk,
    input  wire                   aresetn,

    // AXI4-Lite Write Address Channel
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [ADDR_WIDTH-1:0]  s_axi_awaddr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire                   s_axi_awvalid,
    output reg                    s_axi_awready,

    // AXI4-Lite Write Data Channel
    input  wire [DATA_WIDTH-1:0]  s_axi_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [3:0]             s_axi_wstrb,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire                   s_axi_wvalid,
    output reg                    s_axi_wready,

    // AXI4-Lite Write Response Channel
    output reg  [1:0]             s_axi_bresp,
    output reg                    s_axi_bvalid,
    input  wire                   s_axi_bready,

    // AXI4-Lite Read Address Channel
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [ADDR_WIDTH-1:0]  s_axi_araddr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire                   s_axi_arvalid,
    output reg                    s_axi_arready,

    // AXI4-Lite Read Data Channel
    output reg  [DATA_WIDTH-1:0]  s_axi_rdata,
    output reg  [1:0]             s_axi_rresp,
    output reg                    s_axi_rvalid,
    input  wire                   s_axi_rready,

    // Control & Config Outputs to Hardware
    output reg                    cfg_enable,
    output reg  [15:0]            cfg_thresh,
    output reg  [15:0]            cfg_hyst,
    output reg  [127:0]           cfg_key,

    // Status & Telemetry Inputs from Hardware
    input  wire                   st_fifo_empty,
    input  wire                   st_ascon_busy,
    input  wire                   st_ascon_done,
    input  wire [63:0]            in_ct,
    input  wire [127:0]           in_tag
);
    reg        alert_ready;
    reg [63:0] ct_latched;
    reg [127:0] tag_latched;

    // Latch ciphertext/tag when ASCON finishes
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            alert_ready <= 1'b0;
            ct_latched  <= 64'd0;
            tag_latched <= 128'd0;
        end else begin
            if (st_ascon_done) begin
                alert_ready <= 1'b1;
                ct_latched  <= in_ct;
                tag_latched <= in_tag;
            end else if (s_axi_arvalid && s_axi_arready && (s_axi_araddr[7:2] == 6'h03)) begin
                // Clear sticky alert_ready when CPU reads STATUS register (0x0C)
                alert_ready <= 1'b0;
            end
        end
    end

    // --- AXI4-Lite Write Logic ---
    wire wr_en = s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bresp   <= 2'b00;
            cfg_enable    <= 1'b0;
            cfg_thresh    <= 16'h0100;
            cfg_hyst      <= 16'h0040;
            cfg_key       <= 128'h00010203_04050607_08090a0b_0c0d0e0f;
        end else begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;

            if (wr_en) begin
                s_axi_awready <= 1'b1;
                s_axi_wready  <= 1'b1;
                s_axi_bvalid  <= 1'b1;
                s_axi_bresp   <= 2'b00; // OKAY

                case (s_axi_awaddr[7:2])
                    6'h00: cfg_enable      <= s_axi_wdata[0];
                    6'h01: cfg_thresh      <= s_axi_wdata[15:0];
                    6'h02: cfg_hyst        <= s_axi_wdata[15:0];
                    6'h04: cfg_key[31:0]   <= s_axi_wdata;
                    6'h05: cfg_key[63:32]  <= s_axi_wdata;
                    6'h06: cfg_key[95:64]  <= s_axi_wdata;
                    6'h07: cfg_key[127:96] <= s_axi_wdata;
                    default: ; // Read-only or unmapped
                endcase
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // --- AXI4-Lite Read Logic ---
    wire rd_en = s_axi_arvalid && !s_axi_rvalid;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rdata   <= 32'd0;
        end else begin
            s_axi_arready <= 1'b0;

            if (rd_en) begin
                s_axi_arready <= 1'b1;
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= 2'b00; // OKAY

                case (s_axi_araddr[7:2])
                    6'h00: s_axi_rdata <= {31'd0, cfg_enable};
                    6'h01: s_axi_rdata <= {16'd0, cfg_thresh};
                    6'h02: s_axi_rdata <= {16'd0, cfg_hyst};
                    6'h03: s_axi_rdata <= {29'd0, st_fifo_empty, alert_ready, st_ascon_busy};
                    6'h04: s_axi_rdata <= cfg_key[31:0];
                    6'h05: s_axi_rdata <= cfg_key[63:32];
                    6'h06: s_axi_rdata <= cfg_key[95:64];
                    6'h07: s_axi_rdata <= cfg_key[127:96];
                    6'h08: s_axi_rdata <= ct_latched[31:0];
                    6'h09: s_axi_rdata <= ct_latched[63:32];
                    6'h0A: s_axi_rdata <= tag_latched[31:0];
                    6'h0B: s_axi_rdata <= tag_latched[63:32];
                    6'h0C: s_axi_rdata <= tag_latched[95:64];
                    6'h0D: s_axi_rdata <= tag_latched[127:96];
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end
endmodule
