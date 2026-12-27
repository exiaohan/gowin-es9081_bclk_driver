`timescale 1ns/1ps
module tb_bclk_only;
    parameter integer FAULT=0;
    parameter integer FAST=1, LOCK_BEFORE_CORE=0, PLAY_TONE=0;
    parameter [6:0] ADDRESS=7'h48;
    parameter [7:0] BAD_REG=130;
    reg clk=0, reset_n=0;
    always #10 clk=~clk;
    wire tx, en, bck, ws, sd, mclk, pa;
    wire [2:0] extra_sd;
    wire [27:0] low_pins;
    reg [3:0] lane_seen=0;
    tri1 scl,sda;
    es9081_bclk_only_top #(.POR_CYCLES(FAST ? 16 : 65536),
        .MS_CYCLES(FAST ? 500 : 50000),.MONITOR_MS(FAST ? 10 : 1000),
        .I2C_PHASE(FAST ? 8 : 1000),.I2C_START(FAST ? 8 : 500),
        .I2C_TIMEOUT(FAST ? 128 : 50000),.LOCK_BEFORE_CORE(LOCK_BEFORE_CORE),.PLAY_TONE(PLAY_TONE)) dut(
        .HCLK(clk),.hwRstn(reset_n),.UART0TXD(tx),.ES_CHIP_EN(en),.ES_BCK(bck),
        .ES_WS(ws),.ES_SD0(extra_sd[0]),.ES_SD1(extra_sd[1]),.ES_SD2(extra_sd[2]),.ES_SD3(sd),.ES_MCLK(mclk),.ES_SCL(scl),.ES_SDA(sda),.PA_EN(pa),.J13_LOW(low_pins)
    );
    // Fast integration tests shorten only the vendor calibration scan waits.
    // FAST=0 and tb_clock_reset retain the copied production 20ns setting.
    defparam dut.u_clock.init_ref.CLK_PERIOD=(FAST ? 2000000 : 20);
    defparam dut.u_clock.init_audio.CLK_PERIOD=(FAST ? 2000000 : 20);
    es9081_model #(.ADDRESS(ADDRESS),.FAULT(FAULT),.FAULT_REG(BAD_REG),
        .LOCK_DELAY_NS(FAST ? 100000 : 2000000),.CORE_REQUIRED(!LOCK_BEFORE_CORE),
        .REQUIRE_POST_RESET_LOAD(1),.REQUIRE_ENABLED_LOAD(1)) slave(.chip_en(en),.scl(scl),.sda(sda),.bclk(bck),.ws(ws),.sd(sd));
    integer failures=0, verified=0, retry_seen=0, locked=0, unlocked=0, verify_bad=0, div_verified=0, lock_timeout=0;
    integer write_nack=0,id_bad=0, bytes=0, bck_edges=0;
    integer uart_banner=0, uart_verified=0, tone_ready=0, audio_bad=0, input_ok=0;
    integer ever_dac_on=0, ever_unmuted=0;
    integer stream_starts=0, stream_markers=0, data_starts=0, config_done=0;
    integer reads_at_start=0, writes_at_start=0;
    wire playback_case=(FAULT==0 || FAULT==7 || FAULT==8 || (FAULT>=10 && FAULT<=12) || FAULT==19 || FAULT==20);
    integer post_requests=0,post_success=0,physical_stat=0,physical_post_error=0;
    integer parsed_stat,parsed_nack,s0,s1,s2,na,nb,nc;
    realtime stream_at=0;
    wire post_fault=(FAULT==10 || FAULT==11 || FAULT==12 || FAULT==19 || FAULT==20);
    wire [2:0] expected_post_requests=(FAULT==19) ? 2 : ((FAULT==10 || FAULT==11 || FAULT==12) ? 1 : 3);
    reg [2:0] nack_phase=0;
    reg audio_regs_verified=0;
    reg core_enabled_at_timeout=0;
    reg core_gated_at_reload_nack=0;
    reg [7:0] received;
    reg [511:0] line=0;
    reg [4:0] last_kind;
    reg completed=0;
    integer k;
    realtime regulator_at=0,digital_at=0,vco_at=0,cp_at=0;
    integer pll_enable_stage=0, reload_step=0, reload_logged=0;
    localparam integer MIN_MS_NS=(FAST ? 500 : 50000)*20;
    always @(posedge dut.audio_stream_en) if(dut.rst_n && PLAY_TONE) begin
        stream_starts=stream_starts+1; stream_at=$realtime;
        reads_at_start=slave.reads; writes_at_start=slave.writes;
        if(verified!=1 || !audio_regs_verified || config_done!=1 || slave.writes!=71 ||
           slave.mem[121]!=8'h2D || slave.mem[122]!=8'h3F || slave.mem[1]!=8'h10 ||
           slave.mem[6]!=7 || !slave.mem[0][0] || slave.mem[100]!=0 || !dut.audio_data_en) begin
            failures=failures+1; $display("FAIL stream before complete I2C configuration/readback or enables not simultaneous");
        end
    end
    always @(posedge dut.audio_data_en) if(dut.rst_n && PLAY_TONE) begin
        data_starts=data_starts+1;
        if(!dut.audio_stream_en || !audio_regs_verified || config_done!=1) begin
            failures=failures+1; $display("FAIL data enabled before complete setup or without WS");
        end
    end
    always @(posedge clk) if(dut.rst_n) begin
        if(low_pins!==0) begin failures=failures+1; $display("FAIL unused J13 GPIO not held low");$finish;end
        if(PLAY_TONE && stream_starts>0 && dut.bus_req) begin
            if(!dut.bus_rd || dut.bus_probe || !dut.u_init.post_read_active || post_requests>=3 ||
               dut.bus_reg!=(post_requests==0 ? 224 : (post_requests==1 ? 234 : 235)) ||
               $realtime-stream_at<20*MIN_MS_NS || slave.last_sd==0) begin
                failures=failures+1;$display("FAIL post-start I2C must be one delayed E0/EA/EB snapshot after actual audio activity");$finish;
            end
            post_requests=post_requests+1;
        end
        if(PLAY_TONE && stream_starts>0 && dut.bus_done && dut.u_init.post_read_active && dut.bus_error==0)
            post_success=post_success+1;
        if(en && !dut.bclk_ready) begin failures=failures+1; $display("FAIL CHIP_EN before FPGA lock"); end
        if(dut.bus_done && dut.bus_error==0 && !dut.bus_rd && !dut.bus_probe) begin
            if(dut.bus_reg==0 && dut.bus_value[0]) ever_dac_on=ever_dac_on+1;
            if(dut.bus_reg==100 && dut.bus_value==0) ever_unmuted=ever_unmuted+1;
            if(dut.bus_reg==123) regulator_at=$realtime;
            if(dut.bus_reg==122) begin
                case(dut.bus_value)
                    8'h30: begin pll_enable_stage=0; reload_step=0; end
                    8'h33: begin
                        if(pll_enable_stage!=0 || div_verified!=1) begin
                            failures=failures+1; $display("FAIL digital/circuit must be first and after divider verification");
                        end
                        pll_enable_stage=1; digital_at=$realtime;
                    end
                    8'h37: begin
                        if(pll_enable_stage!=1) begin failures=failures+1; $display("FAIL VCO enabled before digital/circuit"); end
                        if(reload_step!=0 || slave.post_reset_loads!=0) begin
                            failures=failures+1; $display("FAIL divider reload before VCO enable");
                        end
                        pll_enable_stage=2; vco_at=$realtime;
                    end
                    8'h3F: begin
                        if(pll_enable_stage!=2) begin failures=failures+1; $display("FAIL CP enabled before digital/circuit and VCO"); end
                        if(reload_step!=0) begin failures=failures+1; $display("FAIL divider reload before CP enable"); end
                        pll_enable_stage=3; cp_at=$realtime;
                    end
                    default: begin failures=failures+1; $display("FAIL unexpected PLL enable value %02x",dut.bus_value); end
                endcase
            end
            if(pll_enable_stage>=1 && dut.bus_reg>=127 && dut.bus_reg<=129) begin
                if(reload_step>=6 || dut.bus_reg!=(127+reload_step%3) ||
                    dut.bus_value!=((reload_step%3==1) ? (reload_step<3 ? 8'h32 : 8'h30) :
                                    (reload_step%3==2 ? 8'h10 : 8'h00)) ||
                    pll_enable_stage!=3 || slave.mem[122]!=8'h3F || slave.mem[121]!=8'h28) begin
                    failures=failures+1; $display("FAIL live LOAD byte order/value, PLL not fully on or core not gated");
                end
                reload_step=reload_step+1;
            end
        end
        if(dut.bus_req && !dut.bus_rd && !dut.bus_probe) begin
            if(dut.bus_reg==130 && $realtime-regulator_at<20*MIN_MS_NS) begin
                failures=failures+1; $display("FAIL regulator wait shorter than 20ms");
            end
            if(dut.bus_reg==122 && dut.bus_value==8'h37 && $realtime-digital_at<MIN_MS_NS) begin
                failures=failures+1; $display("FAIL digital settle shorter than 1ms");
            end
            if(pll_enable_stage>=1 && dut.bus_reg==127 && reload_step==0 && $realtime-cp_at<MIN_MS_NS) begin
                failures=failures+1; $display("FAIL live LOAD before CP settle of 1ms");
            end
            if(dut.bus_reg==122 && dut.bus_value==8'h3F && $realtime-vco_at<MIN_MS_NS) begin
                failures=failures+1; $display("FAIL VCO settle shorter than 1ms");
            end
        end
    end
    // Decode the physical TX pin at its real 115200 baud, including stop bits.
    initial forever begin
        @(negedge tx);
        #(434*20/2);
        if(tx!==0) begin failures=failures+1; $display("BAD UART START"); end
        for(k=0;k<8;k=k+1) begin #(434*20); received[k]=tx; end
        #(434*20);
        if(tx!==1) begin failures=failures+1; $display("BAD UART STOP"); end
        bytes=bytes+1;
        if(received==10) begin
            $display("UART: %0s",line);
            if((!PLAY_TONE && line=={"ES9081 BCLK ONLY v22",8'h0D}) ||
               (PLAY_TONE && line=={"ES9081 8CH TONE v22",8'h0D})) uart_banner=uart_banner+1;
            if(line=={"TDM8 STREAM ON",8'h0D}) stream_markers=stream_markers+1;
            if(line=={"DIVIDERS RELOADED",8'h0D}) reload_logged=reload_logged+1;
            if(line=={"INIT VERIFIED; DAC MUTED",8'h0D}) uart_verified=uart_verified+1;
            parsed_stat=$sscanf(line,"STAT %h %h %h",s0,s1,s2);
            parsed_nack=$sscanf(line,"NACK AT %h=%h PH%h",na,nb,nc);
            if(PLAY_TONE && stream_starts>0 && parsed_stat==3) begin
                physical_stat=physical_stat+1;
                if(s0!=((FAULT==7 || FAULT==8) ? 1 : 9) || s1!=0 || s2!=((FAULT==7 || FAULT==8) ? 96 : 128)) begin
                    failures=failures+1;$display("FAIL physical STAT byte values");
                end
            end
            if(PLAY_TONE && post_requests>0 && parsed_nack==3) begin
                physical_post_error=physical_post_error+1;
                if(na!=((FAULT==19) ? 234 : ((FAULT==20) ? 235 : 224)) || nc!=1) begin
                    failures=failures+1;$display("FAIL physical post-start NACK address/phase");
                end
            end
            if(completed && ((!PLAY_TONE && line=={"CLOCK READY; DAC MUTED",8'h0D})
                || (PLAY_TONE && playback_case && (parsed_stat==3 || (post_requests>0 && parsed_nack==3))) || line=={"RETRY 00",8'h0D})) begin #(PLAY_TONE && playback_case ? 20000000 : 1000); finish_test; end
            line=0;
        end else line={line[503:0],received};
    end
    always @(posedge bck) if(dut.rst_n) bck_edges=bck_edges+1;
    always @(posedge clk) if(dut.rst_n) begin
        if(extra_sd!==0) begin failures=failures+1;$display("FAIL unused SD0/1/2 not low");$finish;end
        if(!dut.audio_stream_en && {sd,extra_sd}!==0) begin failures=failures+1; $display("FAIL any I2S lane active before complete configuration"); $finish; end
        lane_seen<=lane_seen|{sd,extra_sd};
        if(PLAY_TONE && !dut.audio_data_en && sd!==0) begin
            failures=failures+1; $display("FAIL SD active in WS-only stage"); $finish;
        end
        if(PLAY_TONE && !dut.audio_stream_en && (ws!==0 || sd!==0)) begin
            failures=failures+1; $display("FAIL WS/SD active while stream disabled"); $finish;
        end
        if((!PLAY_TONE && (ws!==0 || sd!==0)) || mclk!==0 || pa!==1) begin
            failures=failures+1; $display("FAIL: non-BCLK audio pin changed"); $finish;
        end
        if(dut.log_req && !dut.log_busy) begin
            if(dut.log_type==6 && dut.log_a==121 && dut.log_b==8'h2D && LOCK_BEFORE_CORE && locked==0) begin
                failures=failures+1; $display("FAIL core switched before PLL lock");
            end
            if(dut.log_type==6 && dut.log_a==122 && dut.log_b==8'h33 && div_verified==0) begin
                failures=failures+1; $display("FAIL PLL enabled before divider verification");
            end
            last_kind=dut.log_type;
            case(dut.log_type)
                12: verified=verified+1;
                13: begin retry_seen=retry_seen+1; if(!playback_case) completed=1; end
                10: locked=locked+1;
                23: if(FAULT==0 && !PLAY_TONE) completed=1;
                25: begin tone_ready=tone_ready+1; if(playback_case) completed=1; end
                26: audio_bad=audio_bad+1;
                27: begin end
                28: audio_bad=audio_bad+1;
                16: if(PLAY_TONE && dut.log_a==6 && dut.log_b==8'h87 && dut.u_init.index==35) audio_regs_verified=1;
                31: config_done=config_done+1;
                19: div_verified=div_verified+1;
                20: begin
                    lock_timeout=lock_timeout+1;
                    core_enabled_at_timeout=(slave.mem[121]==8'h2D);
                end
                11: unlocked=unlocked+1;
                17: verify_bad=verify_bad+1;
                18: begin
                    write_nack=write_nack+1; nack_phase=dut.log_c[2:0];
                    if(FAULT==6) core_gated_at_reload_nack=(slave.mem[121]==8'h28 && slave.mem[122]==8'h3F);
                end
                 5: id_bad=id_bad+1;
            endcase
        end
    end
    task check;
        input condition;
        input [511:0] description;
        begin if(!condition) begin $display("FAIL: %0s",description); failures=failures+1; end end
    endtask
    task finish_test;
        begin
            check(uart_banner==1,"physical UART banner");
            check(slave.nack_errors==0,"master sends NACK after single-byte read");
            if(playback_case) begin
                check(verified==1 && uart_verified==1,"register verification and UART completion");
                check(retry_seen==0,"no retries on successful register setup");
                check(slave.mem[0]=={2'b00,ADDRESS[1:0],3'b000,(PLAY_TONE!=0)},"preserve I2C address and expected DAC enable");
                if(PLAY_TONE) begin
                    check(dut.period_valid==7 && dut.period49>=48750 && dut.period49<=48774 &&
                          dut.period3528>=72545 && dut.period3528<=72576 && dut.periodbclk>=145115 && dut.periodbclk<=145135,
                          "measured all three clock frequencies against 50MHz reference");
                    check(stream_starts==1 && data_starts==1 && stream_markers==1 && config_done==1,"all configuration before one simultaneous stream start");
                    check(post_requests==expected_post_requests && post_success==expected_post_requests-(post_fault ? 1 : 0),
                          "exactly one snapshot; stop at first error; no retries");
                    check(physical_stat==(post_fault ? 0 : 1) && physical_post_error==(post_fault ? 1 : 0),
                          "one physical STAT line or one diagnostic NACK, never fabricated STAT");
                    check(slave.reads==reads_at_start+post_success && slave.writes==writes_at_start && dut.bus_req==0 && scl===1 && sda===1,
                          "only snapshot reads, no writes; bus idle for 20ms after result");
                    check(dut.audio_stream_en && dut.audio_data_en && en && retry_seen==0 && slave.last_sd>0,
                          "continuous data survives absent input validity or injected post-start E0 NACK");
                    check(lane_seen==8 && extra_sd==0,"only TDM DATA5 carries data; unused SD pads remain low");
                    check(slave.mem[72]==9 && slave.mem[74]==0 && slave.mem[75]==224,"GPIO4 input enabled and output drivers tristated");
                    check(slave.mem[1]==8'h10 && slave.mem[6]==7 && slave.mem[7]==8'hC6,"TDM8 decoder, posedge WS, 24-bit payload in 32-bit slots");
                    check(slave.mem[100]==0 && ever_dac_on==1 && ever_unmuted==1 && input_ok==0 && tone_ready==1,"DAC and unmute completed before streaming without input polling");
                    for(k=0;k<8;k=k+1) begin
                        check(slave.mem[8+k]==(8'h60+k),"all eight channels map to DATA5 TDM slots 0..7");
                        check(slave.mem[87+k]==8'h20,"all eight channel volumes are -15dB");
                    end
                    check(slave.mem[49]==0 && slave.mem[51]==31,"line-driver charge pump enabled at default divider");
                end else check(slave.mem[1]==0 && slave.mem[100]==255,"decoders off and DAC muted");
                check(slave.mem[3]==2,"FORCE_PLL_LOCK clear");
                check(slave.mem[2]==8'h83,"128Fs divider is /4 for 44.1kHz");
                check({slave.mem[126],slave.mem[125],slave.mem[124]}==24'h400000,"44.1kHz recommended FBDIV LSB first");
                check({slave.mem[129],slave.mem[128],slave.mem[127]}==24'h103000,"44.1kHz recommended Ni=1 No=4 LSB first");
                check(slave.writes==(PLAY_TONE ? 71 : 31),"expected register write count");
                check(reload_step==6 && slave.post_enable_loads==1 && reload_logged==1,"PLL-on LOAD commit and UART marker");
                check(pll_enable_stage==3,"digital -> VCO -> CP enable order completed");
                check(locked==1 && div_verified==1,"PLL lock and divider precheck completed");
            end else begin
                check(retry_seen==1,"fault triggers retry");
                if(PLAY_TONE && (((FAULT==3 || FAULT==4) && BAD_REG==87) || (FAULT>=13 && FAULT<=18))) begin
                    check(verified==1,"PLL verified before audio setup fault");
                    check(tone_ready==0 && stream_starts==0 && data_starts==0 && config_done==0,
                          "any final configuration failure blocks all I2S output");
                    if(FAULT==14 || FAULT==15 || FAULT==16) check(ever_dac_on==1,"DAC enable preceded later setup failure");
                    else check(ever_dac_on==0,"failed early audio setup leaves DAC off");
                    check(ever_unmuted==(FAULT==16 ? 1 : 0),"unmute only accepted before its readback failure");
                end else check(verified==0,"early fault cannot report INIT VERIFIED");
                if(FAULT==2) check(id_bad==1,"wrong chip ID detected");
                if(FAULT>=13 && FAULT<=18) begin
                    if(FAULT%2==1) check(write_nack==1,"final configuration write NACK detected");
                    else check(verify_bad==1,"final configuration readback mismatch detected");
                end
                if(FAULT==9) check(write_nack==1 && slave.writes==0 && stream_starts==0 &&
                    ever_dac_on==0 && ever_unmuted==0,"ID read NACK leaves audio stream and DAC off");
                check(!dut.audio_stream_en && !dut.audio_data_en && ws==0 && sd==0,"retry clears WS/SD and stream enable");
                if(FAULT==3) check(write_nack==1,"configuration NACK detected");
                if(FAULT==6) begin
                    check(write_nack==1 && slave.writes==29,"PLL-on LOAD falling commit NACK detected");
                    check(pll_enable_stage==3 && reload_step==5 && locked==0 && reload_logged==0 &&
                          core_gated_at_reload_nack && en==0,
                          "reload NACK keeps core gated, omits success and shuts chip down");
                end
                if(FAULT==4) check(verify_bad==1,"bad readback detected");
                if(FAULT==4 && BAD_REG==127) check(slave.writes==21 && locked==0,"divider readback error stops before PLL enable");
                if(FAULT==5) begin
                    check(lock_timeout==1,"PLL lock has a bounded timeout");
                    check(slave.writes==(LOCK_BEFORE_CORE ? 30 : 31),"expected write count for selected clock-check order");
                    if(!LOCK_BEFORE_CORE) check(core_enabled_at_timeout,"timeout was checked with core clock enabled");
                end
            end
            $display("fault=%0d address=%02x UART_bytes=%0d writes=%0d reads=%0d BCLK_edges=%0d",FAULT,ADDRESS,bytes,slave.writes,slave.reads,bck_edges);
            if(failures==0) $display("RESULT: PASS");
            else $display("RESULT: FAIL (%0d)",failures);
            $finish;
        end
    endtask
    initial begin #200; reset_n=1; end
    initial begin #(FAST ? 64'd400_000_000 : 64'd3_000_000_000); $display("RESULT: FAIL (timeout)"); $finish; end
endmodule
