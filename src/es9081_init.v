`timescale 1ns/1ps
// ES9081 v0.3: v10 PLL setup, all I2C configuration before I2S playback.
// Tone mode performs one E0/EA/EB status snapshot after 20ms of playback.
// PLL enable delays are engineering defaults, not a vendor-certified sequence.
module es9081_init #(
    parameter integer MS_CYCLES=50000,
    parameter integer MONITOR_MS=1000,
    parameter integer PLL_LOCK_TIMEOUT_MS=500, PLL_POLL_MS=10,
    parameter integer LOCK_BEFORE_CORE=0, PLAY_TONE=1
) (
    input wire clk, rst_n, bclk_ready,
    input wire [2:0] fpga_locks, fpga_clocks,
    input wire [7:0] fpga_retries,
    input wire [22:0] period49,period3528,periodbclk,
    input wire [2:0] period_valid,
    output reg chip_en,
    output reg audio_stream_en, audio_data_en,
    output reg bus_req, bus_probe, bus_rd,
    output reg [6:0] bus_addr,
    output reg [7:0] bus_reg, bus_value,
    input wire bus_done,
    input wire [7:0] bus_data,
    input wire [1:0] bus_error,
    input wire [2:0] bus_fail_phase,
    output reg log_req,
    output reg [4:0] log_type,
    output reg [7:0] log_a,log_b,log_c,
    input wire log_busy,log_done
);
    localparam BOOT=0, MODE=1, RESET_LOW=2, ENABLE=3, PROBE=4, PROBE_R=5,
        ID=6, ID_R=7, CFG=8, CFG_R=9, CFG_NEXT=10, CFG_DONE=11,
        VERIFY=12, VERIFY_R=13, VERIFY_NEXT=14, VERIFIED=15,
        MONITOR=16, STATUS_A=17, STATUS_AR=18, STATUS_B=19, STATUS_BR=20,
        STATUS_C=21, STATUS_CR=22, STATUS_LOG=23, PLL_LOG=24,
        FAIL=25, RETRY=26, BUS_WAIT=27, LOG_ACCEPT=28, LOG_WAIT=29, DELAY=30, WAIT_CLOCK=31, PREVERIFY=32, PREVERIFY_R=33,
        PREVERIFY_NEXT=34, PREOK=35, SETTLE=36, LOCK_BEGIN=37,
        LOCK_READ=38, LOCK_R=39, CLOCK_READY=40, FINAL_LOCK=41,
        FINAL_LOCK_R=42, FPGA_LOSS=43,
        AUDIO_CFG=44, AUDIO_CFG_R=45, AUDIO_CFG_NEXT=46,
        AUDIO_VERIFY=47, AUDIO_VERIFY_R=48, AUDIO_VERIFY_NEXT=49,
        DAC_ON=56, DAC_ON_R=57, DAC_CHECK=58, DAC_CHECK_R=59,
        UNMUTE=60, UNMUTE_R=61, UNMUTE_CHECK=62, UNMUTE_CHECK_R=63, TONE_READY=64,
        DECODE_ON=77, DECODE_ON_R=78, DECODE_CHECK=79, DECODE_CHECK_R=80,
        RESYNC_RELEASE=81, RESYNC_RELEASE_R=82, RESYNC_CHECK=83, RESYNC_CHECK_R=84,
        STREAM_START=85, PLAYBACK=86, CONFIG_COMPLETE=87, FPGA_FREQ1=88, FPGA_FREQ2=89, FPGA_FREQ3=90, ONCE_DELAY=91, ONCE_READ=92, ONCE_R=93, ONCE_DONE=94, ONCE_FAIL=95;
    reg [6:0] state, bus_ret, log_ret, delay_ret;
    reg [31:0] delay_cycles;
    reg [31:0] fpga_wait_cycles;
    reg [22:0] report49,report3528,reportbclk;
    reg [2:0] report_valid;
    reg [31:0] settle_cycles, lock_cycles;
    reg [1:0] lock_good;
    reg [6:0] lock_ret;
    reg [7:0] audio_reg, audio_value;
    reg [5:0] index;
    reg [7:0] retries;
    reg [7:0] status224,status234,status235;
    reg lock_known, last_lock;
    reg post_read_active;
    reg [1:0] post_index;
    reg [7:0] reg_num, reg_value, reg_delay;
    reg [7:0] check_num, check_value;

    // Multi-byte fields MUST be written LSB to MSB (datasheet p54).
    // v18 completes decoder/DAC/unmute writes and readback while WS/SD remain low.
    // TDM8: Fin=11.2896 MHz, Ni=1, Nfb=8, No=4 -> Fvco=90.3168, Fout=22.5792 MHz.
    // Ni raw=0 follows the (n+1) formula; the p99 'reserved' label conflicts
    // with p44's Ni=1 example. Keep this ambiguity documented.
    always @* begin
        reg_num=0; reg_value=0; reg_delay=0;
        case(index)
             0: begin reg_num=0;   reg_value={2'b00,bus_addr[1:0],4'b0000}; end // keep address
             1: begin reg_num=1;   reg_value=8'h00; end // all audio decoders off
             2: begin reg_num=2;   reg_value=8'h83; end // 22.5792M /4 = 128*44.1k
             3: begin reg_num=3;   reg_value=8'h02; end // detect ON, FORCE_LOCK OFF
             4: begin reg_num=5;   reg_value=8'h24; end // slave, preserve reserved
             5: begin reg_num=6;   reg_value=8'h87; end // decoder held resync
             6: begin reg_num=7;   reg_value=8'hC0; end // keep BCK/WS monitors
             7: begin reg_num=100; reg_value=8'hFF; end // mute all channels
             8: begin reg_num=121; reg_value=8'h28; end // DCLK PLL ref, core gated
             9: begin reg_num=122; reg_value=8'h30; end // PLL blocks off
            10: begin reg_num=123; reg_value=8'h0E; reg_delay=20; end
            11: begin reg_num=130; reg_value=8'h40; end // default VCO band
            12: begin reg_num=124; reg_value=8'h00; end
            13: begin reg_num=125; reg_value=8'h00; end
            14: begin reg_num=126; reg_value=8'h40; end // FBDIV=0x400000
            15: begin reg_num=127; reg_value=8'h00; end // Ni raw=0 -> /1
            16: begin reg_num=128; reg_value=8'h32; end // No raw=3, LOAD=1
            17: begin reg_num=129; reg_value=8'h10; end // static phase, commit
            18: begin reg_num=127; reg_value=8'h00; end
            19: begin reg_num=128; reg_value=8'h30; end // LOAD=0
            20: begin reg_num=129; reg_value=8'h10; end // commit falling LOAD
            21: begin reg_num=122; reg_value=8'h33; reg_delay=1; end // digital/circuit, CP and VCO off
            22: begin reg_num=122; reg_value=8'h37; reg_delay=1; end // enable VCO, CP still off
            23: begin reg_num=122; reg_value=8'h3F; reg_delay=1; end // CP last; settle before reloading
            // Repeat LOAD 1 -> 0 with PLL fully on, core clock still gated.
            24: begin reg_num=127; reg_value=8'h00; end
            25: begin reg_num=128; reg_value=8'h32; end // LOAD=1
            26: begin reg_num=129; reg_value=8'h10; end // commit LSB to MSB
            27: begin reg_num=127; reg_value=8'h00; end
            28: begin reg_num=128; reg_value=8'h30; end // LOAD=0
            29: begin reg_num=129; reg_value=8'h10; end // commit falling LOAD; lock budget starts
            30: begin reg_num=121; reg_value=8'h2D; reg_delay=20; end // core from PLL
        endcase
    end
    // Check the final committed values, including all multi-byte PLL fields.
    always @* begin
        check_num=0; check_value=0;
        case(index)
             0: begin check_num=0; check_value={2'b00,bus_addr[1:0],4'b0000}; end
             1: begin check_num=1; check_value=8'h00; end
             2: begin check_num=2; check_value=8'h83; end
             3: begin check_num=3; check_value=8'h02; end
             4: begin check_num=5; check_value=8'h24; end
             5: begin check_num=6; check_value=8'h87; end
             6: begin check_num=7; check_value=8'hC0; end
             7: begin check_num=100; check_value=8'hFF; end
             8: begin check_num=121; check_value=8'h2D; end
             9: begin check_num=122; check_value=8'h3F; end
            10: begin check_num=123; check_value=8'h0E; end
            11: begin check_num=130; check_value=8'h40; end
            12: begin check_num=124; check_value=8'h00; end
            13: begin check_num=125; check_value=8'h00; end
            14: begin check_num=126; check_value=8'h40; end
            15: begin check_num=127; check_value=8'h00; end
            16: begin check_num=128; check_value=8'h30; end
            17: begin check_num=129; check_value=8'h10; end
        endcase
    end
    // One TDM8 line DATA5 maps slots 0..7 independently to CH1..8.
    // 1 - 0.5*0x20 = -15 dB; PCM itself is full scale (no double attenuation).
    always @* begin
        audio_reg=0; audio_value=0;
        case(index)
            0: begin audio_reg=8'd8; audio_value=8'h60; end
            1: begin audio_reg=8'd9; audio_value=8'h61; end
            2: begin audio_reg=8'd10; audio_value=8'h62; end
            3: begin audio_reg=8'd11; audio_value=8'h63; end
            4: begin audio_reg=8'd12; audio_value=8'h64; end
            5: begin audio_reg=8'd13; audio_value=8'h65; end
            6: begin audio_reg=8'd14; audio_value=8'h66; end
            7: begin audio_reg=8'd15; audio_value=8'h67; end
            8: begin audio_reg=8'd49; audio_value=8'h00; end
            9: begin audio_reg=8'd51; audio_value=8'h1F; end
            10: begin audio_reg=8'd72; audio_value=8'h09; end
            11: begin audio_reg=8'd73; audio_value=8'h00; end
            12: begin audio_reg=8'd74; audio_value=8'h00; end
            13: begin audio_reg=8'd75; audio_value=8'hE0; end
            14: begin audio_reg=8'd86; audio_value=8'h00; end
            15: begin audio_reg=8'd87; audio_value=8'h20; end
            16: begin audio_reg=8'd88; audio_value=8'h20; end
            17: begin audio_reg=8'd89; audio_value=8'h20; end
            18: begin audio_reg=8'd90; audio_value=8'h20; end
            19: begin audio_reg=8'd91; audio_value=8'h20; end
            20: begin audio_reg=8'd92; audio_value=8'h20; end
            21: begin audio_reg=8'd93; audio_value=8'h20; end
            22: begin audio_reg=8'd94; audio_value=8'h20; end
            23: begin audio_reg=8'd95; audio_value=8'h00; end
            24: begin audio_reg=8'd96; audio_value=8'h00; end
            25: begin audio_reg=8'd97; audio_value=8'h00; end
            26: begin audio_reg=8'd98; audio_value=8'h00; end
            27: begin audio_reg=8'd99; audio_value=8'h00; end
            28: begin audio_reg=8'd101; audio_value=8'h23; end
            29: begin audio_reg=8'd102; audio_value=8'h04; end
            30: begin audio_reg=8'd103; audio_value=8'h04; end
            31: begin audio_reg=8'd104; audio_value=8'h00; end
            32: begin audio_reg=8'd105; audio_value=8'h00; end
            33: begin audio_reg=8'd7; audio_value=8'hC6; end
            34: begin audio_reg=8'd1; audio_value=8'h00; end // hold decoder off during routing/volume setup
            35: begin audio_reg=8'd6; audio_value=8'h87; end // release resync in final I2C setup
        endcase
    end
    task message;
        input [4:0] kind;
        input [7:0] a,b,c;
        input [6:0] return_to;
        begin
            log_type<=kind; log_a<=a; log_b<=b; log_c<=c;
            log_req<=1; log_ret<=return_to; state<=LOG_ACCEPT;
        end
    endtask
    task transaction;
        input read_op, probe_op;
        input [7:0] reg_index, value;
        input [6:0] return_to;
        begin
            bus_rd<=read_op; bus_probe<=probe_op; bus_reg<=reg_index;
            bus_value<=value; bus_req<=1; bus_ret<=return_to; state<=BUS_WAIT;
        end
    endtask
    task wait_ms;
        input [15:0] count;
        input [6:0] return_to;
        begin delay_cycles<=count*MS_CYCLES; delay_ret<=return_to; state<=DELAY; end
    endtask
    // Diagnose silent pre-I2C waiting once per second, including during UART logs.
    always @(posedge clk) begin
        if(!rst_n || bclk_ready) fpga_wait_cycles<=0;
        else if(state==WAIT_CLOCK && fpga_wait_cycles>=1000*MS_CYCLES) fpga_wait_cycles<=0;
        else if(fpga_wait_cycles<1000*MS_CYCLES) fpga_wait_cycles<=fpga_wait_cycles+1'b1;
    end
    // Deadlines start on the I2C completion edge and run during UART logging.
    // Logging may extend an interval, but cannot shorten the required settling time.
    always @(posedge clk) begin
        if (!rst_n) begin settle_cycles<=0; lock_cycles<=0; end
        else begin
            if (settle_cycles!=0) settle_cycles<=settle_cycles-1'b1;
            if (lock_cycles!=0) lock_cycles<=lock_cycles-1'b1;
            if (state==BUS_WAIT && bus_done && bus_error==0 && bus_ret==CFG_R) begin
                settle_cycles<=(reg_delay==20) ? (20*MS_CYCLES) :
                               (reg_delay==1 ? MS_CYCLES : 0);
                if(index==29) lock_cycles<=PLL_LOCK_TIMEOUT_MS*MS_CYCLES; // final LOAD commit completes
            end
        end
    end
    task advance_config;
        begin
            if(index==20) begin index<=12; state<=PREVERIFY; end
            else if(index==29) begin
                index<=30;
                if(LOCK_BEFORE_CORE) begin lock_ret<=CFG; message(24,0,0,0,LOCK_BEGIN); end
                else message(24,0,0,0,CFG);
            end else if(index==30) begin
                if(LOCK_BEFORE_CORE) state<=CFG_DONE;
                else begin lock_ret<=CFG_DONE; state<=LOCK_BEGIN; end
            end else begin index<=index+1'b1; state<=CFG; end
        end
    endtask
    always @(posedge clk) begin
        if (!rst_n) begin
            report49<=0; report3528<=0; reportbclk<=0; report_valid<=0;
            state<=BOOT; bus_ret<=0; log_ret<=0; delay_ret<=0; delay_cycles<=0; lock_good<=0; lock_ret<=0;
            chip_en<=0; audio_stream_en<=0; audio_data_en<=0; bus_req<=0; bus_probe<=0; bus_rd<=0; bus_addr<=7'h48;
            bus_reg<=0; bus_value<=0; log_req<=0; log_type<=0;
            log_a<=0; log_b<=0; log_c<=0; index<=0; retries<=0;
            status224<=0; status234<=0; status235<=0;
            lock_known<=0; last_lock<=0; post_read_active<=0; post_index<=0;
        end else begin
            bus_req<=0;
            if(!bclk_ready && chip_en) begin
                chip_en<=0; audio_stream_en<=0; audio_data_en<=0; post_read_active<=0; post_index<=0; log_req<=0; state<=FPGA_LOSS;
            end else case (state)
                FPGA_LOSS: if(!log_busy) message(22,0,0,0,FAIL);
                BOOT: message(0,0,0,0,MODE);
                MODE: begin message(1,0,0,0,WAIT_CLOCK); end
                WAIT_CLOCK: if(bclk_ready) message(21,0,0,0,RESET_LOW);
                            else if(fpga_wait_cycles>=1000*MS_CYCLES) begin
                                report49<=period49; report3528<=period3528; reportbclk<=periodbclk; report_valid<=period_valid;
                                message(26,{5'd0,fpga_locks},{5'd0,fpga_clocks},fpga_retries,FPGA_FREQ1);
                            end
                FPGA_FREQ1: message(27,{!report_valid[0],report49[22:16]},report49[15:8],report49[7:0],FPGA_FREQ2);
                FPGA_FREQ2: message(28,{!report_valid[1],report3528[22:16]},report3528[15:8],report3528[7:0],FPGA_FREQ3);
                FPGA_FREQ3: message(30,{!report_valid[2],reportbclk[22:16]},reportbclk[15:8],reportbclk[7:0],WAIT_CLOCK);
                RESET_LOW: begin
                    chip_en<=0; audio_stream_en<=0; audio_data_en<=0; bus_addr<=7'h48; index<=0; lock_known<=0;
                    wait_ms(10,ENABLE);
                end
                ENABLE: begin chip_en<=1; wait_ms(20,PROBE); end
                PROBE: transaction(0,1,0,0,PROBE_R);
                PROBE_R: begin
                    if (bus_error==0) message(2,{bus_addr,1'b0},0,0,ID);
                    else if (bus_error==1) begin
                        if (bus_addr==7'h4B) message(3,{bus_addr,1'b0},0,0,FAIL);
                        else begin
                            bus_addr<=bus_addr+1'b1;
                            message(3,{bus_addr,1'b0},0,0,PROBE);
                        end
                    end else message(bus_error==3 ? 15 : 14,0,0,0,FAIL);
                end
                ID: transaction(1,0,225,0,ID_R);
                ID_R: if (bus_data==8'h73) message(4,bus_data,0,0,CFG);
                      else message(5,bus_data,0,0,FAIL);
                CFG: transaction(0,0,reg_num,reg_value,CFG_R);
                CFG_R: message(6,reg_num,reg_value,0,CFG_NEXT);
                CFG_NEXT: if(settle_cycles!=0) state<=SETTLE; else advance_config;
                SETTLE: if(settle_cycles==0) advance_config;
                PREVERIFY: transaction(1,0,check_num,0,PREVERIFY_R);
                PREVERIFY_R: if(bus_data==check_value) message(16,check_num,bus_data,0,PREVERIFY_NEXT);
                             else message(17,check_num,check_value,bus_data,FAIL);
                PREVERIFY_NEXT: if(index==17) state<=PREOK;
                                else begin index<=index+1'b1; state<=PREVERIFY; end
                PREOK: begin index<=21; message(19,0,0,0,CFG); end
                LOCK_BEGIN: begin lock_good<=0; wait_ms(PLL_POLL_MS,LOCK_READ); end
                LOCK_READ: transaction(1,0,224,0,LOCK_R);
                LOCK_R: begin
                    status224<=bus_data;
                    if(lock_cycles==0) message(20,bus_data,0,0,FAIL);
                    else if(bus_data[0] && lock_good==2) begin
                        lock_known<=1; last_lock<=1;
                        message(10,0,0,0,lock_ret);
                    end else begin
                        lock_good<=bus_data[0] ? lock_good+2'd1 : 2'd0;
                        wait_ms(PLL_POLL_MS,LOCK_READ);
                    end
                end
                CFG_DONE: begin index<=0; message(8,0,0,0,VERIFY); end
                VERIFY: transaction(1,0,check_num,0,VERIFY_R);
                VERIFY_R: if (bus_data==check_value) message(16,check_num,bus_data,0,VERIFY_NEXT);
                          else message(17,check_num,check_value,bus_data,FAIL);
                VERIFY_NEXT: if (index==17) state<=FINAL_LOCK;
                             else begin index<=index+1'b1; state<=VERIFY; end
                FINAL_LOCK: transaction(1,0,224,0,FINAL_LOCK_R);
                FINAL_LOCK_R: if(bus_data[0]) state<=VERIFIED;
                              else message(11,0,0,0,FAIL);
                VERIFIED: message(12,0,0,0,CLOCK_READY);
                CLOCK_READY: if(PLAY_TONE) begin index<=0; state<=AUDIO_CFG; end
                             else message(23,0,0,0,STATUS_A);
                AUDIO_CFG: transaction(0,0,audio_reg,audio_value,AUDIO_CFG_R);
                AUDIO_CFG_R: message(6,audio_reg,audio_value,0,AUDIO_CFG_NEXT);
                AUDIO_CFG_NEXT: if(index==35) begin index<=0; state<=AUDIO_VERIFY; end
                                else begin index<=index+1'b1; state<=AUDIO_CFG; end
                AUDIO_VERIFY: transaction(1,0,audio_reg,0,AUDIO_VERIFY_R);
                AUDIO_VERIFY_R: if(bus_data==audio_value) message(16,audio_reg,bus_data,0,AUDIO_VERIFY_NEXT);
                                else message(17,audio_reg,audio_value,bus_data,FAIL);
                AUDIO_VERIFY_NEXT: if(index==35) state<=DECODE_ON;
                                   else begin index<=index+1'b1; state<=AUDIO_VERIFY; end
                DECODE_ON: transaction(0,0,1,8'h10,DECODE_ON_R);
                DECODE_ON_R: message(6,1,8'h10,0,DECODE_CHECK);
                DECODE_CHECK: transaction(1,0,1,0,DECODE_CHECK_R);
                DECODE_CHECK_R: if(bus_data==8'h10) message(16,1,bus_data,0,RESYNC_RELEASE);
                               else message(17,1,8'h10,bus_data,FAIL);
                RESYNC_RELEASE: transaction(0,0,6,8'h07,RESYNC_RELEASE_R);
                RESYNC_RELEASE_R: message(6,6,8'h07,0,RESYNC_CHECK);
                RESYNC_CHECK: transaction(1,0,6,0,RESYNC_CHECK_R);
                RESYNC_CHECK_R: if(bus_data==8'h07) message(16,6,bus_data,0,DAC_ON);
                                else message(17,6,8'h07,bus_data,FAIL);
                DAC_ON: transaction(0,0,0,{2'b00,bus_addr[1:0],4'b0001},DAC_ON_R);
                DAC_ON_R: message(6,0,{2'b00,bus_addr[1:0],4'b0001},0,DAC_CHECK);
                DAC_CHECK: transaction(1,0,0,0,DAC_CHECK_R);
                DAC_CHECK_R: if(bus_data=={2'b00,bus_addr[1:0],4'b0001}) wait_ms(100,UNMUTE);
                             else message(17,0,{2'b00,bus_addr[1:0],4'b0001},bus_data,FAIL);
                UNMUTE: transaction(0,0,100,0,UNMUTE_R);
                UNMUTE_R: message(6,100,0,0,UNMUTE_CHECK);
                UNMUTE_CHECK: transaction(1,0,100,0,UNMUTE_CHECK_R);
                UNMUTE_CHECK_R: if(bus_data==0) message(16,100,bus_data,0,CONFIG_COMPLETE);
                               else message(17,100,0,bus_data,FAIL);
                CONFIG_COMPLETE: message(31,0,0,0,STREAM_START);
                STREAM_START: begin
                    audio_stream_en<=1; audio_data_en<=1; post_read_active<=0; post_index<=0;
                    message(29,0,0,0,TONE_READY);
                end
                TONE_READY: message(25,0,0,0,ONCE_DELAY);
                ONCE_DELAY: wait_ms(20,ONCE_READ);
                ONCE_READ: begin
                    post_read_active<=1;
                    transaction(1,0,(post_index==0 ? 8'd224 : (post_index==1 ? 8'd234 : 8'd235)),0,ONCE_R);
                end
                ONCE_R: begin
                    case(post_index)
                        0: status224<=bus_data;
                        1: status234<=bus_data;
                        2: status235<=bus_data;
                    endcase
                    if(post_index==2) state<=ONCE_DONE;
                    else begin post_index<=post_index+1'b1; state<=ONCE_READ; end
                end
                ONCE_DONE: begin
                    post_read_active<=0;
                    message(9,status224,status234,status235,PLAYBACK);
                end
                ONCE_FAIL: begin
                    post_read_active<=0;
                    if(bus_error==1) message(18,bus_reg,bus_value,{5'd0,bus_fail_phase},PLAYBACK);
                    else message(bus_error==3 ? 15 : 14,bus_reg,0,0,PLAYBACK);
                end
                PLAYBACK: begin end // one snapshot finished; continuous audio, no periodic polling
                STATUS_A: transaction(1,0,224,0,STATUS_AR);
                STATUS_AR: begin status224<=bus_data; state<=STATUS_B; end
                STATUS_B: transaction(1,0,234,0,STATUS_BR);
                STATUS_BR: begin status234<=bus_data; state<=STATUS_C; end
                STATUS_C: transaction(1,0,235,0,STATUS_CR);
                STATUS_CR: begin status235<=bus_data; state<=STATUS_LOG; end
                STATUS_LOG: message(9,status224,status234,status235,PLL_LOG);
                PLL_LOG: begin
                    if (!lock_known || last_lock!=status224[0]) begin
                        message(status224[0] ? 10 : 11,0,0,0,MONITOR);
                        lock_known<=1; last_lock<=status224[0];
                    end else state<=MONITOR;
                end
                MONITOR: wait_ms(MONITOR_MS,STATUS_A);
                FAIL: begin audio_stream_en<=0; audio_data_en<=0; post_read_active<=0; post_index<=0; chip_en<=0; message(13,retries,0,0,RETRY); end
                RETRY: begin retries<=retries+1'b1; wait_ms(1000,WAIT_CLOCK); end
                BUS_WAIT: if (bus_done) begin
                    if (bus_error!=0 && !bus_probe) begin
                        if(post_read_active) state<=ONCE_FAIL;
                        else if (bus_error==1) message(18,bus_reg,bus_value,{5'd0,bus_fail_phase},FAIL);
                        else message(bus_error==3 ? 15 : 14,bus_reg,0,0,FAIL);
                    end else state<=bus_ret;
                end
                LOG_ACCEPT: if (log_busy) begin log_req<=0; state<=LOG_WAIT; end
                LOG_WAIT: if (log_done) state<=log_ret;
                DELAY: if(delay_cycles<=1) state<=delay_ret;
                       else delay_cycles<=delay_cycles-1'b1;
                default: state<=RESET_LOW;
            endcase
        end
    end
endmodule
