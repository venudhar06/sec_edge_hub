module sec_edge_hub_top #(
    parameter CLK_DIV       = 4,
    parameter SAMPLE_PERIOD = 1000,
    parameter ADDR_WIDTH    = 8,
    parameter DATA_WIDTH    = 32
) (
    // Fast system domain (AXI + ASCON)
    input  wire                  aclk,
    input  wire                  aresetn,

    // Slow always-on sensor domain (SPI + Anomaly Detector)
    input  wire                  clk_sens,

    // External SPI Mode 0 interface
    output wire                  spi_sclk,
    output wire                  spi_cs_n,
    output wire                  spi_mosi,
    input  wire                  spi_miso,

    // AXI4-Lite Slave Interface
    input  wire [ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire                  s_axi_awvalid,
    output wire                  s_axi_awready,
    input  wire [DATA_WIDTH-1:0] s_axi_wdata,
    input  wire [3:0]            s_axi_wstrb,
    input  wire                  s_axi_wvalid,
    output wire                  s_axi_wready,
    output wire [1:0]            s_axi_bresp,
    output wire                  s_axi_bvalid,
    input  wire                  s_axi_bready,
    input  wire [ADDR_WIDTH-1:0] s_axi_araddr,
    input  wire                  s_axi_arvalid,
    output wire                  s_axi_arready,
    output wire [DATA_WIDTH-1:0] s_axi_rdata,
    output wire [1:0]            s_axi_rresp,
    output wire                  s_axi_rvalid,
    input  wire                  s_axi_rready
);
    // --- Sensor Domain Reset & Control Sync ---
    wire rst_sens_n;
   reset_sync u_rst_sens (
        .clk         (clk_sens),
        .async_rst_n (aresetn),
        .sync_rst_n  (rst_sens_n)
    );

    wire         cfg_enable;
    wire [15:0]  cfg_thresh;
    wire [15:0]  cfg_hyst;
    wire [127:0] cfg_key;

    wire enable_sens;
    cdc_sync u_en_sync (
        .clk       (clk_sens),
        .rst_n     (rst_sens_n),
        .d_in      (cfg_enable),
        .d_out     (enable_sens)
    );

    // --- Slow Domain: SPI Master -> Anomaly Detector ---
    wire [15:0] sample_data;
    wire        sample_valid;
    wire        fifo_full;
    wire        fifo_wr_en;
    wire [31:0] fifo_wdata;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        anomaly_flag;
    /* verilator lint_on UNUSEDSIGNAL */

    spi_master #(
        .CLK_DIV       (CLK_DIV),
        .SAMPLE_PERIOD (SAMPLE_PERIOD)
    ) u_spi (
        .clk          (clk_sens),
        .rst_n        (rst_sens_n),
        .enable       (enable_sens),
        .spi_sclk     (spi_sclk),
        .spi_cs_n     (spi_cs_n),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .sample_data  (sample_data),
        .sample_valid (sample_valid)
    );

    anomaly_det u_det (
        .clk          (clk_sens),
        .rst_n        (rst_sens_n),
        .enable       (enable_sens),
        .thresh       (cfg_thresh),
        .hyst         (cfg_hyst),
        .sample_data  (sample_data),
        .sample_valid (sample_valid),
        .fifo_full    (fifo_full),
        .fifo_wr_en   (fifo_wr_en),
        .fifo_wdata   (fifo_wdata),
        .anomaly_flag (anomaly_flag)
    );

    // --- Clock-Domain Crossing: Async FIFO ---
    wire        fifo_empty;
    wire        fifo_rd_en;
    wire [31:0] fifo_rdata;

   async_fifo #(
        .DATA_WIDTH (32),
        .ADDR_WIDTH (4)
    ) u_fifo (
        .wr_clk   (clk_sens),
        .wr_rst_n (rst_sens_n),
        .wr_en    (fifo_wr_en),
        .wr_data  (fifo_wdata),
        .full     (fifo_full),
        .rd_clk   (aclk),
        .rd_rst_n (aresetn),
        .rd_en    (fifo_rd_en),
        .rd_data  (fifo_rdata),
        .empty    (fifo_empty)
    );

    // --- Fast Domain: Pop Controller & Auto-Increment Nonce ---
    reg          ascon_start;
    reg  [127:0] nonce_cnt;
    reg  [63:0]  pt_reg;
    wire         ascon_busy;
    wire         ascon_done;
    wire [63:0]  ct_out;
    wire [127:0] tag_out;

    assign fifo_rd_en = !fifo_empty && !ascon_busy && !ascon_start;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            ascon_start <= 1'b0;
            nonce_cnt   <= 128'd1;
            pt_reg      <= 64'd0;
        end else begin
            ascon_start <= 1'b0;
            if (fifo_rd_en) begin
                pt_reg      <= {32'd0, fifo_rdata};
                ascon_start <= 1'b1;
                nonce_cnt   <= nonce_cnt + 1'b1;
            end
        end
    end

    // --- Low-Power Clock Gate for ASCON-128 ---
    wire clk_ascon;
    wire ascon_cg_en = !fifo_empty || ascon_busy || ascon_start || ascon_done;

    clk_gate u_cg_ascon (
        .clk_in  (aclk),
        .en      (ascon_cg_en),
        .clk_out (clk_ascon)
    );

    ascon128_core u_ascon (
        .clk     (clk_ascon),
        .rst_n   (aresetn),
        .start   (ascon_start),
        .key     (cfg_key),
        .nonce   (nonce_cnt),
        .pt_in   (pt_reg),
        .ct_out  (ct_out),
        .tag_out (tag_out),
        .done    (ascon_done),
        .busy    (ascon_busy)
    );

    // --- AXI4-Lite Register Slave ---
    axi_lite_regs #(
        .ADDR_WIDTH (ADDR_WIDTH),
        .DATA_WIDTH (DATA_WIDTH)
    ) u_axi (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axi_awaddr  (s_axi_awaddr),
        .s_axi_awvalid (s_axi_awvalid),
        .s_axi_awready (s_axi_awready),
        .s_axi_wdata   (s_axi_wdata),
        .s_axi_wstrb   (s_axi_wstrb),
        .s_axi_wvalid  (s_axi_wvalid),
        .s_axi_wready  (s_axi_wready),
        .s_axi_bresp   (s_axi_bresp),
        .s_axi_bvalid  (s_axi_bvalid),
        .s_axi_bready  (s_axi_bready),
        .s_axi_araddr  (s_axi_araddr),
        .s_axi_arvalid (s_axi_arvalid),
        .s_axi_arready (s_axi_arready),
        .s_axi_rdata   (s_axi_rdata),
        .s_axi_rresp   (s_axi_rresp),
        .s_axi_rvalid  (s_axi_rvalid),
        .s_axi_rready  (s_axi_rready),
        .cfg_enable    (cfg_enable),
        .cfg_thresh    (cfg_thresh),
        .cfg_hyst      (cfg_hyst),
        .cfg_key       (cfg_key),
        .st_fifo_empty (fifo_empty),
        .st_ascon_busy (ascon_busy),
        .st_ascon_done (ascon_done),
        .in_ct         (ct_out),
        .in_tag        (tag_out)
    );
endmodule
