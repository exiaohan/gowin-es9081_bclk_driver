`timescale 1ns/1ps
// Register transaction layer. addr is a SEVEN-bit address (default 0x48).
// Reads use pointer write + repeated START + one byte + master NACK + STOP.
module i2c_register #(
    parameter integer PHASE_CYCLES=1000,
    parameter integer START_CYCLES=500,
    parameter integer STRETCH_CYCLES=50000
) (
    input wire clk, rst_n, req, probe, rd,
    input wire [6:0] addr,
    input wire [7:0] reg_addr, wr_data,
    output reg done,
    output reg [7:0] rd_data,
    output reg [1:0] error, // 0 OK, 1 NACK, 2 stuck SDA, 3 SCL timeout
    output reg [2:0] fail_phase,
    output wire scl_rel, sda_rel,
    input wire scl_in, sda_in
);
    localparam IDLE=0, ISSUE=1, WAIT_BYTE=2, CLEAN=3, WAIT_CLEAN=4, FINISH=5;
    reg [2:0] state, phase;
    reg is_probe, is_read;
    reg [6:0] slave;
    reg [7:0] ptr, value;
    reg go;
    reg [3:0] cmd;
    reg [7:0] din;
    wire [7:0] dout;
    wire ack, byte_done, bus_err, stretch_err, busy;
    i2c_master #(.PHASE_CYCLES(PHASE_CYCLES), .START_CYCLES(START_CYCLES),
        .STRETCH_CYCLES(STRETCH_CYCLES)) u_byte (
        .clk(clk), .rst_n(rst_n), .go(go), .cmd(cmd), .din(din),
        .dout(dout), .ack(ack), .busy(busy), .done(byte_done),
        .err_bus(bus_err), .err_stretch(stretch_err),
        .scl_rel(scl_rel), .sda_rel(sda_rel), .scl_pad(scl_in), .sda_pad(sda_in)
    );
    always @(posedge clk) begin
        if (!rst_n) begin
            state<=IDLE; phase<=0; is_probe<=0; is_read<=0; slave<=0;
            ptr<=0; value<=0; go<=0; cmd<=0; din<=0;
            done<=0; rd_data<=0; error<=0; fail_phase<=0;
        end else begin
            done<=0; go<=0;
            case (state)
                IDLE: if (req) begin
                    is_probe<=probe; is_read<=rd; slave<=addr;
                    ptr<=reg_addr; value<=wr_data; error<=0; fail_phase<=0;
                    phase<=0; state<=ISSUE;
                end
                ISSUE: begin
                    go<=1;
                    case (phase)
                        0: begin cmd<=is_probe ? 4'h7 : 4'h5; din<={slave,1'b0}; end
                        1: begin cmd<=4'h4; din<=ptr; end
                        2: begin cmd<=is_read ? 4'h5 : 4'h6;
                                 din<=is_read ? {slave,1'b1} : value; end
                        default: begin cmd<=4'hA; din<=0; end
                    endcase
                    state<=WAIT_BYTE;
                end
                WAIT_BYTE: if (byte_done) begin
                    if (bus_err || stretch_err || ((phase!=3) && !ack)) begin
                        error<=stretch_err ? 3 : (bus_err ? 2 : 1);
                        fail_phase<=phase;
                        state<=CLEAN;
                    end else if (is_probe || (!is_read && phase==2) || phase==3) begin
                        if (phase==3) rd_data<=dout;
                        state<=FINISH;
                    end else begin phase<=phase+1'b1; state<=ISSUE; end
                end
                CLEAN: begin cmd<=4'h2; din<=0; go<=1; state<=WAIT_CLEAN; end
                WAIT_CLEAN: if (byte_done) state<=FINISH;
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
