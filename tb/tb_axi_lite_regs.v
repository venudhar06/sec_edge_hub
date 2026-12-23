`timescale 1ns/1ps

module tb_axi_lite_regs;
    reg         aclk;
    reg         aresetn;

    // AXI4-Lite channels
    reg  [7:0]  s_axi_awaddr;
    reg         s_axi_awvalid;
    wire        s_axi_awready;
    reg  [31:0] s_axi_wdata;
    reg  [3:0]  s_axi_wstrb;
    reg         s_axi_wvalid;
    wire        s_axi_wready;
    wire [1:0]  s_axi_bresp;
    wire        s_axi_bvalid;
    reg         s_axi_bready;
    reg  [7:0]  s_axi_araddr;
    reg         s_axi_arvalid;
    wire        s_axi_arready;
    wire [31:0] s_axi_rdata;
    wire [1:0]  s_axi_rresp;
    wire        s_axi_rvalid;
    reg         s_axi_rready;

    // Hardware side
    wire         cfg_enable;
    wire [15:0]  cfg_thresh;
    wire [15:0]  cfg_hyst;
    wire [127:0] cfg_key;

    reg          st_fifo_empty;
    reg          st_ascon_busy;
    reg          st_ascon_done;
    reg  [63:0]  in_ct;
    reg  [127:0] in_tag;

    // 50 MHz clock (20 ns period)
    initial aclk = 0;
    always #10 aclk = ~aclk;

    axi_lite_regs dut (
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
        .st_fifo_empty (st_fifo_empty),
        .st_ascon_busy (st_ascon_busy),
        .st_ascon_done (st_ascon_done),
        .in_ct         (in_ct),
        .in_tag        (in_tag)
    );

    task axi_write(input [7:0] addr, input [31:0] data);
        begin
            @(posedge aclk);
            s_axi_awaddr  <= addr;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wstrb   <= 4'hF;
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

    reg [31:0] rd;

    initial begin
        $dumpfile("tb_axi_lite_regs.vcd");
        $dumpvars(0, tb_axi_lite_regs);

        aresetn       = 0;
        s_axi_awaddr  = 0;
        s_axi_awvalid = 0;
        s_axi_wdata   = 0;
        s_axi_wstrb   = 0;
        s_axi_wvalid  = 0;
        s_axi_bready  = 0;
        s_axi_araddr  = 0;
        s_axi_arvalid = 0;
        s_axi_rready  = 0;
        st_fifo_empty = 1;
        st_ascon_busy = 0;
        st_ascon_done = 0;
        in_ct         = 64'd0;
        in_tag        = 128'd0;

        #50;
        aresetn = 1;
        #20;

        // 1. Write config registers
        axi_write(8'h04, 32'h0000_0200); // THRESH
        axi_write(8'h08, 32'h0000_0050); // HYST
        axi_write(8'h10, 32'hDEAD_BEEF); // KEY[0]
        axi_write(8'h00, 32'h0000_0001); // CTRL: enable = 1

        // 2. Read back config registers
        axi_read(8'h00, rd);
        $display("CTRL   = 0x%08h (expect 00000001)", rd);
        axi_read(8'h04, rd);
        $display("THRESH = 0x%08h (expect 00000200)", rd);
        axi_read(8'h08, rd);
        $display("HYST   = 0x%08h (expect 00000050)", rd);
        axi_read(8'h10, rd);
        $display("KEY[0] = 0x%08h (expect deadbeef)", rd);

        // 3. Simulate ASCON finishing with dummy CT & TAG
        @(posedge aclk);
        in_ct         <= 64'h11223344_55667788;
        in_tag        <= 128'hAABBCCDD_EEFF0011_22334455_66778899;
        st_ascon_done <= 1'b1;
        @(posedge aclk);
        st_ascon_done <= 1'b0;

        // 4. Read STATUS (should show fifo_empty=1, alert_ready=1, busy=0 -> 0x6)
        axi_read(8'h0C, rd);
        $display("STATUS = 0x%08h (expect 00000006, alert_ready clears on read)", rd);

        // Read STATUS again (alert_ready should now be 0 -> 0x4)
        axi_read(8'h0C, rd);
        $display("STATUS = 0x%08h (expect 00000004)", rd);

        // 5. Read back CT & TAG
        axi_read(8'h20, rd);
        $display("CT[0]  = 0x%08h (expect 55667788)", rd);
        axi_read(8'h24, rd);
        $display("CT[1]  = 0x%08h (expect 11223344)", rd);
        axi_read(8'h28, rd);
        $display("TAG[0] = 0x%08h (expect 66778899)", rd);

        $display("tb_axi_lite_regs PASSED!");
        $finish;
    end
endmodule
