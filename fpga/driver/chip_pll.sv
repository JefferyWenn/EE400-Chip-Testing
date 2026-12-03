// Fast chip clocks from one PLL (VCO 1200 MHz):
// outclk[0..8] = 60, 66.7, 75, 80, 85.7, 92.3, 100, 109.1, 120 MHz.
// In simulation (VCS) a simple model makes the same clocks.

module chip_pll (
    input  logic       refclk,      // 50 MHz
    output logic [8:0] outclk,
    output logic       locked
);
`ifdef VCS
    // half periods in ns: 1200 MHz / divider
    localparam int DIV [0:8] = '{20, 18, 16, 15, 14, 13, 12, 11, 10};
    initial outclk = '0;
    genvar i;
    for (i = 0; i < 9; i = i + 1) begin : g
        always #(DIV[i] * 0.4166667) outclk[i] = ~outclk[i];
    end
    initial begin locked = 1'b0; #1000 locked = 1'b1; end
`else
    altera_pll #(
        .fractional_vco_multiplier ("false"),
        .reference_clock_frequency ("50.0 MHz"),
        .operation_mode            ("direct"),
        .number_of_clocks          (9),
        .output_clock_frequency0   ("60.000000 MHz"),  .phase_shift0 ("0 ps"), .duty_cycle0 (50),
        .output_clock_frequency1   ("66.666666 MHz"),  .phase_shift1 ("0 ps"), .duty_cycle1 (50),
        .output_clock_frequency2   ("75.000000 MHz"),  .phase_shift2 ("0 ps"), .duty_cycle2 (50),
        .output_clock_frequency3   ("80.000000 MHz"),  .phase_shift3 ("0 ps"), .duty_cycle3 (50),
        .output_clock_frequency4   ("85.714285 MHz"),  .phase_shift4 ("0 ps"), .duty_cycle4 (50),
        .output_clock_frequency5   ("92.307692 MHz"),  .phase_shift5 ("0 ps"), .duty_cycle5 (50),
        .output_clock_frequency6   ("100.000000 MHz"), .phase_shift6 ("0 ps"), .duty_cycle6 (50),
        .output_clock_frequency7   ("109.090909 MHz"), .phase_shift7 ("0 ps"), .duty_cycle7 (50),
        .output_clock_frequency8   ("120.000000 MHz"), .phase_shift8 ("0 ps"), .duty_cycle8 (50),
        .pll_type                  ("General"),
        .pll_subtype               ("General")
    ) u_pll (
        .rst      (1'b0),
        .refclk   (refclk),
        .outclk   (outclk),
        .locked   (locked),
        .fboutclk (),
        .fbclk    (1'b0)
    );
`endif
endmodule
