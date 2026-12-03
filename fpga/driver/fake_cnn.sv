// Acts as the CNN chip on the other end of the link.
// Counts the pixels in each frame, finds the strongest press,
// and sends a 14-flit result packet back.
// The untouched glove is remembered automatically (frame 4 after start) or on grab.
// The strongest press = the pixel that dropped the most from its untouched value;
// peak_val is that pixel's real ADC value (it goes down when you press).
// If no pixel dropped by at least thresh, peak_val and peak_pos are both FF (no press).
// The 12 result words carry real data (it goes through the chip and out its UART):
//   words 0-7  4x4 pressure map, 2 areas per word: the biggest drop in each 4x4-pixel area
//              (area = {row/4, col/4}, area 0 first, high byte first)
//   word 8     {press point, its ADC value}  (FF FF = no press)
//   word 9     frame counter
//   word 10    pixels in this frame (256 = all)
//   word 11    5AA5, marks this layout

module fake_cnn (
    input  logic        clk,
    input  logic        reset,

    input  logic [15:0] rx_data,
    input  logic        rx_valid,

    output logic [15:0] tx_data,
    output logic        tx_valid,
    input  logic        tx_ready,

    output logic [7:0]  frames,
    output logic [8:0]  last_count,
    output logic [7:0]  order_errors,
    output logic [7:0]  kick_lost,
    output logic [7:0]  peak_val,     // ADC value at the most-pressed pixel
    output logic [7:0]  peak_pos,     // {row, col}
    output logic [1:0]  cnn_state,    // 0 wait, 1 length, 2 pixels, 3 sending result

    input  logic [7:0]  thresh,           // smallest drop that counts as a press
    input  logic        grab,             // pulse: remember the next frame as untouched
    input  logic [7:0]  pick,             // one pixel to watch, {row, col}
    output logic [7:0]  pick_raw  = 0,    // its ADC value
    output logic [7:0]  pick_diff = 0     // how much it is pressed compared with the untouched frame
);
    localparam IDLE  = 2'd0,
               LEN   = 2'd1,
               BODY  = 2'd2,
               REPLY = 2'd3;

    logic [1:0]  state = IDLE;
    logic [8:0]  count;
    logic [8:0]  last_pixel;
    logic [3:0]  idx;
    logic [19:0] quiet;
    logic [7:0]  max_val;      // biggest drop so far in this frame
    logic [7:0]  max_pos;
    logic [7:0]  max_raw;      // ADC value at that pixel

    // the ADC value goes down when you press, so flip it
    logic [7:0] press;
    assign press = ~rx_data[7:0];

    // the untouched frame (all 0 until grab, so then diff = press)
    logic [7:0] base [0:255];
    integer i;
    initial for (i = 0; i < 256; i = i + 1) base[i] = 8'd0;
    logic grab_wait = 0, grabbing = 0;

    logic [7:0] here, diff;
    logic [3:0] here_area;
    assign here = count[7:0];                                   // this pixel's number
    assign here_area = {here[7:6], here[3:2]};                  // {row/4, col/4}
    assign diff = (press > base[here]) ? press - base[here] : 8'd0;

    // the reply: header, length 12, then 12 data words
    logic [7:0]  area [0:15];        // biggest drop per 4x4 area, this frame
    logic [15:0] pay  [0:11];        // the 12 words being sent
    logic [15:0] frame_no = 0;
    assign tx_data  = (idx == 0) ? 16'h0004 :
                      (idx == 1) ? 16'h000C :
                                   pay[idx - 4'd2];
    assign tx_valid = (state == REPLY);
    assign cnn_state = state;

    always @(posedge clk) begin
        if (reset) begin
            state        <= IDLE;
            frames       <= 0;
            last_count   <= 0;
            order_errors <= 0;
            kick_lost    <= 0;
            peak_val     <= 0;
            peak_pos     <= 0;
            idx          <= 0;
            grab_wait    <= 0;
            grabbing     <= 0;
        end else begin
            case (state)
                IDLE: if (rx_valid && rx_data == 16'h0404) state <= LEN;

                LEN: if (rx_valid) begin
                    for (i = 0; i < 16; i = i + 1) area[i] <= 8'd0;
                    grabbing   <= grab_wait | (frames == 8'd3);
                    if (grab_wait) grab_wait <= 0;
                    count      <= 0;
                    quiet      <= 0;
                    last_pixel <= 9'h1FF;
                    max_val    <= 0;
                    max_pos    <= 0;
                    max_raw    <= 8'hFF;
                    state      <= BODY;
                end

                BODY: if (!rx_valid) begin
                    quiet <= quiet + 1'b1;
                    // KICKOFF never came, end the frame anyway.
                    // 20 ms: long enough for the chip's CPU at any clock speed
                    // (at 5 MHz it takes about 100 us per pixel)
                    if (quiet == 20'd1_000_000) begin
                        frames     <= frames + 1'b1;
                        last_count <= count;
                        kick_lost  <= kick_lost + 1'b1;
                        grabbing   <= 0;
                        frame_no   <= frame_no + 1'b1;
                        for (i = 0; i < 8; i = i + 1) pay[i] <= {area[2*i], area[2*i+1]};
                        pay[8]     <= 16'hFFFF;
                        pay[9]     <= frame_no + 1'b1;
                        pay[10]    <= {7'd0, count};
                        pay[11]    <= 16'h5AA5;
                        idx        <= 0;
                        state      <= REPLY;
                    end
                end else begin
                    quiet <= 0;
                    if (rx_data == 16'h0408) begin          // KICKOFF
                        frames     <= frames + 1'b1;
                        last_count <= count;
                        peak_val   <= (max_val >= thresh) ? max_raw : 8'hFF;
                        peak_pos   <= (max_val >= thresh) ? max_pos : 8'hFF;
                        grabbing   <= 0;
                        frame_no   <= frame_no + 1'b1;
                        for (i = 0; i < 8; i = i + 1) pay[i] <= {area[2*i], area[2*i+1]};
                        pay[8]     <= (max_val >= thresh) ? {max_pos, max_raw} : 16'hFFFF;
                        pay[9]     <= frame_no + 1'b1;
                        pay[10]    <= {7'd0, count};
                        pay[11]    <= 16'h5AA5;
                        idx        <= 0;
                        state      <= REPLY;
                    end else if (rx_data == 16'h0404) begin
                        last_count <= count;
                        state      <= LEN;
                    end else begin                          // pixel
                        count <= count + 1'b1;
                        if (last_pixel != 9'h1FF && rx_data[8:0] <= last_pixel)
                            order_errors <= order_errors + 1'b1;
                        last_pixel <= rx_data[8:0];
                        if (grabbing) base[here] <= press;
                        if (diff > max_val || count == 0) begin
                            max_val <= diff;
                            max_pos <= here;
                            max_raw <= rx_data[7:0];
                        end
                        if (diff > area[here_area]) area[here_area] <= diff;
                        if (here == pick) begin
                            pick_raw  <= rx_data[7:0];
                            pick_diff <= diff;
                        end
                    end
                end

                REPLY: if (tx_ready) begin
                    if (idx == 13) state <= IDLE;
                    else           idx   <= idx + 1'b1;
                end
            endcase
            if (grab) grab_wait <= 1;
        end
    end
endmodule
