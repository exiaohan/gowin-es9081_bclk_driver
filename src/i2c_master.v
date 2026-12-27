`timescale 1ns / 1ps
// Open-drain byte engine. cmd: bit0 START, bit1 STOP, bit2 WRITE, bit3 READ.
// A read always terminates with master NACK. cmd=0 recovers the bus with 9 clocks.
module i2c_master #(
    parameter integer PHASE_CYCLES = 1000, // 50 MHz / (4*1000) = 12.5 kHz
    parameter integer START_CYCLES = 500,
    parameter integer STRETCH_CYCLES = 50000 // 1 ms bounded timeout
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       go,
    input  wire [3:0] cmd,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    output reg        ack,          // 1 = slave acknowledged this byte
    output reg        busy,
    output reg        done,         // single cycle pulse
    output reg        err_bus,      // SDA held low with SCL high at START
    output reg        err_stretch,  // SCL held low for too long
    output reg        scl_rel,
    output reg        sda_rel,
    input  wire       scl_pad,
    input  wire       sda_pad
);
    // ------------------------------------------------------- pad synchronisers
    reg [1:0] scl_meta;
    reg [1:0] sda_meta;
    always @(posedge clk) begin
        if (!rst_n) begin
            scl_meta <= 2'b11;
            sda_meta <= 2'b11;
        end else begin
            scl_meta <= {scl_meta[0], scl_pad};
            sda_meta <= {sda_meta[0], sda_pad};
        end
    end
    wire scl_in = scl_meta[1];
    wire sda_in = sda_meta[1];

    // --------------------------------------------------------------- timing
    // ---------------------------------------------------------------- states
    localparam [3:0] S_IDLE   = 4'd0,
                     S_START1 = 4'd1,
                     S_START2 = 4'd2,
                     S_START3 = 4'd3,
                     S_BITS   = 4'd4,
                     S_STOP0  = 4'd5,
                     S_STOP1  = 4'd6,
                     S_STOP2  = 4'd7,
                     S_STOP3  = 4'd8,
                     S_DONE   = 4'd9,
                     S_ABORT  = 4'd10,
                     S_REC    = 4'd11;

    reg [3:0]  st;
    reg [1:0]  pc;          // 0,1 = SCL low ; 2,3 = SCL high
    reg [31:0] cyc;
    reg [31:0] stc;
    reg [3:0]  bc;          // 0..7 data bits, 8 = acknowledge slot
    reg [7:0]  sh;
    reg        rd_byte;
    reg        stop_after;
    reg        hold_bus;    // 1: keep SCL low between bytes of a transaction
    reg        sda_drv;     // SDA release value used inside S_BITS

    // Value SDA must take for the current period (1 releases, 0 pulls low).
    wire sda_next = (bc == 4'd8) ? 1'b1 :
                    (rd_byte     ? 1'b1 : sh[7]);

    // --------------------------------------------------- open-drain drivers
    reg scl_n, sda_n;
    always @* begin
        scl_n = 1'b1;
        sda_n = 1'b1;
        case (st)
            S_IDLE: begin
                // Idle bus is released; mid-transaction SCL stays low so the
                // next START is a repeated START.
                scl_n = hold_bus ? 1'b0 : 1'b1;
                sda_n = 1'b1;
            end
            S_START1: begin scl_n = 1'b1; sda_n = 1'b1; end
            S_START2: begin scl_n = 1'b1; sda_n = 1'b0; end
            S_START3: begin scl_n = 1'b0; sda_n = 1'b0; end
            S_BITS: begin
                scl_n = (pc <= 2'd1) ? 1'b0 : 1'b1;
                sda_n = sda_drv;                      // updated in pc 0 -> 1
            end
            S_REC: begin
                // Bus recovery: nine SCL pulses with SDA released, then a STOP.
                scl_n = (pc <= 2'd1) ? 1'b0 : 1'b1;
                sda_n = 1'b1;
            end
            S_STOP0: begin scl_n = 1'b0; sda_n = 1'b1; end  // SCL low, SDA free
            S_STOP1: begin scl_n = 1'b0; sda_n = 1'b0; end  // SDA low, SCL low
            S_STOP2: begin scl_n = 1'b1; sda_n = 1'b0; end  // SCL high, SDA low
            S_STOP3: begin scl_n = 1'b1; sda_n = 1'b1; end  // STOP
            S_DONE: begin
                scl_n = hold_bus ? 1'b0 : 1'b1;
                sda_n = 1'b1;
            end
            default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
    end

    wire [31:0] lim = (st == S_BITS || st == S_REC) ? PHASE_CYCLES : START_CYCLES;
    // SCL is released but the pad still reads low -> slave stretching the clock.
    wire stretch = scl_rel && !scl_in &&
                   (((st == S_BITS || st == S_REC) && pc >= 2'd2) || st == S_START1 || st == S_STOP2);

    always @(posedge clk) begin
        if (!rst_n) begin
            st          <= S_IDLE;
            pc          <= 2'd0;
            cyc         <= 11'd0;
            stc         <= 12'd0;
            bc          <= 4'd0;
            sh          <= 8'd0;
            rd_byte     <= 1'b0;
            stop_after  <= 1'b0;
            hold_bus    <= 1'b0;
            sda_drv     <= 1'b1;
            dout        <= 8'd0;
            ack         <= 1'b1;
            busy        <= 1'b0;
            done        <= 1'b0;
            err_bus     <= 1'b0;
            err_stretch <= 1'b0;
            scl_rel     <= 1'b1;
            sda_rel     <= 1'b1;
        end else begin
            done    <= 1'b0;
            scl_rel <= scl_n;
            sda_rel <= sda_n;

            if (st == S_DONE) begin
                done <= 1'b1;
                busy <= 1'b0;
                st   <= S_IDLE;
            end else if (st == S_ABORT) begin
                done     <= 1'b1;
                busy     <= 1'b0;
                hold_bus <= 1'b0;
                ack      <= 1'b0;   // an aborted transfer is never an ACK
                st       <= S_IDLE;
            end else if (st == S_IDLE) begin
                busy <= 1'b0;
                if (go) begin
                    busy        <= 1'b1;
                    ack         <= 1'b1;
                    err_bus     <= 1'b0;
                    err_stretch <= 1'b0;
                    rd_byte     <= cmd[3];
                    stop_after  <= cmd[1];
                    hold_bus    <= cmd[1] ? 1'b0 : 1'b1;
                    sh          <= din;
                    bc          <= 4'd0;
                    pc          <= 2'd0;
                    cyc         <= 11'd0;
                    stc         <= 12'd0;
                    sda_drv     <= cmd[3] ? 1'b1 : din[7];
                    if (cmd == 4'h0) begin
                        // cmd == 0: bus recovery request (nine clocks + STOP).
                        bc <= 4'd8;
                        st <= S_REC;
                    end else if (cmd == 4'h2) begin
                        st <= S_STOP0;
                    end else if (cmd[0]) begin
                        // The bus-free condition is checked inside S_START1,
                        // one phase after both lines were released: only then
                        // is a low SDA a real stuck-bus error (checking it at
                        // request time would race with the slave releasing SDA
                        // after the previous acknowledge).
                        st <= S_START1;
                    end else begin
                        st <= S_BITS;
                    end
                end
            end else if (stretch) begin
                // Hold the transfer until the slave releases SCL.
                if (stc == STRETCH_CYCLES-1) begin
                    err_stretch <= 1'b1;
                    st          <= S_ABORT;
                    stc         <= 12'd0;
                end else begin
                    stc <= stc + 12'd1;
                end
            end else begin
                stc <= 12'd0;
                if (cyc != (lim - 1)) begin
                    cyc <= cyc + 11'd1;
                end else begin
                    cyc <= 11'd0;
                    case (st)
                        S_START1: begin
                            // One phase with SCL and SDA released: a low SDA
                            // here means the bus is held by someone else and
                            // no valid START can be generated.
                            if (!sda_in) begin
                                err_bus <= 1'b1;
                                st      <= S_ABORT;
                            end else begin
                                st <= S_START2;
                            end
                        end
                        S_START2: st <= S_START3;
                        S_START3: begin
                            st      <= S_BITS;
                            pc      <= 2'd0;
                            sda_drv <= sda_next;
                        end
                        S_BITS: begin
                            if (pc == 2'd0) begin
                                pc      <= 2'd1;
                                sda_drv <= sda_next;   // SDA moves one phase
                            end else if (pc == 2'd1) begin
                                pc <= 2'd2;
                            end else if (pc == 2'd2) begin
                                pc <= 2'd3;
                            end else begin
                                pc <= 2'd0;
                                // Sample point: SCL has been high for two phases.
                                if (bc == 4'd8) begin
                                    ack <= ~sda_in;
                                end else if (rd_byte) begin
                                    sh <= {sh[6:0], sda_in};
                                end else begin
                                    sh <= {sh[6:0], 1'b0};
                                end
                                if (bc == 4'd8) begin
                                    dout <= sh;
                                    if (stop_after) begin
                                        st <= S_STOP0;
                                    end else begin
                                        st <= S_DONE;
                                    end
                                end else begin
                                    bc <= bc + 4'd1;
                                end
                            end
                        end
                        S_REC: begin
                            if (pc != 2'd3) begin
                                pc <= pc + 2'd1;
                            end else begin
                                pc <= 2'd0;
                                if (bc == 4'd0) begin
                                    st <= S_STOP0;
                                end else begin
                                    bc <= bc - 4'd1;
                                end
                            end
                        end
                        S_STOP0: st <= S_STOP1;
                        S_STOP1: st <= S_STOP2;
                        S_STOP2: st <= S_STOP3;
                        S_STOP3: st <= S_DONE;
                        default: st <= S_DONE;
                    endcase
                end
            end
        end
    end
endmodule
