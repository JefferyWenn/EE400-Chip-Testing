# Glove ADC board pinout

| Glove pin | What it is | Chip pin | Chip signal |
|---|---|---|---|
| 3.3V | power | — | 3.3 V supply |
| GND | ground | — | ground |
| GND_SEL0 | row select bit 0 (ADG333) | 33 | mux_row[0] |
| GND_SEL1 | row select bit 1 | 34 | mux_row[1] |
| GND_SEL2 | row select bit 2 | 35 | mux_row[2] |
| GND_SEL3 | row select bit 3 | 36 | mux_row[3] |
| RD_SEL0 | column select bit 0 (ADG706) | 37 | mux_col[0] |
| RD_SEL1 | column select bit 1 | 38 | mux_col[1] |
| RD_SEL2 | column select bit 2 | 43 | mux_col[2] |
| RD_SEL3 | column select bit 3 | 44 | mux_col[3] |
| ADC_SCLK | ADC clock (AD7466) | 15 | spi_sclk |
| ADC_MISO | ADC data | 18 | spi_miso |
| ADC_CS_n | ADC chip select | 19 | spi_cs_n |
| I2C_SCL | gain pot clock (MCP4018) | 21 | i2c_scl |
| I2C_SDA | gain pot data (MCP4018) | 22 | i2c_sda |

## Notes

- Everything runs at 3.3 V.
- Pressing a sensor lowers its ADC value (untouched about 0xC0, pressed about 0x8A).
- Leave I2C_SCL / I2C_SDA unconnected: the chip writes gain 125 at boot, which makes presses almost invisible; unconnected, the pot keeps its better power-up value of 63.
