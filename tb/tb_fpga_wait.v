`timescale 1ns/1ps
module tb_fpga_wait;
    parameter integer BLOCK_STAGE=1;
    reg clk=0, reset_n=0;
    always #10 clk=~clk;
    wire tx,en,bck,ws,sd,mclk,pa;
    wire [2:0] extra_sd;
    wire [27:0] low_pins;
    tri1 scl,sda;
    es9081_bclk_only_top #(.POR_CYCLES(16),.MS_CYCLES(500),
        .FPGA_RETRY_CYCLES(25000000),
        .FPGA_RESET_CYCLES(50000)) dut(
        .HCLK(clk),.hwRstn(reset_n),.UART0TXD(tx),.ES_CHIP_EN(en),.ES_BCK(bck),
        .ES_WS(ws),.ES_SD0(extra_sd[0]),.ES_SD1(extra_sd[1]),.ES_SD2(extra_sd[2]),.ES_SD3(sd),.ES_MCLK(mclk),.ES_SCL(scl),.ES_SDA(sda),.J13_LOW(low_pins),.PA_EN(pa));
    generate if(BLOCK_STAGE==1) begin
        initial force dut.u_clock.u_ref.PLL_inst.LOCK=0;
    end else if(BLOCK_STAGE==2) begin
        initial force dut.u_clock.u_audio.PLL_inst.LOCK=0;
    end else if(BLOCK_STAGE==3) begin
        initial force dut.u_clock.cal_audio=0; // calibration cannot complete, raw clock still runs
    end else begin
        initial force dut.u_clock.lock_audio=0; // raw lock sample low while the primitive can still run
    end endgenerate
    integer failures=0,reports=0,k,parsed,l_read,c_read,r_read,pulses=0;
    realtime pulse_at=0;
    reg recovered=0;
    reg [7:0] received;
    reg [511:0] line=0;
    initial begin
        #200; reset_n=1;
    end
    always @(posedge clk) if(dut.rst_n && !recovered) begin
        if(low_pins!==0) begin $display("RESULT: FAIL unused J13 pin not low");$finish;end
        if(en || dut.bus_req || ws || sd || |extra_sd) begin
            $display("RESULT: FAIL (chip or audio started before all FPGA PLLs locked)"); $finish;
        end
    end
    initial forever begin
        @(negedge tx); #(434*20/2);
        if(tx!==0) failures=failures+1;
        for(k=0;k<8;k=k+1) begin #(434*20); received[k]=tx; end
        #(434*20); if(tx!==1) failures=failures+1;
        if(received==10) begin
            $display("UART: %0s",line);
            parsed=$sscanf(line,"FPGA PLL WAIT L=%h C=%h R=%h",l_read,c_read,r_read);
            if(!recovered && $realtime>(BLOCK_STAGE==4 ? 650_000_000 : 110_000_000) && parsed==3 &&
               l_read==((BLOCK_STAGE==1) ? 0 : (BLOCK_STAGE==3 ? 3 : 1)) &&
               c_read==((BLOCK_STAGE==1) ? 0 : (BLOCK_STAGE==2 ? 1 : 3)) &&
               ((BLOCK_STAGE==4) ? r_read>0 : r_read>=0)) begin
                reports=reports+1;
                if(reports==2) begin
                    recovered=1;
                    release dut.u_clock.u_ref.PLL_inst.LOCK;
                    release dut.u_clock.cal_audio;
                    release dut.u_clock.u_audio.PLL_inst.LOCK;
                    release dut.u_clock.lock_audio;
                end
            end
            if(recovered && line=={"FPGA PLL LOCKED 11.2896MHz",8'h0D}) begin
                wait(en===1);
                if(dut.pll_lock_status!=7 || !dut.bclk_ready) failures=failures+1;
                if(BLOCK_STAGE==4 && pulses==0) failures=failures+1;
                $display("Blocked stage=%0d, verified two physical UART diagnostic lines and recovery",BLOCK_STAGE);
                if(failures==0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d)",failures);
                $finish;
            end
            line=0;
        end else line={line[503:0],received};
    end
    always @(posedge dut.u_clock.retry_reset) if(dut.u_clock.ready_ref) begin
        pulses=pulses+1; pulse_at=$realtime;
    end
    always @(negedge dut.u_clock.retry_reset) if(pulse_at!=0) begin
        if($realtime-pulse_at<(50000)*20) failures=failures+1;
        pulse_at=0;
    end
    initial begin #900_000_000; $display("RESULT: FAIL FPGA wait timeout"); $finish; end
endmodule
