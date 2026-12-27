`timescale 1ns/1ps
// Reference: Tang_M1_SD32_FAT32 audio PLLs and vendor PLL_INIT, copied unchanged.
// 50 -> 33.6 -> 22.5792 MHz (21 / 31.25 each), then dedicated CLKDIV /2.
module bclk_pll #(
    parameter integer QUALIFY_CYCLES=100000,
    parameter integer RETRY_CYCLES=25000000,
    parameter integer RESET_CYCLES=50000
)(input wire clkin, reset, output wire bclk, locked,
    output wire [2:0] lock_status, heartbeat, meter_reset, output reg [7:0] retry_count=0);
    wire clk_ref,clk_audio,lock_ref,lock_audio,cal_ref,cal_audio;
    wire rst_ref,rst_audio,ready_ref,ready_audio,readybclk;
    wire [5:0] icp_ref,icp_audio;
    wire [2:0] lpf_ref,lpf_audio;
    reg [31:0] capture_count=0,reset_count=0;
    wire retry_reset=(reset_count!=0);
    wire audio_reset=reset || !ready_ref || retry_reset;
    wire divider_reset=reset || !ready_audio;
    // Time out only after the upstream reference has calibrated and qualified.
    always @(posedge clkin or posedge reset) begin
        if(reset) begin capture_count<=0;reset_count<=0;retry_count<=0;end
        else if(!ready_ref) begin capture_count<=0;reset_count<=0;end
        else if(reset_count!=0) reset_count<=reset_count-1'b1;
        else if(ready_audio) capture_count<=0;
        else if(capture_count>=RETRY_CYCLES-1) begin
            capture_count<=0;reset_count<=RESET_CYCLES;
            if(retry_count!=255) retry_count<=retry_count+1'b1;
        end else capture_count<=capture_count+1'b1;
    end
    Audio_PLL_STAGE #(.INPUT_MHZ("50")) u_ref(
        .clkin(clkin),.reset(rst_ref),.lock(lock_ref),.clkout0(clk_ref),.clkout1(),.clkout2(),
        .icpsel(icp_ref),.lpfres(lpf_ref),.lpfcap(2'b00),.enclk0(1'b1),.enclk1(1'b0),.enclk2(1'b0));
    PLL_INIT #(.CLK_PERIOD(20),.MULTI_FAC(21)) init_ref(
        .CLKIN(clkin),.I_RST(reset),.PLLLOCK(lock_ref),.O_RST(rst_ref),
        .ICPSEL(icp_ref),.LPFRES(lpf_ref),.O_LOCK(cal_ref));
    pll_lock_qualifier #(.CYCLES(QUALIFY_CYCLES)) qual_ref(
        .clk(clkin),.reset(reset),.raw_lock(cal_ref),.qualified(ready_ref));
    Audio_PLL_STAGE #(.INPUT_MHZ("33.6")) u_audio(
        .clkin(clk_ref),.reset(rst_audio),.lock(lock_audio),.clkout0(clk_audio),.clkout1(),.clkout2(),
        .icpsel(icp_audio),.lpfres(lpf_audio),.lpfcap(2'b00),.enclk0(1'b1),.enclk1(1'b0),.enclk2(1'b0));
    PLL_INIT #(.CLK_PERIOD(20),.MULTI_FAC(21)) init_audio(
        .CLKIN(clkin),.I_RST(audio_reset),.PLLLOCK(lock_audio),.O_RST(rst_audio),
        .ICPSEL(icp_audio),.LPFRES(lpf_audio),.O_LOCK(cal_audio));
    pll_lock_qualifier #(.CYCLES(QUALIFY_CYCLES)) qual_audio(
        .clk(clkin),.reset(audio_reset),.raw_lock(cal_audio),.qualified(ready_audio));
    // CLKDIV is a dedicated hardware divider; every output period spans two input cycles.
    CLKDIV #( .DIV_MODE("2")) u_div2(.HCLKIN(clk_audio),.RESETN(!divider_reset),.CALIB(1'b0),.CLKOUT(bclk));
    pll_lock_qualifier #(.CYCLES(QUALIFY_CYCLES)) qual_bclk(
        .clk(clkin),.reset(divider_reset),.raw_lock(ready_audio),.qualified(readybclk));
    assign locked=ready_ref && ready_audio && readybclk;
    // L bit2 now means BOTH calibrated PLLs qualified, not a nonexistent third PLL.
    assign lock_status={ready_audio,lock_audio,lock_ref};
    assign meter_reset={divider_reset,rst_audio,rst_ref};
    pll_heartbeat diag49(.clk(clk_ref),.reset(reset),.beat(heartbeat[0]));
    pll_heartbeat diag3528(.clk(clk_audio),.reset(reset),.beat(heartbeat[1]));
    pll_heartbeat diagbclk(.clk(bclk),.reset(reset),.beat(heartbeat[2]));
endmodule

// Synchronize diagnostic-counter reset release in its own clock domain.
module pll_heartbeat(input wire clk,reset, output wire beat);
    reg [1:0] release_sync=0;
    reg [15:0] count=0;
    always @(posedge clk or posedge reset)
        if(reset) release_sync<=0;
        else release_sync<={release_sync[0],1'b1};
    always @(posedge clk)
        if(!release_sync[1]) count<=0;
        else count<=count+1'b1;
    assign beat=count[15];
endmodule

// UG306-1.0.9E p39-40: monitor LOCK continuously for at least 2ms.
// Raw LOCK loss asserts reset immediately; release/counting is synchronized to HCLK.
module pll_lock_qualifier #(parameter integer CYCLES=100000)(
    input wire clk,reset,raw_lock, output wire qualified);
    wire clear_qualifier=reset || !raw_lock;
    reg [1:0] release_sync=0;
    reg [31:0] stable_cycles=0;
    always @(posedge clk or posedge clear_qualifier) begin
        if(clear_qualifier) begin release_sync<=0; stable_cycles<=0; end
        else begin
            release_sync<={release_sync[0],1'b1};
            if(!release_sync[1]) stable_cycles<=0;
            else if(stable_cycles<CYCLES) stable_cycles<=stable_cycles+1'b1;
        end
    end
    assign qualified=(stable_cycles==CYCLES);
endmodule

// beat is a synchronized source-counter bit15: consecutive transitions span 32768 cycles.
// Period is measured in 50MHz reference cycles; blank invalidates intervals spanning reset.
module heartbeat_period #(parameter integer MAX_CYCLES=8388607)(
    input wire clk,reset,beat,blank, output reg [22:0] period=0, output reg valid=0);
    reg previous=0,seen=0,blank_seen=1;
    reg [22:0] elapsed=0;
    always @(posedge clk) begin
        if(reset) begin previous<=beat; seen<=0; blank_seen<=1; elapsed<=0; period<=0; valid<=0; end
        else begin
            previous<=beat;
            if(blank) begin blank_seen<=1; valid<=0; end
            if(beat!=previous) begin
                if(seen && !blank_seen && !blank && elapsed<MAX_CYCLES) begin period<=elapsed+1'b1; valid<=1; end
                else valid<=0;
                elapsed<=0; seen<=1; blank_seen<=blank;
            end else if(elapsed<MAX_CYCLES) elapsed<=elapsed+1'b1;
            else valid<=0;
        end
    end
endmodule
