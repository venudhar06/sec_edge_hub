`timescale 1ns/1ps

module tb_sec_edge_pipeline;
    reg clk;
    reg rst_n;
    reg enable;

    // SPI signals
    wire        spi_sclk;
    wire        spi_cs_n;
    wire        spi_mosi;
    reg         spi_miso;
    wire [15:0] sample_data;
    wire        sample_valid;

    // Anomaly detector signals
    wire        fifo_wr_en;
    wire [31:0] fifo_wdata;
    wire        anomaly_flag;

    // ASCON-128 signals
    reg          ascon_start;
    reg  [127:0] key;
    reg  [127:0] nonce;
    reg  [63:0]  pt_in;
    wire [63:0]  ct_out;
    wire [127:0] tag_out;
    wire         ascon_done;
    wire         ascon_busy;

    // 10 MHz clock (100 ns period)
    initial clk = 0;
    always #50 clk = ~clk;

    // Instantiate spi_master (fast sim parameters)
    spi_master #(
        .CLK_DIV(4),
        .SAMPLE_PERIOD(20)
    ) u_spi (
        .clk          (clk),
        .rst_n        (rst_n),
        .enable       (enable),
        .spi_sclk     (spi_sclk),
        .spi_cs_n     (spi_cs_n),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .sample_data  (sample_data),
        .sample_valid (sample_valid)
    );

    // Instantiate anomaly_det
    anomaly_det u_det (
        .clk          (clk),
        .rst_n        (rst_n),
        .enable       (enable),
        .thresh       (16'h0100), // Trigger if |x - avg| > 256
        .hyst         (16'h0040), // Clear if |x - avg| <= 192
        .sample_data  (sample_data),
        .sample_valid (sample_valid),
        .fifo_full    (1'b0),
        .fifo_wr_en   (fifo_wr_en),
        .fifo_wdata   (fifo_wdata),
        .anomaly_flag (anomaly_flag)
    );

    // Instantiate ascon128_core
    ascon128_core u_ascon (
        .clk     (clk),
        .rst_n   (rst_n),
        .start   (ascon_start),
        .key     (key),
        .nonce   (nonce),
        .pt_in   (pt_in),
        .ct_out  (ct_out),
        .tag_out (tag_out),
        .done    (ascon_done),
        .busy    (ascon_busy)
    );

    // Task to drive one 16-bit SPI Mode 0 sample from the "sensor"
    task send_spi_sample(input [15:0] val);
        integer i;
        begin
            wait (spi_cs_n == 1'b0);
            for (i = 15; i >= 0; i = i - 1) begin
                spi_miso = val[i];
                @(posedge spi_sclk);
                @(negedge spi_sclk or posedge spi_cs_n);
            end
            wait (spi_cs_n == 1'b1);
        end
    endtask

    // Trigger ASCON whenever anomaly_det pushes to FIFO
    always @(posedge clk) begin
        ascon_start <= 1'b0;
        if (fifo_wr_en && !ascon_busy) begin
            $display("[T=%0t] ANOMALY ALERT! FIFO packet = 0x%08h (seq=%0d, sample=0x%04h)",
                     $time, fifo_wdata, fifo_wdata[31:16], fifo_wdata[15:0]);
            pt_in       <= {32'd0, fifo_wdata};
            ascon_start <= 1'b1;
        end
        if (ascon_done) begin
            $display("[T=%0t] ASCON DONE! CT=0x%016h TAG=0x%032h",
                     $time, ct_out, tag_out);
        end
    end

    initial begin
        $dumpfile("tb_sec_edge_pipeline.vcd");
        $dumpvars(0, tb_sec_edge_pipeline);

        rst_n       = 0;
        enable      = 0;
        spi_miso    = 0;
        ascon_start = 0;
        key         = 128'h00010203_04050607_08090a0b_0c0d0e0f;
        nonce       = 128'h00112233_44556677_8899aabb_ccddeeff;
        pt_in       = 64'd0;

        #300;
        rst_n  = 1;
        enable = 1;

        // 4 baseline readings (should NOT trigger anomaly)
        send_spi_sample(16'h0010);
        send_spi_sample(16'h0012);
        send_spi_sample(16'h0011);
        send_spi_sample(16'h0010);

        // 1 big spike (SHOULD trigger anomaly + ASCON encryption)
        send_spi_sample(16'h0500);

        // Wait for ASCON to finish
        wait (ascon_done == 1'b1);
        #500;

        $display("[T=%0t] Pipeline smoke test PASSED!", $time);
        $finish;
    end
endmodule