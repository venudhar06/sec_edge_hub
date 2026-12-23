module anomaly_det #(
    parameter SAMPLE_WIDTH = 16,
    parameter FIFO_WIDTH   = 32
) (
    input  wire                    clk,           // 10 MHz sensor domain clock
    input  wire                    rst_n,         // Synchronized active-low reset
    input  wire                    enable,        // From cdc_sync

    input  wire [15:0]             thresh,        // High threshold (from AXI reg)
    input  wire [15:0]             hyst,          // Hysteresis band (from AXI reg)

    input  wire [SAMPLE_WIDTH-1:0] sample_data,   // 16-bit sample from spi_master
    input  wire                    sample_valid,  // 1-cycle pulse from spi_master

    input  wire                    fifo_full,     // From async_fifo
    output reg                     fifo_wr_en,    // Write enable pulse to async_fifo
    output reg  [FIFO_WIDTH-1:0]   fifo_wdata,    // 32-bit packed alert packet
    output reg                     anomaly_flag   // Active while in anomaly state
);
    // 4-sample moving average registers
    reg [SAMPLE_WIDTH-1:0] s0, s1, s2, s3;
    reg [15:0] seq_cnt;

    /* verilator lint_off UNUSEDSIGNAL */
    wire [17:0] sum = {2'b00, s0} + {2'b00, s1} + {2'b00, s2} + {2'b00, s3};
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] avg = sum[17:2];  // Divide by 4 (shift right 2)

    // Absolute difference: |x - avg|
    wire [15:0] delta = (sample_data >= avg) ? (sample_data - avg) : (avg - sample_data);

    // Hysteresis clear threshold (prevent underflow)
    wire [15:0] clr_thresh = (thresh > hyst) ? (thresh - hyst) : 16'd0;

    // Next hysteresis flag
    wire next_flag = anomaly_flag ? (delta > clr_thresh) : (delta > thresh);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s0           <= 16'd0;
            s1           <= 16'd0;
            s2           <= 16'd0;
            s3           <= 16'd0;
            seq_cnt      <= 16'd0;
            anomaly_flag <= 1'b0;
            fifo_wr_en   <= 1'b0;
            fifo_wdata   <= {FIFO_WIDTH{1'b0}};
        end else begin
            fifo_wr_en <= 1'b0;

            if (enable && sample_valid) begin
                // Update hysteresis flag
                anomaly_flag <= next_flag;

                // Push to async FIFO on RISING edge of anomaly_flag only
                if (next_flag && !anomaly_flag && !fifo_full) begin
                    fifo_wr_en <= 1'b1;
                    fifo_wdata <= {seq_cnt, sample_data}; // [31:16] seq ID, [15:0] raw sample
                    seq_cnt    <= seq_cnt + 1'b1;
                end

                // Update 4-sample shift register (moving average window)
                s3 <= s2;
                s2 <= s1;
                s1 <= s0;
                s0 <= sample_data;
            end
        end
    end
endmodule
