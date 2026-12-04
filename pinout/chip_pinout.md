# Zeroscatter chip pinout (QFP64)

Pin 1 is at the top left; pins are numbered counterclockwise.

| Pin | Signal | Pin | Signal | Pin | Signal | Pin | Signal |
|---|---|---|---|---|---|---|---|
| 1 | up_data[1] | 17 | uart_rx | 33 | mux_row[0] | 49 | scan_en |
| 2 | up_data[0] | 18 | spi_miso | 34 | mux_row[1] | 50 | dn_token |
| 3 | up_data[3] | 19 | spi_cs_n | 35 | mux_row[2] | 51 | dn_valid |
| 4 | up_data[2] | 20 | uart_tx | 36 | mux_row[3] | 52 | dn_clk |
| 5 | up_data[5] | 21 | i2c_scl | 37 | mux_col[0] | 53 | dn_data[7] |
| 6 | up_data[4] | 22 | i2c_sda | 38 | mux_col[1] | 54 | dn_data[6] |
| 7 | VSS | 23 | VDDPST | 39 | VDDPST | 55 | VSS |
| 8 | VSSPST | 24 | VDD | 40 | VDD | 56 | VSSPST |
| 9 | VDD | 25 | VSSPST | 41 | VSSPST | 57 | VDD |
| 10 | VDDPST | 26 | VSS | 42 | VSS | 58 | VDDPST |
| 11 | up_data[7] | 27 | unused | 43 | mux_col[2] | 59 | dn_data[5] |
| 12 | up_data[6] | 28 | unused | 44 | mux_col[3] | 60 | dn_data[4] |
| 13 | up_clk | 29 | unused | 45 | core_clk | 61 | dn_data[3] |
| 14 | up_valid | 30 | unused | 46 | hard_reset | 62 | dn_data[2] |
| 15 | spi_sclk | 31 | unused | 47 | scan_in | 63 | dn_data[1] |
| 16 | token_clk | 32 | unused | 48 | scan_out | 64 | dn_data[0] |

## Notes

- VDD = 1.8 V, VDDPST = 3.3 V, VSS / VSSPST = ground.
- hard_reset (pin 46) is active-low: 0 = reset, 1 = run.
- scan_en (pin 49) must be tied low, or the chip never leaves reset.
- mux_row[0-3] and mux_col[0-3] go to the glove board's GND_SEL0-3 and RD_SEL0-3.
- spi_sclk, spi_miso, spi_cs_n go to the glove board's ADC (ADC_SCLK, ADC_MISO, ADC_CS_n).
- i2c_scl / i2c_sda go to the glove's gain pot; leave them unconnected to keep the better gain (63).
