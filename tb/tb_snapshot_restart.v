`timescale 1ns/1ps
// Lose FPGA clock qualification during a snapshot; a new initialization must
// still perform configuration and exactly one new snapshot on its next stream.
module tb_snapshot_restart;
    reg clk=0,reset_n=0;
    always #10 clk=~clk;
    wire tx,en,bck,ws,mclk,pa;
    wire [3:0] sd;
    wire [27:0] low_pins;
    tri1 scl,sda;
    es9081_bclk_only_top #(.POR_CYCLES(16),.MS_CYCLES(500),.I2C_PHASE(8),.I2C_START(8),.I2C_TIMEOUT(128)) dut(
        .HCLK(clk),.hwRstn(reset_n),.UART0TXD(tx),.ES_CHIP_EN(en),.ES_BCK(bck),.ES_WS(ws),
        .ES_SD0(sd[0]),.ES_SD1(sd[1]),.ES_SD2(sd[2]),.ES_SD3(sd[3]),.ES_MCLK(mclk),
        .PA_EN(pa),.ES_SCL(scl),.ES_SDA(sda),.J13_LOW(low_pins));
    defparam dut.u_clock.init_ref.CLK_PERIOD=2000000;
    defparam dut.u_clock.init_audio.CLK_PERIOD=2000000;
    es9081_model #(.LOCK_DELAY_NS(100000),.CORE_REQUIRED(1),.REQUIRE_POST_RESET_LOAD(1),.REQUIRE_ENABLED_LOAD(1)) slave(
        .chip_en(en),.scl(scl),.sda(sda),.bclk(bck),.ws(ws),.sd(sd[3]));
    integer starts=0,second_reads=0,reports=0,failures=0;
    reg inject_done=0;
    always @(posedge dut.audio_stream_en) starts=starts+1;
    always @(posedge clk) if(dut.rst_n) begin
        if(low_pins!==0) failures=failures+1;
        if(starts==2 && dut.audio_stream_en && dut.bus_req) begin
            if(!dut.bus_rd || dut.bus_probe || dut.bus_reg!=(second_reads==0 ? 224 : (second_reads==1 ? 234 : 235))) failures=failures+1;
            second_reads=second_reads+1;
        end
        if(starts==2 && dut.log_req && !dut.log_busy && dut.log_type==9) begin
            reports=reports+1;
            if({dut.log_a,dut.log_b,dut.log_c}!==24'h090080) failures=failures+1;
        end
    end
    initial begin
        #200;reset_n=1;
        wait(dut.u_init.post_read_active && dut.bus_req);
        force dut.fpga_pll_lock=0;
        wait(en===0);
        repeat(10) @(posedge clk);
        if(ws!==0 || sd!==0 || dut.u_init.post_read_active!==0) failures=failures+1;
        repeat(1000) @(posedge clk);
        release dut.fpga_pll_lock;
        inject_done=1;
        wait(reports==1);
        #25_000_000;
        if(!inject_done || starts!=2 || second_reads!=3 || reports!=1 || !en || !dut.audio_stream_en || !dut.audio_data_en || dut.bus_req || scl!==1 || sda!==1) failures=failures+1;
        if(failures==0) $display("RESULT: PASS snapshot interrupted by FPGA lock loss; reinitialized, resumed eight-channel audio and read exactly one new E0/EA/EB snapshot");
        else $display("RESULT: FAIL snapshot recovery errors=%0d starts=%0d reads=%0d reports=%0d",failures,starts,second_reads,reports);
        $finish;
    end
    initial begin #600_000_000;$display("RESULT: FAIL snapshot recovery timeout");$finish;end
endmodule
