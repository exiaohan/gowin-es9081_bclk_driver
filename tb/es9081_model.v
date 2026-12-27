`timescale 1ns/1ps
// Protocol-focused model: exact address match, real ACK/NACK, latched multi-byte
// fields, master NACK check. It does not simulate analog PLL behavior.
module es9081_model #(
    parameter [6:0] ADDRESS=7'h48,
    parameter integer FAULT=0, // 1 missing, 2 wrong ID, 3 write NACK, 4 bad readback, 5 unlocked, 6 reload NACK, 7 no audio input, 8 runtime loss, 9 ID read-address NACK
    parameter [7:0] FAULT_REG=8'd130,
    parameter integer LOCK_DELAY_NS=100000, CORE_REQUIRED=0,
    // Faults 10/11/12 inject E0 pointer NACK after WS / SD / decoder startup.
    // Faults 13/14 DAC enable NACK/readback; 15/16 unmute; 17/18 decoder.
    // Diagnostic hypothesis only: do not treat this as verified silicon behavior.
    parameter integer REQUIRE_POST_RESET_LOAD=0, REQUIRE_ENABLED_LOAD=0
) (
    input wire chip_en, scl, bclk, ws, sd,
    inout wire sda
);
    reg low=0;
    assign sda=low ? 1'b0 : 1'bz;
    reg [7:0] mem[0:255];
    reg [7:0] shadow[0:255];
    reg [7:0] sh=0, tx=0, ptr=0;
    reg [3:0] bits=0;
    reg [2:0] state=0; // 0 address, 1 pointer, 2 write, 3 read, 4 ignored
    reg active=0, selected=0, accepted=0;
    reg feedback_loaded=0;
    integer post_reset_loads=0;
    integer post_enable_loads=0;
    realtime last_bclk=0, last_ws=0, last_sd=0, pll_enabled_at=0;
    always @(posedge sd) last_sd=$realtime;
    always @(posedge ws) last_ws=$realtime;
    always @(posedge bclk) last_bclk=$realtime;
    integer i, writes=0, reads=0, nack_errors=0, starts=0, stops=0;
    function audio_valid;
        input dummy;
        begin audio_valid=(FAULT!=7 && !(FAULT==8 && mem[100]==0 && mem[0][0]) &&
            mem[1]==8'h10 && mem[6]==8'h07 && mem[7]==8'hC6 && mem[72][3] &&
            $realtime-last_ws<50000 && last_ws>0);
        end
    endfunction
    function [7:0] read_reg;
        input [7:0] a;
        begin
            case (a)
                225: read_reg=(FAULT==2) ? 8'h72 : 8'h73;
                224: read_reg=(FAULT==5 || mem[122]!=8'h3F ||
                    (REQUIRE_POST_RESET_LOAD && !feedback_loaded) ||
                    (CORE_REQUIRED && mem[121]!=8'h2D) ||
                    $realtime-last_bclk>(2.0*1000.0/11.2896) || $realtime-pll_enabled_at<LOCK_DELAY_NS ||
                    {mem[126],mem[125],mem[124]}!=24'h400000 ||
                    {mem[129],mem[128],mem[127]}!=24'h103000) ? 0 : (audio_valid(0) ? 8'h09 : 8'h01);
                234: read_reg=0; // auto FS is disabled; do not synthesize audio validity
                235: read_reg=audio_valid(0) ? 8'h80 : 8'h60; // digital model; no-input monitors invalid
                default: read_reg=((FAULT==4 && a==FAULT_REG) || (FAULT==14 && a==0 && mem[0][0]) ||
                    (FAULT==16 && a==100 && mem[100]==0) || (FAULT==18 && a==1 && mem[1]==8'h10)) ? (mem[a]^8'h01) : mem[a];
            endcase
        end
    endfunction
    initial begin
        for(i=0;i<256;i=i+1) begin mem[i]=0; shadow[i]=0; end
    end
    always @(negedge chip_en) begin
        low=0; active=0; selected=0;
        feedback_loaded=0; last_ws=0; last_sd=0;
        for(i=0;i<256;i=i+1) begin mem[i]=0; shadow[i]=0; end
    end
    always @(negedge sda) if (scl===1'b1 && chip_en) begin
        starts=starts+1; active=1; bits=0; sh=0; state=0; selected=0; low=0;
    end
    always @(posedge sda) if (scl===1'b1) begin
        stops=stops+1; active=0; low=0;
    end
    always @(posedge scl) if (active) begin
        if(bits<8 && state!=3) sh={sh[6:0],sda};
        if(bits==8 && state==3 && sda!==1'b1) nack_errors=nack_errors+1;
        bits=bits+1'b1;
    end
    always @(negedge scl) if (active) begin
        if (bits==8) begin
            if(state==0) accepted=(sh[7:1]==ADDRESS && FAULT!=1 &&
                !(FAULT==9 && sh[0] && ptr==225));
            else accepted=selected && !(state==2 && ((FAULT==13 && ptr==0 && sh[0]) ||
                (FAULT==15 && ptr==100 && sh==0) || (FAULT==17 && ptr==1 && sh==8'h10))) && !(FAULT==3 && state==2 && ptr==FAULT_REG) &&
                !(FAULT==6 && state==2 && ptr==129 && mem[122]==8'h3F && !shadow[128][1]) &&
                !(state==1 && ((FAULT==19 && sh==234 && last_ws>0) || (FAULT==20 && sh==235 && last_ws>0))) &&
                !(state==1 && sh==224 && ((FAULT==10 && last_ws>0) ||
                  (FAULT==11 && last_sd>0) || (FAULT==12 && mem[1]==8'h10 && mem[6]==7)));
            low=(state!=3) && accepted;
        end else if (bits==9) begin
            low=0; bits=0;
            case(state)
                0: begin
                    selected=accepted;
                    if(!accepted) state=4;
                    else if(sh[0]) begin
                        state=3; tx=read_reg(ptr); low=~tx[7]; tx={tx[6:0],1'b0};
                    end else state=1;
                end
                1: begin ptr=sh; state=2; end
                2: if(accepted) begin
                    shadow[ptr]=sh;
                    if(ptr==126) begin mem[124]=shadow[124]; mem[125]=shadow[125]; mem[126]=sh; end
                    else if(ptr==129) begin
                        if(mem[122][0] && mem[128][1] && !shadow[128][1]) begin
                            feedback_loaded=(!REQUIRE_ENABLED_LOAD || mem[122]==8'h3F);
                            post_reset_loads=post_reset_loads+1;
                            if(mem[122]==8'h3F) begin
                                post_enable_loads=post_enable_loads+1;
                                pll_enabled_at=$realtime; // restart modeled acquisition after live LOAD
                            end
                        end
                        mem[127]=shadow[127]; mem[128]=shadow[128]; mem[129]=sh;
                    end
                    else if(ptr==122) begin
                        if(!sh[0]) feedback_loaded=0;
                        mem[ptr]=sh;
                    end
                    else if(ptr<124 || ptr>129) mem[ptr]=sh;
                    if(ptr==122 && sh==8'h3F) pll_enabled_at=$realtime; // all blocks on, including charge pump
                    writes=writes+1;
                end
                3: begin reads=reads+1; state=4; end
            endcase
        end else if(state==3 && bits<8) begin
            low=~tx[7]; tx={tx[6:0],1'b0};
        end
    end
endmodule
