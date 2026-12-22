`timescale 1ns/1ps

module tb_cdc_primitives;

    // Clocks and async reset
    reg wr_clk;   // 10 MHz (period = 100 ns)
    reg rd_clk;   // 50 MHz (period = 20 ns)
    reg arst_n;   // Active-low async reset

    // Synchronized resets
    wire wr_rst_n;
    wire rd_rst_n;

    // cdc_sync signals
    reg  cdc_d_in;
    wire cdc_d_out;

    // clk_gate signals
    reg  cg_en;
    reg  cg_test_en;
    wire gclk;

    // async_fifo signals
    localparam DATA_WIDTH = 16;
    localparam ADDR_WIDTH = 4;

    reg                   wr_en;
    reg  [DATA_WIDTH-1:0] wr_data;
    wire                  full;

    reg                   rd_en;
    wire [DATA_WIDTH-1:0] rd_data;
    wire                  empty;

    integer i;
    integer err_count;
    reg [DATA_WIDTH-1:0] expected [0:5];

    // ------------------------------------------------------------
    // Clock Generation
    // ------------------------------------------------------------
    initial wr_clk = 1'b0;
    always #50 wr_clk = ~wr_clk; // 10 MHz

    initial rd_clk = 1'b0;
    always #10 rd_clk = ~rd_clk; // 50 MHz

    // ------------------------------------------------------------
    // DUT Instantiations
    // ------------------------------------------------------------
  reset_sync u_rst_wr (
        .clk         (wr_clk),
        .async_rst_n (arst_n),
        .sync_rst_n  (wr_rst_n)
    );

    reset_sync u_rst_rd (
        .clk         (rd_clk),
        .async_rst_n (arst_n),
        .sync_rst_n  (rd_rst_n)
    );

    clk_gate u_clk_gate (
        .clk_in  (rd_clk),
        .en      (cg_en),
        .clk_out (gclk)
    );
    cdc_sync #(.WIDTH(1)) u_cdc_sync (
        .clk   (rd_clk),
        .rst_n (rd_rst_n),
        .d_in  (cdc_d_in),
        .d_out (cdc_d_out)
    );

    async_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_async_fifo (
        .wr_clk   (wr_clk),
        .wr_rst_n (wr_rst_n),
        .wr_en    (wr_en),
        .wr_data  (wr_data),
        .full     (full),
        .rd_clk   (rd_clk),
        .rd_rst_n (rd_rst_n),
        .rd_en    (rd_en),
        .rd_data  (rd_data),
        .empty    (empty)
    );

    // ------------------------------------------------------------
    // Test Stimulus
    // ------------------------------------------------------------
    initial begin
        $dumpfile("tb_cdc_primitives.vcd");
        $dumpvars(0, tb_cdc_primitives);

        // Expected FIFO test pattern
        expected[0] = 16'hA1A1;
        expected[1] = 16'hB2B2;
        expected[2] = 16'hC3C3;
        expected[3] = 16'hD4D4;
        expected[4] = 16'hE5E5;
        expected[5] = 16'hF6F6;

        // Initial values
        arst_n     = 1'b0;
        cdc_d_in   = 1'b0;
        cg_en      = 1'b0;
        cg_test_en = 1'b0;
        wr_en      = 1'b0;
        wr_data    = 16'h0000;
        rd_en      = 1'b0;
        err_count  = 0;

        // Hold reset for 250 ns, then release
        #250;
        arst_n = 1'b1;

        // Wait for both synchronized resets to deassert
        @(posedge wr_clk);
        @(posedge wr_clk);
        @(posedge wr_clk);

        // 1. Test cdc_sync toggle
        cdc_d_in = 1'b1;
        repeat (4) @(posedge rd_clk);
        if (cdc_d_out !== 1'b1) begin
            $display("[FAIL] cdc_sync did not propagate 1");
            err_count = err_count + 1;
        end else begin
            $display("[PASS] cdc_sync propagated 1 cleanly");
        end

        // 2. Test clk_gate enable/disable
        cg_en = 1'b1;
        repeat (4) @(posedge rd_clk);
        cg_en = 1'b0;
        repeat (4) @(posedge rd_clk);
        cg_test_en = 1'b1;
        repeat (4) @(posedge rd_clk);
        cg_test_en = 1'b0;

        // 3. Write 6 words into async_fifo (10 MHz domain)
        for (i = 0; i < 6; i = i + 1) begin
            @(negedge wr_clk);
            wr_en   = 1'b1;
            wr_data = expected[i];
        end
        @(negedge wr_clk);
        wr_en   = 1'b0;
        wr_data = 16'h0000;

        // Wait for write pointer to synchronize to 50 MHz read domain
        repeat (6) @(posedge rd_clk);

        // 4. Read 6 words from async_fifo (50 MHz domain) and verify
        for (i = 0; i < 6; i = i + 1) begin
            wait (!empty);
            @(negedge rd_clk);
            if (rd_data !== expected[i]) begin
                $display("[FAIL] FIFO idx %0d: got 0x%04h, expected 0x%04h", i, rd_data, expected[i]);
                err_count = err_count + 1;
            end else begin
                $display("[PASS] FIFO idx %0d: 0x%04h", i, rd_data);
            end
            rd_en = 1'b1;
            @(posedge rd_clk);
            @(negedge rd_clk);
            rd_en = 1'b0;
        end

        #100;
        if (err_count == 0) begin
            $display("=== ALL CDC PRIMITIVE CHECKS PASSED ===");
        end else begin
            $display("=== FAILED WITH %0d ERROR(S) ===", err_count);
        end
        $finish;
    end

endmodule
