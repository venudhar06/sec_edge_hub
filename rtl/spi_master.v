module spi_master #(
    parameter CLK_DIV       = 4,     // Toggle spi_sclk every CLK_DIV cycles of clk
    parameter SAMPLE_PERIOD = 1000   // Cycles between consecutive 16-bit reads
) (
    input  wire        clk,          // 10 MHz sensor domain clock
    input  wire        rst_n,        // Synchronized active-low reset
    input  wire        enable,       // Synchronized enable from cdc_sync

    output reg         spi_sclk,     // SPI Mode 0 clock (CPOL=0, CPHA=0)
    output reg         spi_cs_n,     // Active-low chip select
    output reg         spi_mosi,     // Driven low (read-only sensor)
    input  wire        spi_miso,     // Serial data in from sensor

    output reg  [15:0] sample_data,  // Captured 16-bit sample
    output reg         sample_valid  // 1-cycle pulse when sample_data updates
);
    localparam [1:0] S_IDLE  = 2'd0,
                     S_SHIFT = 2'd1,
                     S_DONE  = 2'd2;

    reg [1:0]  state;
    reg [15:0] shift_reg;
    reg [3:0]  bit_cnt;
    reg [15:0] div_cnt;
    reg [31:0] sample_timer;

    // 2-FF synchronizer for external MISO input
    reg miso_s1, miso_s2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miso_s1 <= 1'b0;
            miso_s2 <= 1'b0;
        end else begin
            miso_s1 <= spi_miso;
            miso_s2 <= miso_s1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            spi_sclk     <= 1'b0;
            spi_cs_n     <= 1'b1;
            spi_mosi     <= 1'b0;
            sample_data  <= 16'd0;
            sample_valid <= 1'b0;
            shift_reg    <= 16'd0;
            bit_cnt      <= 4'd15;
            div_cnt      <= 16'd0;
            sample_timer <= SAMPLE_PERIOD - 1;
        end else begin
            sample_valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    spi_sclk <= 1'b0;
                    spi_cs_n <= 1'b1;
                    spi_mosi <= 1'b0;
                    div_cnt  <= 16'd0;

                    if (enable) begin
                        if (sample_timer == 32'd0) begin
                            sample_timer <= SAMPLE_PERIOD - 1;
                            spi_cs_n     <= 1'b0;
                            bit_cnt      <= 4'd15;
                            shift_reg    <= 16'd0;
                            state        <= S_SHIFT;
                        end else begin
                            sample_timer <= sample_timer - 1'b1;
                        end
                    end else begin
                        sample_timer <= SAMPLE_PERIOD - 1;
                    end
                end

                S_SHIFT: begin
                    if (div_cnt == CLK_DIV - 1) begin
                        div_cnt  <= 16'd0;
                        spi_sclk <= ~spi_sclk;

                        // Rising edge of spi_sclk: sample MISO (Mode 0)
                        if (!spi_sclk) begin
                            shift_reg <= {shift_reg[14:0], miso_s2};
                            if (bit_cnt == 4'd0) begin
                                state <= S_DONE;
                            end else begin
                                bit_cnt <= bit_cnt - 1'b1;
                            end
                        end
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end

                S_DONE: begin
                    spi_sclk     <= 1'b0;
                    spi_cs_n     <= 1'b1;
                    sample_data  <= shift_reg;
                    sample_valid <= 1'b1;
                    state        <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
