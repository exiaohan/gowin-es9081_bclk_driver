`timescale 1ns/1ps
// Functional check of the routed audio cone, including inferred pROMs and pads.
// Clock/enable/reset are isolated from initialization; no SDF timing simulation.
module tb_postroute_phase;
    reg bclk=0,tone_reset_n=0;
    always #44.288548753 bclk=~bclk;
    wire ws,ref_ws;
    wire [3:0] sd,ref_sd;
    wire [27:0] low_pins;
    tri1 scl,sda;
    es9081_bclk_only_top dut(.HCLK(1'b0),.hwRstn(1'b0),.ES_BCK(),.ES_WS(ws),
        .ES_SD0(sd[0]),.ES_SD1(sd[1]),.ES_SD2(sd[2]),.ES_SD3(sd[3]),.ES_SCL(scl),.ES_SDA(sda),
        .UART0TXD(),.ES_CHIP_EN(),.ES_MCLK(),.PA_EN(),.J13_LOW(low_pins));
    es9081_tone reference(.bclk(bclk),.reset_n(tone_reset_n),.data_enable(1'b1),.ws(ref_ws),.sd(ref_sd));
    integer edges=0,failures=0;
    initial begin
        force dut.ES_BCK_d=bclk;
        force dut.audio_stream_en_Z=1'b1;
        force dut.\audio_output.u_tone/n231_5 = !tone_reset_n;
        #1000;tone_reset_n=1;
    end
    always @(posedge bclk) if(tone_reset_n) begin
        #1;
        edges=edges+1;
        if(ws!==ref_ws || sd!==ref_sd || low_pins!==0) begin
            if(failures<10) $display("FAIL routed phase pins at edge %0d WS=%b/%b SD=%b/%b",edges,ws,ref_ws,sd,ref_sd);
            failures=failures+1;
        end
        if(edges==226400) begin
            if(failures==0) $display("RESULT: PASS routed pROM and all TDM8 physical outputs match verified RTL for 226400 BCLK cycles");
            else $display("RESULT: FAIL routed audio mismatches=%0d",failures);
            $finish;
        end
    end
    initial begin #21_000_000;$display("RESULT: FAIL routed phase timeout");$finish;end
endmodule
