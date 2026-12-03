// Re-sends bytes at a fixed 115200 baud (50 MHz clock), so the ESP32 always sees the
// same speed no matter how fast the chip runs. A small FIFO absorbs bursts.

module uart_fwd (
    input  logic       clk,
    input  logic       reset,
    input  logic [7:0] in_byte,
    input  logic       in_valid,     // one pulse per byte
    output logic       tx = 1'b1
);
    localparam int BIT_CLKS = 434;   // 50 MHz / 115200

    logic [7:0] fifo [0:63];
    logic [5:0] wr = 0, rd = 0;
    logic       empty;
    assign empty = (wr == rd);
    always @(posedge clk) begin
        if (reset) wr <= 0;
        else if (in_valid && (wr + 6'd1 != rd)) begin   // drop the byte if full
            fifo[wr] <= in_byte;
            wr <= wr + 6'd1;
        end
    end

    logic [9:0]  shift = 10'h3FF;
    logic [3:0]  bits_left = 0;
    logic [15:0] cnt = 0;
    always @(posedge clk) begin
        if (reset) begin
            tx <= 1'b1; bits_left <= 0; rd <= 0; cnt <= 0;
        end else if (bits_left == 0) begin
            tx <= 1'b1;
            if (!empty) begin
                shift     <= {1'b1, fifo[rd], 1'b0};   // stop, data, start
                rd        <= rd + 6'd1;
                bits_left <= 4'd10;
                cnt       <= 0;
            end
        end else begin
            tx <= shift[0];
            if (cnt == BIT_CLKS - 1) begin
                cnt       <= 0;
                shift     <= {1'b1, shift[9:1]};
                bits_left <= bits_left - 1'b1;
            end else
                cnt <= cnt + 1'b1;
        end
    end
endmodule
