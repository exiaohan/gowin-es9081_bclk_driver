`timescale 1ns/1ps
module tb_clock_reset;
    reg clk=0,reset_n=1;
    always #10 clk=~clk;
    wire tx,en,bck,ws,sd,mclk,pa;
    wire [2:0] extra_sd;
    wire [27:0] low_pins;
    tri1 scl,sda;
    es9081_bclk_only_top #(.PLAY_TONE(0)) dut(.HCLK(clk),.hwRstn(reset_n),.UART0TXD(tx),
        .ES_CHIP_EN(en),.ES_BCK(bck),.ES_WS(ws),.ES_SD0(extra_sd[0]),.ES_SD1(extra_sd[1]),.ES_SD2(extra_sd[2]),.ES_SD3(sd),.ES_MCLK(mclk),
        .ES_SCL(scl),.ES_SDA(sda),.J13_LOW(low_pins),.PA_EN(pa));
    integer edges=0, failures=0;
    reg count_en=0;
    realtime prev_edge=0,half_period;
    realtime lock_ref_at=0,lock_audio_at=0,lockbclk_at=0;
    always @(posedge dut.u_clock.lock_ref) lock_ref_at=$realtime;
    always @(posedge dut.u_clock.lock_audio) lock_audio_at=$realtime;
    always @(posedge dut.u_clock.cal_audio) lockbclk_at=$realtime;
    always @(posedge dut.u_clock.ready_ref) if($realtime-lock_ref_at<2000000) failures=failures+1;
    always @(posedge dut.u_clock.ready_audio) if($realtime-lock_audio_at<2000000) failures=failures+1;
    always @(posedge dut.u_clock.readybclk) if($realtime-lockbclk_at<2000000) failures=failures+1;
    realtime min_half=1e9,max_half=0,prev_rise=0,min_period=1e9,max_period=0;
    always @(bck) if(dut.rst_n && count_en) begin
        if(prev_edge!=0) begin
            half_period=$realtime-prev_edge;
            if(half_period<min_half) min_half=half_period;
            if(half_period>max_half) max_half=half_period;
            if(half_period<44.27 || half_period>44.31) failures=failures+1;
        end
        prev_edge=$realtime;
    end
    always @(posedge bck) if(count_en) begin
        edges=edges+1;
        if(prev_rise!=0) begin
            if($realtime-prev_rise<min_period) min_period=$realtime-prev_rise;
            if($realtime-prev_rise>max_period) max_period=$realtime-prev_rise;
        end
        prev_rise=$realtime;
    end
    task check_pll_range;
        input real fin;
        input integer idiv,fbdiv,mdiv;
        real pfd,vco;
        begin
            pfd=fin/idiv; vco=pfd*fbdiv*mdiv;
            if(fin<19.0 || fin>800.0 || pfd<19.0 || pfd>81.25 || vco<650.0 || vco>1300.0) begin
                failures=failures+1; $display("FAIL PLL range: input=%f PFD=%f VCO=%f",fin,pfd,vco);
            end
        end
    endtask
    initial begin
        check_pll_range(50.0,dut.u_clock.u_ref.PLL_inst.IDIV_SEL,dut.u_clock.u_ref.PLL_inst.FBDIV_SEL,dut.u_clock.u_ref.PLL_inst.MDIV_SEL);
        check_pll_range(33.6,dut.u_clock.u_audio.PLL_inst.IDIV_SEL,dut.u_clock.u_audio.PLL_inst.FBDIV_SEL,dut.u_clock.u_audio.PLL_inst.MDIV_SEL);
        wait(dut.bclk_ready===1);
        @(negedge clk); count_en=1;
        #1_000_000;
        count_en=0;
        $display("BCLK rising edges in 1ms=%0d; expected 11289.6; half-period 44.289ns, no 20ns alternation",edges);
        $display("Gowin PLL model: half period min/max=%0.3f/%0.3f ns; period min/max=%0.3f/%0.3f ns",min_half,max_half,min_period,max_period);
        if(max_period-min_period>0.01) failures=failures+1;
        if(low_pins!==0) failures=failures+1;
        if(edges<11289 || edges>11290 || ws!==0 || {sd,extra_sd}!==0 || mclk!==0) failures=failures+1;
        reset_n=0; repeat(8) @(negedge clk);
        if(en!==0 || bck!==0 || tx!==1) failures=failures+1;
        reset_n=1;
        wait(dut.u_clock.cal_audio===1);
        #1_000_000;
        if(dut.bclk_ready) failures=failures+1; // one millisecond is insufficient
        force dut.u_clock.cal_audio=0;
        #100;
        if(dut.u_clock.readybclk) failures=failures+1;
        release dut.u_clock.cal_audio;
        wait(dut.bclk_ready===1);
        $display("Qualified calibrated PLL LOCKs for >=2ms; rejected a 1ms lock pulse and recovered after reset");
        if(failures==0) $display("RESULT: PASS");
        else $display("RESULT: FAIL clock/reset errors=%0d",failures);
        $finish;
    end
    initial begin #150_000_000; $display("RESULT: FAIL clock reset timeout"); $finish; end
endmodule
