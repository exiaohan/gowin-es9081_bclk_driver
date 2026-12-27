create_clock -name HCLK -period 20.000 [get_ports {HCLK}]
set_false_path -from [get_ports {hwRstn}]
# Only asynchronous pad paths into the synchronizer chain are exempt.
set_false_path -from [get_ports {ES_SDA ES_SCL}] -to [get_regs {u_bus/u_byte/sda_meta* u_bus/u_byte/scl_meta*}]
# Reference PLLs use dedicated output fractional division (31+2/8), no fabric DDS.
create_generated_clock -name AUDIO_REF -source [get_ports {HCLK}] -multiply_by 84 -divide_by 125 [get_pins {u_clock/u_ref/PLL_inst/CLKOUT0}]
create_generated_clock -name AUDIO_CLK -source [get_pins {u_clock/u_ref/PLL_inst/CLKOUT0}] -multiply_by 84 -divide_by 125 [get_pins {u_clock/u_audio/PLL_inst/CLKOUT0}]
create_generated_clock -name BCLK -source [get_pins {u_clock/u_audio/PLL_inst/CLKOUT0}] -divide_by 2 [get_pins {u_clock/u_div2/CLKOUT}]
# ES_BCK is the same forwarded BCLK net; WS/SD launch falling, DAC captures rising.
# Engineering interface budget (10ns setup, 5ns hold), including board skew allowance.
set_output_delay -clock BCLK -max 10.000 [get_ports {ES_WS ES_SD3}]
set_output_delay -clock BCLK -min -5.000 [get_ports {ES_WS ES_SD3}]
set_false_path -from [get_pins {u_clock/u_ref/PLL_inst/LOCK u_clock/u_audio/PLL_inst/LOCK}] -to [get_regs {pll_sync*}]
set_max_delay -from [get_regs {u_uart/txd*}] -to [get_ports {UART0TXD}] 20.000

# WS/data enables are simultaneous and synthesis merges them into audio_stream_en.
# Exempt only the first capture stage; the second stage and audio paths stay timed.
set_false_path -from [get_regs {u_init/audio_stream_en*}] -to [get_regs {audio_output.u_tone/data_sync_0*}]

# Diagnostic-only CDC, only the first receiving stage is exempt.
set_false_path -from [get_pins {u_clock/u_ref/PLL_inst/LOCK u_clock/u_audio/PLL_inst/LOCK}] -to [get_regs {pll_lock_meta*}]
set_false_path -from [get_regs {u_clock/diag49/count* u_clock/diag3528/count* u_clock/diagbclk/count*}] -to [get_regs {clock_meta*}]

# Asynchronous assertion into reset-release synchronizers; counter resets are synchronous.
set_false_path -from [get_regs {reset_sync*}] -to [get_regs {u_clock/diag49/release_sync* u_clock/diag3528/release_sync* u_clock/diagbclk/release_sync*}]
