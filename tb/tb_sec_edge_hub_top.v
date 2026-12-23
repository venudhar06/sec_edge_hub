`timescale 1ns/1ps

module tb_sec_edge_hub_top;
    // Fast system clock: 50 MHz (20 ns period)
    reg aclk = 0;
    always #10 aclk = ~aclk;

    // Slow sensor clock: 10 MHz (100 ns period)
    reg clk_sens = 0;
    always #50 clk_sens = ~clk_sens;

    reg aresetn = 0;

    // SPI signals
    wire spi_sclk;
    wire spi_cs_n;
    wire spi_mosi;
    reg  spi_miso = 0;

    // AXI4-Lite signals
    reg  [7:0]  s_axi_awaddr  = 0;
    reg         s_axi_awvalid = 0;
    wire        s_axi_awready;
    reg  [31:0] s_axi_wdata   = 0;
    reg  [3:0]  s_axi_wstrb   = 4'hF;
    reg         s_axi_wvalid  = 0;
    wire        s_axi_wready;
    wire [1:0]  s_axi_bresp;
    wire        s_axi_bvalid;
    reg         s_axi_bready  = 0;
    reg  [7:0]  s_axi_araddr  = 0;
    reg         s_axi_arvalid = 0;
    wire        s_axi_arready;
    wire [31:0] s_axi_rdata;
    wire [1:0]  s_axi_rresp;
    wire        s_axi_rvalid;
    reg         s_axi_rready  = 0;

    // Instantiate DUT with short SAMPLE_PERIOD for fast simulation
    sec_edge_hub_top #(
        .CLK_DIV       (4),
        .SAMPLE_PERIOD (20),
        .ADDR_WIDTH    (8),
        .DATA_WIDTH    (32)
    ) dut (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .clk_sens      (clk_sens),
        .spi_sclk      (spi_sclk),
        .spi_cs_n      (spi_cs_n),
        .spi_mosi      (spi_mosi),
        .spi_miso      (spi_miso),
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
        .s_axi_rready  (s_axi_rready)
    );

    // --- Simple SPI Mode 0 Slave Model ---
    reg [15:0] spi_samples [0:7];
    integer    sample_idx = 0;
    reg [15:0] shift_reg  = 0;

    initial begin
        spi_samples[0] = 16'h0100;
        spi_samples[1] = 16'h0100;
        spi_samples[2] = 16'h0100;
        spi_samples[3] = 16'h0100;
        spi_samples[4] = 16'h0500; // Anomaly spike!
        spi_samples[5] = 16'h0100;
        spi_samples[6] = 16'h0100;
        spi_samples[7] = 16'h0100;
    end

    always @(negedge spi_cs_n) begin
        shift_reg = spi_samples[sample_idx];
        spi_miso  = shift_reg[15];
        if (sample_idx < 7)
            sample_idx = sample_idx + 1;
    end

    always @(negedge spi_sclk) begin
        if (!spi_cs_n) begin
            shift_reg = {shift_reg[14:0], 1'b0};
            spi_miso  = shift_reg[15];
        end
    end

    // --- AXI4-Lite Write Task ---
    task axi_write(input [7:0] addr, input [31:0] data);
        begin
            @(posedge aclk);
            s_axi_awaddr  <= addr;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wvalid  <= 1'b1;
            s_axi_bready  <= 1'b1;

            wait (s_axi_awready && s_axi_wready);
            @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;

            wait (s_axi_bvalid);
            @(posedge aclk);
            s_axi_bready  <= 1'b0;
        end
    endtask

    // --- AXI4-Lite Read Task ---
    task axi_read(input [7:0] addr, output [31:0] data);
        begin
            @(posedge aclk);
            s_axi_araddr  <= addr;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= 1'b1;

            wait (s_axi_arready);
            @(posedge aclk);
            s_axi_arvalid <= 1'b0;

            wait (s_axi_rvalid);
            data = s_axi_rdata;
            @(posedge aclk);
            s_axi_rready  <= 1'b0;
        end
    endtask

    // --- Main Test Sequence ---
    reg [31:0] rdata;
    integer    polls;
    reg        got_alert;

    initial begin
        $dumpfile("tb_sec_edge_hub_top.vcd");
        $dumpvars(0, tb_sec_edge_hub_top);

        // Hold reset across both clock domains
        aresetn = 0;
        #300;
        aresetn = 1;
        #200;

        $display("[TB] Configuring AXI4-Lite registers...");
        axi_write(8'h04, 32'h0000_0200); // THRESH = 0x0200
        axi_write(8'h08, 32'h0000_0050); // HYST   = 0x0050
        axi_write(8'h10, 32'hDEAD_BEEF); // KEY[0]
        axi_write(8'h14, 32'h1234_5678); // KEY[1]
        axi_write(8'h18, 32'hCAFE_BABE); // KEY[2]
        axi_write(8'h1C, 32'h5566_7788); // KEY[3]
        axi_write(8'h00, 32'h0000_0001); // CTRL: enable = 1

        $display("[TB] Waiting for SPI anomaly -> Async FIFO -> ASCON-128...");
        got_alert = 0;
        for (polls = 0; polls < 4000 && !got_alert; polls = polls + 1) begin
            axi_read(8'h0C, rdata); // STATUS
            if (rdata[1]) begin     // alert_ready bit
                got_alert = 1;
                $display("[TB] Alert ready! STATUS = 0x%08h (poll %0d)", rdata, polls);
            end else begin
                #200;
            end
        end

        if (!got_alert) begin
            $display("[TB] ERROR: Timed out waiting for alert_ready!");
            $finish;
        end

        // Read back Ciphertext and Tag
        axi_read(8'h20, rdata); $display("[TB] CT[0]  = 0x%08h", rdata);
        axi_read(8'h24, rdata); $display("[TB] CT[1]  = 0x%08h", rdata);
        axi_read(8'h28, rdata); $display("[TB] TAG[0] = 0x%08h", rdata);
        axi_read(8'h2C, rdata); $display("[TB] TAG[1] = 0x%08h", rdata);
        axi_read(8'h30, rdata); $display("[TB] TAG[2] = 0x%08h", rdata);
        axi_read(8'h34, rdata); $display("[TB] TAG[3] = 0x%08h", rdata);

        #500;
        $display("[TB] tb_sec_edge_hub_top PASSED!");
        $finish;
    end
endmodule
