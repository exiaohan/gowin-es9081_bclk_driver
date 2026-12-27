// 115200 8N1 UART transmitter (transmit only).
// One byte is accepted while `ready` is high; `wr` is a single-cycle strobe.
`timescale 1ns / 1ps
module uart_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr,
    input  wire [7:0] data,
    output wire       ready,
    output reg        txd
);
    localparam integer DIV = (CLK_HZ + (BAUD / 2)) / BAUD;

    reg [15:0] div;
    reg [3:0]  bitn;
    reg [9:0]  sh;
    reg        busy;

    assign ready = ~busy;

    always @(posedge clk) begin
        if (!rst_n) begin
            txd  <= 1'b1;
            busy <= 1'b0;
            div  <= 16'd0;
            bitn <= 4'd0;
            sh   <= 10'h3ff;
        end else if (!busy) begin
            txd <= 1'b1;
            div <= 16'd0;
            bitn <= 4'd0;
            if (wr) begin
                sh   <= {1'b1, data, 1'b0}; // stop, data[7:0], start
                busy <= 1'b1;
                txd  <= 1'b0;               // start bit
            end
        end else begin
            if (div == (DIV - 1)) begin
                div <= 16'd0;
                if (bitn == 4'd9) begin
                    busy <= 1'b0;
                    txd  <= 1'b1;
                    bitn <= 4'd0;
                end else begin
                    bitn <= bitn + 4'd1;
                    txd  <= sh[bitn + 4'd1];
                end
            end else begin
                div <= div + 16'd1;
            end
        end
    end
endmodule
