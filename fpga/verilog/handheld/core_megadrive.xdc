########################################
# SDRAM interface timing (MegaDrive core)
########################################
# The SDRAM clock is MMCM CLKOUT1 forwarded directly through an OBUF. Vivado's
# auto-derived `sdram_clk_OBUF` stops at the MMCM pin and misses the ~3.5 ns
# OBUF delay, making the SDRAM outputs look ~4.5 ns short. Define the pin clock
# explicitly from the MMCM output, like core_snes.xdc does from its PLL.
# (A hardcoded create_clock with a guessed 9.304 ns period was even worse: it
# made the SDRAM and system clocks look unrelated and produced -48 ns paths.)
create_generated_clock -name sdram_clk_pin \
    -source [get_pins handheld_top/core/mmcm/mmcm/CLKOUT1] \
    -divide_by 1 [get_ports sdram_clk]
set sdram_clock [get_clocks sdram_clk_pin]

# The controller launches commands, address and write data from plain flops on
# the rising edge of the SDRAM clock. When BurstSdramControllerConfig.
# readCaptureFalling is enabled, read data is captured on the falling edge in
# a register that can be placed in the IOB so the pin path does not move with
# placement. With the default config that register does not exist; the quiet
# set_property simply does nothing then.
set sdram_outputs [get_ports {sdram_a[*] sdram_bs[*] sdram_dq[*] sdram_cke[*] sdram_cs_n[*] sdram_cas_n sdram_ras_n sdram_we_n sdram_ldqm sdram_udqm}]
set_output_delay -clock $sdram_clock -max  2.0 $sdram_outputs
set_output_delay -clock $sdram_clock -min -1.0 $sdram_outputs
set_input_delay  -clock $sdram_clock -max  6.0 [get_ports {sdram_dq[*]}]
set_input_delay  -clock $sdram_clock -min  2.5 [get_ports {sdram_dq[*]}]
set_property -quiet IOB TRUE [get_cells -quiet -hierarchical -filter {NAME =~ *sdram/dataIn_reg*}]

########################################
# Asynchronous SRAM (backup / EEPROM RAM, IS61WV25616BLL-10).
# The AsyncSramController runs in the core's system clock domain (MMCM
# CLKOUT0, ~53.69 MHz / 18.624 ns), NOT in the SDRAM clock domain. The SNES
# core's 35/33/22/10 ns budgets were written for a 46.56 ns clock and were
# impossible here; these are scaled to the 18.624 ns cycle (10 ns chip
# access, ~2 ns trace, IO-register clock-to-out ~9.5 ns).
########################################
set sram_clock [get_clocks -of_objects [get_pins handheld_top/core/mmcm/mmcm/CLKOUT0]]
set_property IOB TRUE [get_ports {sram_a[*] sram_io[*] sram_ub_n sram_lb_n sram_oe_n}]
set_output_delay -clock $sram_clock -max  8.0 [get_ports {sram_a[*] sram_ub_n sram_lb_n sram_oe_n}]
set_output_delay -clock $sram_clock -max  7.5 [get_ports {sram_io[*]}]
set_output_delay -clock $sram_clock -min -1.0 [get_ports {sram_a[*] sram_io[*] sram_ub_n sram_lb_n sram_oe_n}]
set_input_delay  -clock $sram_clock -max 12.0 [get_ports {sram_io[*]}]
set_input_delay  -clock $sram_clock -min  4.0 [get_ports {sram_io[*]}]
