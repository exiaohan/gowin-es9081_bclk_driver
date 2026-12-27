`timescale 1ns/1ps
module es9081_bclk_only_top #(
    parameter integer POR_CYCLES=65536,
    parameter integer MS_CYCLES=50000,
    parameter integer MONITOR_MS=1000,
    parameter integer I2C_PHASE=1000,
    parameter integer I2C_START=500,
    parameter integer I2C_TIMEOUT=50000,
    parameter integer PLL_LOCK_TIMEOUT_MS=500,
    parameter integer PLL_POLL_MS=10,
    parameter integer LOCK_BEFORE_CORE=0,
    parameter integer FPGA_QUALIFY_CYCLES=100000,
    parameter integer FPGA_RETRY_CYCLES=25000000,
    parameter integer FPGA_RESET_CYCLES=50000,
    parameter integer PLAY_TONE=1
) (
    input wire HCLK, hwRstn,
    output wire UART0TXD, ES_CHIP_EN, ES_BCK, ES_WS, ES_SD0, ES_SD1, ES_SD2, ES_SD3, ES_MCLK,
    inout wire ES_SCL, ES_SDA,
    output wire [27:0] J13_LOW,
    output wire PA_EN
);
    // Explicit power-up initial values are implemented by Gowin FF INIT.
    reg [1:0] reset_sync=0;
    reg [31:0] por_count=0;
    always @(posedge HCLK or negedge hwRstn) begin
        if (!hwRstn) reset_sync<=0;
        else reset_sync<={reset_sync[0],1'b1};
    end
    always @(posedge HCLK) begin
        if (!reset_sync[1]) por_count<=0;
        else if (por_count<POR_CYCLES) por_count<=por_count+1'b1;
    end
    wire rst_n=reset_sync[1] && (por_count==POR_CYCLES);

    wire fpga_pll_lock;
    wire [2:0] pll_lock_raw, clock_heartbeat, meter_reset_raw;
    wire [7:0] fpga_retry_count;
    bclk_pll #(.QUALIFY_CYCLES(FPGA_QUALIFY_CYCLES),.RETRY_CYCLES(FPGA_RETRY_CYCLES),
        .RESET_CYCLES(FPGA_RESET_CYCLES)) u_clock(.clkin(HCLK),.reset(!reset_sync[1]),
        .bclk(ES_BCK),.locked(fpga_pll_lock),.lock_status(pll_lock_raw),.heartbeat(clock_heartbeat),.meter_reset(meter_reset_raw),.retry_count(fpga_retry_count));
    reg [1:0] pll_sync=0;
    reg [7:0] pll_stable=0;
    always @(posedge HCLK) begin
        if (!rst_n) begin pll_sync<=0; pll_stable<=0; end
        else begin
            pll_sync<={pll_sync[0],fpga_pll_lock};
            if (!pll_sync[1]) pll_stable<=0;
            else if (pll_stable!=255) pll_stable<=pll_stable+1'b1;
        end
    end
    wire bclk_ready=pll_sync[1] && (pll_stable==255);
    // Status crosses into HCLK through separate two-flop synchronizers.
    reg [2:0] pll_lock_meta=0, pll_lock_status=0;
    reg [2:0] clock_meta=0, clock_sync=0, clock_previous=0;
    reg [2:0] clock_seen=0, clock_activity=0;
    reg [31:0] activity_cycles=0;
    // Always use a physical 100ms HCLK window, including accelerated init tests.
    always @(posedge HCLK) begin
        if(!rst_n) begin
            pll_lock_meta<=0; pll_lock_status<=0; clock_meta<=0; clock_sync<=0;
            clock_previous<=0; clock_seen<=0; clock_activity<=0; activity_cycles<=0;
        end else begin
            pll_lock_meta<=pll_lock_raw; pll_lock_status<=pll_lock_meta;
            clock_meta<=clock_heartbeat; clock_sync<=clock_meta;
            clock_previous<=clock_sync;
            if(activity_cycles==4999999) begin
                clock_activity<=clock_seen | (clock_sync ^ clock_previous);
                clock_seen<=0; activity_cycles<=0;
            end else begin
                clock_seen<=clock_seen | (clock_sync ^ clock_previous);
                activity_cycles<=activity_cycles+1'b1;
            end
        end
    end
    reg [2:0] meter_reset_meta=7, meter_reset_sync=7;
    always @(posedge HCLK) begin
        if(!rst_n) begin meter_reset_meta<=7; meter_reset_sync<=7; end
        else begin meter_reset_meta<=meter_reset_raw; meter_reset_sync<=meter_reset_meta; end
    end
    wire [22:0] period49,period3528,periodbclk;
    wire [2:0] period_valid;
    heartbeat_period u_period49(.clk(HCLK),.reset(!rst_n),.beat(clock_sync[0]),.blank(meter_reset_sync[0]),.period(period49),.valid(period_valid[0]));
    heartbeat_period u_period3528(.clk(HCLK),.reset(!rst_n),.beat(clock_sync[1]),.blank(meter_reset_sync[1]),.period(period3528),.valid(period_valid[1]));
    heartbeat_period u_periodbclk(.clk(HCLK),.reset(!rst_n),.beat(clock_sync[2]),.blank(meter_reset_sync[2]),.period(periodbclk),.valid(period_valid[2]));
    wire audio_stream_en, audio_data_en;
    generate if(PLAY_TONE) begin: audio_output
        // Keep WS/SD low through reset, ID, PLL and audio register verification.
        // Tone generator synchronizes reset release to the BCLK falling edge.
        es9081_tone u_tone(.bclk(ES_BCK),.reset_n(rst_n && fpga_pll_lock && audio_stream_en),
                           .data_enable(audio_data_en),.ws(ES_WS),.sd({ES_SD3,ES_SD2,ES_SD1,ES_SD0}));
    end else begin: clock_only_output
        assign ES_WS=1'b0;
        assign {ES_SD3,ES_SD2,ES_SD1,ES_SD0}=4'b0000;
    end endgenerate
    assign ES_MCLK=1'b0;
    assign J13_LOW=28'b0; // dedicated unused connector GPIOs, never power/ground pins
    assign PA_EN=1'b1; // same inactive level as the supplied board project

    wire scl_rel,sda_rel,scl_in,sda_in;
    IOBUF u_scl_pad(.I(1'b0),.OEN(scl_rel),.IO(ES_SCL),.O(scl_in));
    IOBUF u_sda_pad(.I(1'b0),.OEN(sda_rel),.IO(ES_SDA),.O(sda_in));
    wire bus_req,bus_probe,bus_rd,bus_done;
    wire [6:0] bus_addr;
    wire [7:0] bus_reg,bus_value,bus_data;
    wire [1:0] bus_error;
    wire [2:0] bus_fail_phase;
    i2c_register #(.PHASE_CYCLES(I2C_PHASE),.START_CYCLES(I2C_START),
        .STRETCH_CYCLES(I2C_TIMEOUT)) u_bus(
        .clk(HCLK),.rst_n(rst_n),.req(bus_req),.probe(bus_probe),.rd(bus_rd),
        .addr(bus_addr),.reg_addr(bus_reg),.wr_data(bus_value),
        .done(bus_done),.rd_data(bus_data),.error(bus_error),.fail_phase(bus_fail_phase),
        .scl_rel(scl_rel),.sda_rel(sda_rel),.scl_in(scl_in),.sda_in(sda_in)
    );
    wire log_req,log_busy,log_done,tx_wr,tx_ready;
    wire [4:0] log_type;
    wire [7:0] log_a,log_b,log_c,tx_data;
    es9081_init #(.MS_CYCLES(MS_CYCLES),.MONITOR_MS(MONITOR_MS),
        .PLL_LOCK_TIMEOUT_MS(PLL_LOCK_TIMEOUT_MS),.PLL_POLL_MS(PLL_POLL_MS),
        .LOCK_BEFORE_CORE(LOCK_BEFORE_CORE),.PLAY_TONE(PLAY_TONE)) u_init(
        .clk(HCLK),.rst_n(rst_n),.bclk_ready(bclk_ready),
        .fpga_locks(pll_lock_status),.fpga_clocks(clock_activity),.fpga_retries(fpga_retry_count),
        .period49(period49),.period3528(period3528),.periodbclk(periodbclk),.period_valid(period_valid),.chip_en(ES_CHIP_EN),
        .audio_stream_en(audio_stream_en),.audio_data_en(audio_data_en),
        .bus_req(bus_req),.bus_probe(bus_probe),.bus_rd(bus_rd),.bus_addr(bus_addr),
        .bus_reg(bus_reg),.bus_value(bus_value),.bus_done(bus_done),.bus_data(bus_data),
        .bus_error(bus_error),.bus_fail_phase(bus_fail_phase),
        .log_req(log_req),.log_type(log_type),.log_a(log_a),.log_b(log_b),.log_c(log_c),
        .log_busy(log_busy),.log_done(log_done)
    );
    es9081_log #(.PLAY_TONE(PLAY_TONE)) u_log(.clk(HCLK),.rst_n(rst_n),.req(log_req),.ltype(log_type),
        .la(log_a),.lb(log_b),.lc(log_c),.busy(log_busy),.done(log_done),
        .tx_wr(tx_wr),.tx_data(tx_data),.tx_ready(tx_ready));
    uart_tx u_uart(.clk(HCLK),.rst_n(rst_n),.wr(tx_wr),.data(tx_data),
        .ready(tx_ready),.txd(UART0TXD));
endmodule
