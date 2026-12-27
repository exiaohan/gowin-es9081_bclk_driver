`timescale 1ns/1ps
module tb_tone_serial;
    reg bclk=0,reset_n=0;
    always #44.288548753 bclk=~bclk;
    wire ws;
    wire [3:0] sd;
    es9081_tone dut(.bclk(bclk),.reset_n(reset_n),.data_enable(1'b1),.ws(ws),.sd(sd));
    integer failures=0,frames=0,bits=0,ch=0,words=0,pulses=0;
    integer expected,actual,phase,k;
    reg started=0,prev_ws=0;
    reg [31:0] shift=0;
    real ideal,angle,measured,error;
    real sum_s[0:7],sum_c[0:7];
    realtime prev_frame=0;
    always @(ws or sd) if(reset_n && dut.release_sync[1]) begin
        #0.001;
        if(bclk!==0) begin failures=failures+1;$display("FAIL TDM8 pins changed away from BCLK falling edge");end
    end
    always @(posedge bclk) if(reset_n) begin
        if(sd[2:0]!==0 || (ws && prev_ws)) begin failures=failures+1;$display("FAIL unused data pins or WS pulse width");end
        if(ws && !prev_ws) pulses=pulses+1;
        if(!started) begin
            // The first frame is muted while data_enable crosses and arms at a boundary.
            if(ws && !prev_ws && pulses==2) begin started=1;bits=0;ch=0;end
        end else begin
            if(ws!==((ch==7) && (bits==31))) begin failures=failures+1;$display("FAIL TDM8 frame synchronization at CH%0d bit%0d",ch+1,bits);end
            shift={shift[30:0],sd[3]};
            if(bits==31) begin
                words=words+1;phase=(frames+1)%441;
                angle=6.283185307179586*10.0*phase/441.0;
                ideal=8388607.0*$sin(angle+ch*0.7853981633974483);
                expected=(ideal>=0) ? $rtoi(ideal+0.5) : $rtoi(ideal-0.5);
                actual=$signed(shift)>>>8;
                if(actual!=expected || shift[7:0]!=0) begin
                    failures=failures+1;$display("FAIL TDM8 CH%0d n=%0d actual=%0d expected=%0d pad=%h",ch+1,phase,actual,expected,shift[7:0]);
                end
                sum_s[ch]=sum_s[ch]+actual*$sin(angle);
                sum_c[ch]=sum_c[ch]+actual*$cos(angle);
                if(ch==7) begin
                    if(prev_frame!=0 && ($realtime-prev_frame<22675.0 || $realtime-prev_frame>22677.0)) begin failures=failures+1;$display("FAIL sample-rate period");end
                    prev_frame=$realtime;frames=frames+1;ch=0;
                end else ch=ch+1;
                bits=0;
            end else bits=bits+1;
        end
        prev_ws=ws;
        if(frames==882) begin
            for(k=0;k<8;k=k+1) begin
                measured=$atan2(sum_c[k],sum_s[k])*180.0/3.141592653589793;
                if(measured<0) measured=measured+360.0;
                error=measured-k*45.0;
                if(error>180) error=error-360.0;
                if(error< -180) error=error+360.0;
                if(error>0.00001 || error< -0.00001) failures=failures+1;
                $display("CH%0d DFT phase=%0.6f degrees, target=%0d",k+1,measured,k*45);
            end
            reset_n=0;#1;
            if(ws!==0 || sd!==0) failures=failures+1;
            $display("Decoded %0d frames/%0d words on DATA5 TDM8: 44.1kHz, 1kHz, 24-bit PCM, 256 BCLK/frame, 1-clock positive WS pulse/delay, CH1..8=0/45/90/135/180/225/270/315deg",frames,words);
            if(failures==0) $display("RESULT: PASS");else $display("RESULT: FAIL errors=%0d",failures);
            $finish;
        end
    end
    initial begin for(k=0;k<8;k=k+1) begin sum_s[k]=0;sum_c[k]=0;end #1000;reset_n=1;end
    initial begin #25_000_000;$display("RESULT: FAIL TDM8 timeout");$finish;end
endmodule
