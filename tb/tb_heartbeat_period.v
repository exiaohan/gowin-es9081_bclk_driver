`timescale 1ns/1ps
module tb_heartbeat_period;
    reg clk=0,reset=1,beat=0,blank=0,running=1;
    always #10 clk=~clk;
    always #1000 if(running) beat=~beat;
    wire [22:0] period;
    wire valid;
    integer failures=0;
    heartbeat_period #(.MAX_CYCLES(100)) dut(.clk(clk),.reset(reset),.beat(beat),.blank(blank),.period(period),.valid(valid));
    initial begin
        #100; reset=0;
        wait(valid); @(negedge clk); if(period!=50) failures=failures+1;
        blank=1; repeat(5) @(negedge clk); blank=0;
        if(valid) failures=failures+1;
        @(beat); repeat(2) @(negedge clk); if(valid) failures=failures+1;
        @(beat); repeat(2) @(negedge clk); if(!valid || period!=50) failures=failures+1;
        running=0; #2500; if(valid) failures=failures+1;
        reset=1; #40; reset=0; running=1;
        wait(valid); if(period!=50) failures=failures+1;
        $display("Reference period meter: counts, reset-blank invalidation, timeout and recovery checked");
        if(failures==0) $display("RESULT: PASS"); else $display("RESULT: FAIL period errors=%0d",failures);
        $finish;
    end
    initial begin #15000; $display("RESULT: FAIL period timeout"); $finish; end
endmodule
