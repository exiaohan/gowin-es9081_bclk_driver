`timescale 1ns/1ps
module tb_i2c_errors;
    reg clk=0,rst_n=0,req=0,hold_scl=0,hold_sda=0;
    always #10 clk=~clk;
    tri1 scl,sda;
    wire scl_rel,sda_rel,done;
    wire [7:0] data;
    wire [1:0] error;
    wire [2:0] phase;
    assign scl=(hold_scl || !scl_rel) ? 0 : 1'bz;
    assign sda=(hold_sda || !sda_rel) ? 0 : 1'bz;
    i2c_register #(.PHASE_CYCLES(8),.START_CYCLES(8),.STRETCH_CYCLES(128)) dut(
        .clk(clk),.rst_n(rst_n),.req(req),.probe(1'b1),.rd(1'b0),.addr(7'h48),
        .reg_addr(8'd0),.wr_data(8'd0),.done(done),.rd_data(data),
        .error(error),.fail_phase(phase),.scl_rel(scl_rel),.sda_rel(sda_rel),
        .scl_in(scl),.sda_in(sda));
    integer failures=0;
    task run_probe;
        input [1:0] expected_error;
        begin
            @(negedge clk); req=1;
            @(negedge clk); req=0;
            wait(done);
            if(error!==expected_error) begin
                $display("FAIL expected error=%0d actual=%0d",expected_error,error);
                failures=failures+1;
            end
            repeat(5) @(negedge clk);
        end
    endtask
    initial begin
        repeat(5) @(negedge clk); rst_n=1;
        hold_scl=1; run_probe(3);
        hold_scl=0; hold_sda=1; run_probe(2);
        hold_sda=0; run_probe(1);
        if(failures==0) $display("RESULT: PASS");
        else $display("RESULT: FAIL I2C error paths=%0d",failures);
        $finish;
    end
    initial begin #1_000_000; $display("RESULT: FAIL I2C error timeout"); $finish; end
endmodule
