// Test driver: everything around the chip.
// Makes the clock and reset, sends the firmware over UART, acts as the CNN chip,
// and shows status on the LEDs and HEX.
//
// SW0 up = reset, SW1 up = send firmware, KEY0 = restart, KEY1 = remember the untouched glove
// While SW0 is up: KEY3/KEY2 = faster/slower PLL chip clock, HEX shows the chip clock (MHz x 10)
// SW5-4 = what to send: 00 full firmware, 01 empty program, 10 HI program
// Normal: HEX5-4 = fps, HEX3-2 = ADC value at the strongest press, HEX1-0 = its row and column
//         (HEX3-0 dark = no press; SW3 up = only count bigger presses)
// Test (SW5-4 not 00): HEX5-4 = bytes received, HEX3-2 = the byte before, HEX1-0 = last byte

module driver_top #(
    parameter FW_FILE    = "firmware.hex",
    parameter HELLO_FILE = "hello.hex"
)(
    input  logic       CLOCK_50,
    input  logic [3:0] KEY,
    input  logic [9:0] SW,
    output logic [9:0] LEDR,
    output logic [6:0] HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,

    // chip pins (named like the chip pads)
    output logic [7:0] dn_data,     // PAD 0-7
    output logic       dn_clk,      // PAD 8
    output logic       dn_valid,    // PAD 9
    input  logic       dn_token,    // PAD 10
    output logic       scan_en,     // PAD 11, must be 0
    output logic       token_clk,   // PAD 12
    input  logic       spi_sclk,    // PAD 13
    input  logic       up_valid,    // PAD 14
    input  logic       up_clk,      // PAD 15
    input  logic [7:0] up_data,     // PAD 16-23
    output logic       uart_rx,     // PAD 24
    output logic       spi_miso,    // PAD 25
    input  logic       spi_cs_n,    // PAD 26
    input  logic       uart_tx,     // PAD 27
    input  logic       i2c_scl,     // PAD 28
    input  logic       i2c_sda,     // PAD 29
    input  logic [3:0] mux_row,     // PAD 36-39
    input  logic [3:0] mux_col,     // PAD 40-43
    output logic       core_clk,    // PAD 44
    output logic       hard_reset,  // PAD 45, real chip: 0 = reset (SW8 up: 1 = reset, the FPGA chip copy)
    output logic       scan_in,     // PAD 46
    input  logic       scan_out,    // PAD 47

    output logic       esp_tx       // JP2 15: the chip's UART bytes again, at 115200, to the ESP32 (GPIO16)
);

    logic clk;
    assign clk = CLOCK_50;

    logic [1:0] key_s = 2'b11;
    logic [1:0] sw_s  = 2'b00;
    logic [1:0] sw1_s = 2'b00;
    logic [1:0] test = 2'b00;
    always @(posedge clk) begin
        key_s <= {key_s[0], KEY[0]};
        sw_s  <= {sw_s[0],  SW[0]};
        sw1_s <= {sw1_s[0], SW[1]};
    end
    logic restart, freeze;
    assign restart = ~key_s[1] | sw_s[1];
    assign freeze  = 1'b0;


    // once SW1 goes up, keep sending until the next reset
    logic fw_go = 1'b0;
    always @(posedge clk) begin
        if (restart)       fw_go <= 1'b0;
        else if (sw1_s[1]) fw_go <= 1'b1;
    end

    // SW5-4 can change until the firmware starts sending
    always @(posedge clk) if (!fw_go) test <= SW[5:4];

    // SW7-6 = chip clock: 00 50 MHz, 01 25 MHz, 10 5 MHz, 11 500 kHz
    // only read while SW0 is up (chip in reset), so the clock never changes while it runs
    logic [1:0] speed = 2'b00;
    always @(posedge clk) if (restart) speed <= SW[7:6];

    // faster clocks from a PLL, picked with KEY3 (faster) / KEY2 (slower) while SW0 is up:
    // fast = 0 uses SW7-6; 1..9 = 60, 66.7, 75, 80, 85.7, 92.3, 100, 109.1, 120 MHz
    logic [3:0] fast = 4'd0;
    logic [8:0] pll_clk;
    logic       pll_locked;
    chip_pll u_pll (.refclk(CLOCK_50), .outclk(pll_clk), .locked(pll_locked));

    logic [5:0]  half;       // 50 MHz clocks in half a chip clock
    logic [15:0] bit_clks;   // 50 MHz clocks in one UART bit (the chip uses 434 of its clocks)
    always_comb begin
        case (speed)
            2'b00:   begin half = 6'd1;  bit_clks = 16'd434;   end
            2'b01:   begin half = 6'd1;  bit_clks = 16'd868;   end
            2'b10:   begin half = 6'd5;  bit_clks = 16'd4340;  end
            default: begin half = 6'd50; bit_clks = 16'd43400; end
        endcase
        // PLL clocks: 434 chip clocks per bit = 434 * 50 / f clocks here (rounded)
        case (fast)
            4'd1: bit_clks = 16'd362;   // 60 MHz
            4'd2: bit_clks = 16'd326;   // 66.7
            4'd3: bit_clks = 16'd289;   // 75
            4'd4: bit_clks = 16'd271;   // 80
            4'd5: bit_clks = 16'd253;   // 85.7
            4'd6: bit_clks = 16'd235;   // 92.3
            4'd7: bit_clks = 16'd217;   // 100
            4'd8: bit_clks = 16'd199;   // 109.1
            4'd9: bit_clks = 16'd181;   // 120
            default: ;
        endcase
    end

    // slow clock: flips every 'half' clocks; tick = one pulse per chip clock
    logic [5:0] div_cnt = 6'd0;
    logic       slow_clk = 1'b0;
    logic       flip, tick;
    assign flip = (div_cnt >= half - 6'd1);
    always @(posedge clk) begin
        if (flip) begin div_cnt <= 6'd0; slow_clk <= ~slow_clk; end
        else      div_cnt <= div_cnt + 1'b1;
    end
    assign tick = (speed == 2'b00) | (fast != 4'd0) | (flip & ~slow_clk);

    // The real chip resets when hard_reset is LOW (found on the bench).
    // SW8 up = the old way (HIGH = reset), for the FPGA copy of the chip. Read while SW0 is up.
    logic reset_high = 1'b0;
    always @(posedge clk) if (restart) reset_high <= SW[8];

    logic chip_reset;   // 1 = hold the chip in reset
    assign hard_reset = reset_high ? chip_reset : ~chip_reset;

    logic tx_token_reset, tx_io_reset, rx_io_reset, core_reset, startup_done;
    reset_seq u_rst (
        .clk(clk), .tick(tick), .restart(restart),
        .hard_reset(chip_reset), .tx_token_reset(tx_token_reset),
        .tx_io_reset(tx_io_reset), .rx_io_reset(rx_io_reset),
        .core_reset(core_reset), .done(startup_done)
    );

    // link to the chip
    logic [15:0] tx_data, rx_data;
    logic        tx_valid, tx_ready, rx_valid;

    bsg_link_ddr_upstream #(.width_p(16), .channel_width_p(8), .num_channels_p(1), .lg_fifo_depth_p(6)) u_tx (
        .core_clk_i(clk), .core_link_reset_i(core_reset),
        .core_data_i(tx_data), .core_valid_i(tx_valid), .core_ready_o(tx_ready),
        .io_clk_i(clk), .io_link_reset_i(tx_io_reset), .async_token_reset_i(tx_token_reset),
        .io_clk_r_o(dn_clk), .io_data_r_o(dn_data), .io_valid_r_o(dn_valid),
        .token_clk_i(dn_token)
    );

    logic rx_io_reset_sync;
    bsg_sync_sync #(.width_p(1)) u_rx_rst_sync (
        .oclk_i(up_clk), .iclk_data_i(rx_io_reset), .oclk_data_o(rx_io_reset_sync)
    );

    bsg_link_ddr_downstream #(.width_p(16), .channel_width_p(8), .num_channels_p(1), .lg_fifo_depth_p(6)) u_rx (
        .core_clk_i(clk), .core_link_reset_i(core_reset), .io_link_reset_i(rx_io_reset_sync),
        .core_data_o(rx_data), .core_valid_o(rx_valid), .core_yumi_i(rx_valid),
        .io_clk_i(up_clk), .io_data_i(up_data), .io_valid_i(up_valid),
        .core_token_r_o(token_clk)
    );

    logic [7:0] frames, order_errors, kick_lost;
    logic [8:0] last_count;
    logic [1:0] cnn_state;

    // KEY1 = remember the untouched glove, KEY2 = next row, KEY3 = next column (SW2 view)
    logic [2:0] k1_s = 3'b111, k2_s = 3'b111, k3_s = 3'b111;
    always @(posedge clk) begin
        k1_s <= {k1_s[1:0], KEY[1]};
        k2_s <= {k2_s[1:0], KEY[2]};
        k3_s <= {k3_s[1:0], KEY[3]};
    end
    logic grab;
    assign grab = k1_s[2] & ~k1_s[1];       // just pressed
    logic [3:0] pick_row = 0, pick_col = 0;
    always @(posedge clk) begin
        if (!restart && k2_s[2] & ~k2_s[1]) pick_row <= pick_row + 1'b1;
        if (!restart && k3_s[2] & ~k3_s[1]) pick_col <= pick_col + 1'b1;
    end
    // while SW0 is up, KEY3 / KEY2 pick a faster / slower PLL clock
    always @(posedge clk) begin
        if (restart && (k3_s[2] & ~k3_s[1]) && fast != 4'd9) fast <= fast + 1'b1;
        if (restart && (k2_s[2] & ~k2_s[1]) && fast != 4'd0) fast <= fast - 1'b1;
    end
    logic [7:0] pick_raw, pick_diff;
    logic [7:0] peak_val, peak_pos;
    fake_cnn u_cnn (
        .clk(clk), .reset(core_reset),
        .rx_data(rx_data), .rx_valid(rx_valid),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_ready(tx_ready),
        .frames(frames), .last_count(last_count), .order_errors(order_errors),
        .kick_lost(kick_lost), .peak_val(peak_val), .peak_pos(peak_pos),
        .cnn_state(cnn_state),
        .thresh(SW[3] ? 8'd24 : 8'd10),
        .grab(grab), .pick({pick_row, pick_col}), .pick_raw(pick_raw), .pick_diff(pick_diff)
    );

    logic fw_loaded, ack_seen, boot_ok;
    logic [7:0] packets, rx_count, rx_last, rx_prev;
    logic       rx_strobe;
    uart_host #(.FW_FILE(FW_FILE), .HELLO_FILE(HELLO_FILE)) u_host (
        .clk(clk), .reset(restart), .start(startup_done & fw_go), .sel(test), .bit_clks(bit_clks),
        .tx(uart_rx), .rx(uart_tx),
        .loaded(fw_loaded), .ack_seen(ack_seen), .boot_ok(boot_ok), .packets(packets),
        .rx_count(rx_count), .rx_last(rx_last), .rx_prev(rx_prev), .rx_strobe(rx_strobe)
    );

    // copy of everything the chip sends, at a fixed 115200 baud, for the ESP32 Bluetooth bridge
    uart_fwd u_fwd (.clk(clk), .reset(restart), .in_byte(rx_last), .in_valid(rx_strobe), .tx(esp_tx));

    // the chip's I2C write at boot (we only listen to the pins)
    logic i2c_seen;
    logic [3:0] i2c_count;
    i2c_monitor u_i2c (
        .clk(clk), .reset(restart), .scl(i2c_scl), .sda(i2c_sda), .ok(i2c_seen), .count(i2c_count)
    );

    // only used on the two-board setup
    fake_adc u_adc (
        .clk(clk), .sclk(spi_sclk), .cs_n(spi_cs_n),
        .row(mux_row), .col(mux_col), .miso(spi_miso)
    );

    logic fast_clk;
    assign fast_clk = (fast == 4'd0) ? 1'b0 : pll_clk[fast - 4'd1];
    assign core_clk = (fast != 4'd0)    ? fast_clk :
                      (speed == 2'b00)  ? clk : slow_clk;
    assign scan_en  = 1'b0;
    assign scan_in  = 1'b0;

    logic [7:0] show_fps;
    logic [7:0] show_peak, show_pos;
    logic any_frame, any_short, any_kick, any_packet;
    status u_status (
        .clk(clk), .reset(restart), .freeze(freeze),
        .frames(frames), .last_count(last_count), .order_errors(order_errors),
        .kick_lost(kick_lost), .packets(packets),
        .peak_val(peak_val), .peak_pos(peak_pos),
        .show_fps(show_fps), .show_peak(show_peak), .show_pos(show_pos),
        .any_frame(any_frame), .any_short(any_short), .any_kick(any_kick),
        .any_packet(any_packet)
    );

    logic [24:0] blink = 0;
    always @(posedge clk) blink <= blink + 1'b1;

    // keep a LED on for a moment after each event so you can see it
    logic [1:0]  utx_s = 2'b11;
    logic [22:0] t_rx = 0, t_tx = 0, t_uart = 0;
    always @(posedge clk) begin
        utx_s  <= {utx_s[0], uart_tx};
        t_rx   <= rx_valid              ? 23'h7FFFFF : (t_rx   != 0 ? t_rx   - 1'b1 : 23'd0);
        t_tx   <= (tx_valid & tx_ready) ? 23'h7FFFFF : (t_tx   != 0 ? t_tx   - 1'b1 : 23'd0);
        t_uart <= !utx_s[1]             ? 23'h7FFFFF : (t_uart != 0 ? t_uart - 1'b1 : 23'd0);
    end

    // same order as the chip's LEDs
    assign LEDR[0] = startup_done & ~restart;   // running
    assign LEDR[1] = blink[24];                 // clock
    assign LEDR[2] = fw_loaded;                 // firmware sent
    assign LEDR[3] = boot_ok;                   // BOOT OK
    assign LEDR[4] = i2c_seen;                  // I2C write seen
    assign LEDR[5] = any_frame & ~any_short;    // all 256 pixels
    assign LEDR[6] = (t_rx   != 0);             // frame in
    assign LEDR[7] = (t_tx   != 0);             // result out
    assign LEDR[8] = (t_uart != 0);             // UART in
    assign LEDR[9] = any_packet;                // result packet

    // test modes show what the chip sent back instead
    // SW9 up = debug numbers, updated about 3 times a second:
    //   HEX5-4 frames the FPGA got, HEX3-2 result packets the chip sent,
    //   HEX1 chip I2C writes seen (1 = normal, 2+ = the chip reset itself), HEX0 frames cut short
    logic [23:0] dbg = 0;
    always @(posedge clk)
        if (blink[23:0] == 0) dbg <= {frames, packets, i2c_count, kick_lost[3:0]};

    // SW2 up = watch one pixel: HEX5-4 the pixel {row, col}, HEX3-2 its ADC value,
    //   HEX1-0 how much it is pressed compared with the untouched glove (KEY1)
    logic [23:0] pix = 0;
    always @(posedge clk)
        if (blink[23:0] == 0) pix <= {pick_row, pick_col, pick_raw, pick_diff};

    // normal view (SW9, SW2 down, full firmware): HEX5-4 frames per second,
    //   HEX3-2 ADC value at the most-pressed point (drops when you press), HEX1-0 that point {row, col}
    // SW0 up = speed view: HEX5 PLL step (0 = SW7-6), HEX4 PLL locked (1 = ok), HEX3-0 chip clock in MHz x 10
    logic [15:0] mhz10;
    always_comb begin
        case (fast)
            4'd1: mhz10 = 16'h0600;  4'd2: mhz10 = 16'h0667;  4'd3: mhz10 = 16'h0750;
            4'd4: mhz10 = 16'h0800;  4'd5: mhz10 = 16'h0857;  4'd6: mhz10 = 16'h0923;
            4'd7: mhz10 = 16'h1000;  4'd8: mhz10 = 16'h1091;  4'd9: mhz10 = 16'h1200;
            default: case (SW[7:6])
                2'b00: mhz10 = 16'h0500;  2'b01: mhz10 = 16'h0250;
                2'b10: mhz10 = 16'h0050;  default: mhz10 = 16'h0005;
            endcase
        endcase
    end

    logic [23:0] hex;
    assign hex = SW[9]          ? dbg :
                 restart        ? {fast, 3'b000, pll_locked, mhz10} :
                 SW[2]          ? pix :
                 (test == 2'b00) ? {show_fps, show_peak, show_pos} : {rx_count, rx_prev, rx_last};

    // no press: turn HEX3-0 off in the normal view
    logic no_press;
    assign no_press = !SW[9] && !SW[2] && !restart && (test == 2'b00) && ({show_peak, show_pos} == 16'hFFFF);

    logic [6:0] s0, s1, s2, s3;
    hex7seg h0 (.d(hex[3:0]),   .seg(s0));
    hex7seg h1 (.d(hex[7:4]),   .seg(s1));
    hex7seg h2 (.d(hex[11:8]),  .seg(s2));
    hex7seg h3 (.d(hex[15:12]), .seg(s3));
    assign HEX0 = no_press ? 7'h7F : s0;
    assign HEX1 = no_press ? 7'h7F : s1;
    assign HEX2 = no_press ? 7'h7F : s2;
    assign HEX3 = no_press ? 7'h7F : s3;
    hex7seg h4 (.d(hex[19:16]), .seg(HEX4));
    hex7seg h5 (.d(hex[23:20]), .seg(HEX5));

endmodule
