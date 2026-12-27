// UART log line generator.
//
// The sequencer requests one line at a time and supplies up to three bytes;
// the generator sends "<text>\r\n" at 115200 baud. Marker bytes inside the
// text (8'h01/02/03) are replaced by the two-digit upper-case hex value of
// la/lb/lc, which keeps every message a compile-time constant.
//
// Strings are stored right-aligned in a 256 bit constant (Verilog zero-pads
// string literals on the left), and the emitter skips the leading zero bytes
// before printing, so no message length has to be maintained by hand.
`timescale 1ns / 1ps
module es9081_log #(parameter integer PLAY_TONE=1) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       req,
    input  wire [4:0] ltype,
    input  wire [7:0] la,
    input  wire [7:0] lb,
    input  wire [7:0] lc,
    output reg        busy,
    output reg        done,
    output reg        tx_wr,
    output reg  [7:0] tx_data,
    input  wire       tx_ready
);
    // ------------------------------------------------------------- line types
    localparam [4:0] T_BANNER1  = 5'd0,
                     T_BANNER2  = 5'd1,
                     T_PROBE_OK = 5'd2,
                     T_PROBE_NK = 5'd3,
                     T_ID_OK    = 5'd4,
                     T_ID_BAD   = 5'd5,
                     T_W_OK     = 5'd6,
                     T_W_NK     = 5'd7,
                     T_CFG_DONE = 5'd8,
                     T_STAT     = 5'd9,
                     T_CLK_OK   = 5'd10,
                     T_CLK_BAD  = 5'd11,
                     T_AUDIO    = 5'd12,
                     T_RETRY    = 5'd13,
                     T_BUSERR   = 5'd14,
                     T_STRETCH  = 5'd15,
                     T_PLLSTEP  = 5'd16,
                     T_LOCKED   = 5'd17,
                     T_NACK_AT  = 5'd18;

    localparam [255:0] S_BANNER1  = PLAY_TONE ? "ES9081 8CH TONE v22" : "ES9081 BCLK ONLY v22";
    localparam [255:0] S_BANNER2  = PLAY_TONE ? "BCLK=11289600 FS=44100 TDM8" : "BCLK=11289600 WS/SD/MCLK=0";
    localparam [255:0] S_PROBE_OK = {"PROBE ", 8'h01, " ACK"};
    localparam [255:0] S_PROBE_NK = {"PROBE ", 8'h01, " NACK"};
    localparam [255:0] S_ID_OK    = {"ID ", 8'h01, " ES9081"};
    localparam [255:0] S_ID_BAD   = {"ID BAD ", 8'h01};
    localparam [255:0] S_W_OK     = {"W ", 8'h01, "=", 8'h02, " ACK"};
    localparam [255:0] S_W_NK     = {"W ", 8'h01, "=", 8'h02, " NACK"};
    localparam [255:0] S_CFG_DONE = "CONFIG WRITTEN";
    localparam [255:0] S_STAT     = {"STAT ", 8'h01, " ", 8'h02, " ", 8'h03};
    localparam [255:0] S_CLK_OK   = "PLL LOCKED";
    localparam [255:0] S_CLK_BAD  = "PLL UNLOCKED";
    localparam [255:0] S_AUDIO    = "INIT VERIFIED; DAC MUTED";
    localparam [255:0] S_RETRY    = {"RETRY ", 8'h01};
    localparam [255:0] S_BUSERR   = "I2C BUS ERROR";
    localparam [255:0] S_STRETCH  = "I2C STRETCH TIMEOUT";
    localparam [255:0] S_PLLSTEP  = {"V ", 8'h01, "=", 8'h02, " OK"};
    localparam [255:0] S_LOCKED   = {"VERIFY FAIL ", 8'h01, " E", 8'h02, " R", 8'h03};
    localparam [255:0] S_NACK_AT  = {"NACK AT ", 8'h01, "=", 8'h02, " PH", 8'h03};

    function [255:0] str_of;
        input [4:0] t;
        begin
            case (t)
                T_BANNER1 : str_of = S_BANNER1;
                T_BANNER2 : str_of = S_BANNER2;
                T_PROBE_OK: str_of = S_PROBE_OK;
                T_PROBE_NK: str_of = S_PROBE_NK;
                T_ID_OK   : str_of = S_ID_OK;
                T_ID_BAD  : str_of = S_ID_BAD;
                T_W_OK    : str_of = S_W_OK;
                T_W_NK    : str_of = S_W_NK;
                T_CFG_DONE: str_of = S_CFG_DONE;
                T_STAT    : str_of = S_STAT;
                T_CLK_OK  : str_of = S_CLK_OK;
                T_CLK_BAD : str_of = S_CLK_BAD;
                T_AUDIO   : str_of = S_AUDIO;
                T_RETRY   : str_of = S_RETRY;
                T_BUSERR  : str_of = S_BUSERR;
                T_STRETCH : str_of = S_STRETCH;
                T_PLLSTEP : str_of = S_PLLSTEP;
                T_LOCKED  : str_of = S_LOCKED;
                19: str_of = "DIVIDERS VERIFIED";
                20: str_of = {"PLL LOCK TIMEOUT E0=",8'h01};
                21: str_of = "FPGA PLL LOCKED 11.2896MHz";
                22: str_of = "FPGA PLL LOCK LOST";
                23: str_of = "CLOCK READY; DAC MUTED";
                24: str_of = "DIVIDERS RELOADED";
                25: str_of = "TONE 1kHz 8CH -15dB PH45";
                26: str_of = {"FPGA PLL WAIT L=",8'h01," C=",8'h02," R=",8'h03};
                27: str_of = la[7] ? "CLK1 T32768=INVALID" : {"CLK1 T32768=",8'h01,8'h02,8'h03};
                28: str_of = la[7] ? "CLK2 T32768=INVALID" : {"CLK2 T32768=",8'h01,8'h02,8'h03};
                30: str_of = la[7] ? "CLK3 T32768=INVALID" : {"CLK3 T32768=",8'h01,8'h02,8'h03};
                29: str_of = "TDM8 STREAM ON";
                31: str_of = "ALL I2C CONFIG DONE";
                default   : str_of = S_NACK_AT;
            endcase
        end
    endfunction

    function [7:0] hex_ascii;
        input [3:0] n;
        begin
            hex_ascii = (n < 4'd10) ? (8'h30 + {4'd0, n}) : (8'h37 + {4'd0, n});
        end
    endfunction

    // ------------------------------------------------------------- emission
    localparam [2:0] L_IDLE = 3'd0,
                     L_SKIP = 3'd1,
                     L_SCAN = 3'd2,
                     L_HEX  = 3'd3,
                     L_CR   = 3'd4,
                     L_LF   = 3'd5;

    reg [255:0] sv;
    reg [5:0]   cnt;
    reg [1:0]   hn;
    reg [7:0]   hb;
    reg [2:0]   st;

    wire [7:0] cur = sv[255:248];
    wire       is_hex = (cur == 8'h01) || (cur == 8'h02) || (cur == 8'h03);
    // One character per handshake: tx_wr is high for exactly one cycle, and it
    // is used to mask tx_ready for that cycle so the next character cannot be
    // launched before the transmitter has actually gone busy.
    wire       can_tx = tx_ready && !tx_wr;

    always @(posedge clk) begin
        if (!rst_n) begin
            busy    <= 1'b0;
            done    <= 1'b0;
            tx_wr   <= 1'b0;
            tx_data <= 8'd0;
            sv      <= 256'd0;
            cnt     <= 6'd0;
            hn      <= 2'd0;
            hb      <= 8'd0;
            st      <= L_IDLE;
        end else begin
            tx_wr <= 1'b0;
            done  <= 1'b0;
            case (st)
                L_IDLE: begin
                    busy <= 1'b0;
                    if (req) begin
                        busy <= 1'b1;
                        sv   <= str_of(ltype);
                        cnt  <= 6'd0;
                        hn   <= 2'd2;
                        st   <= L_SKIP;
                    end
                end
                L_SKIP: begin
                    if (cur != 8'd0) begin
                        st <= L_SCAN;
                    end else if (cnt == 6'd33) begin
                        st <= L_CR;          // empty message, still terminate
                    end else begin
                        sv  <= {sv[247:0], 8'd0};
                        cnt <= cnt + 6'd1;
                    end
                end
                L_SCAN: begin
                    if (can_tx) begin
                        if (cur == 8'd0) begin
                            st <= L_CR;
                        end else if (is_hex) begin
                            // Marker: emit two hex digits, no character of its own.
                            hb <= (cur == 8'h01) ? la :
                                  (cur == 8'h02) ? lb : lc;
                            hn <= 2'd2;
                            st <= L_HEX;
                            sv <= {sv[247:0], 8'd0};
                        end else begin
                            tx_wr   <= 1'b1;
                            tx_data <= cur;
                            sv      <= {sv[247:0], 8'd0};
                        end
                    end
                end
                L_HEX: begin
                    if (can_tx) begin
                        tx_wr <= 1'b1;
                        if (hn == 2'd2) begin
                            tx_data <= hex_ascii(hb[7:4]);
                            hn      <= 2'd1;
                        end else begin
                            tx_data <= hex_ascii(hb[3:0]);
                            hn      <= 2'd2;
                            st      <= L_SCAN;
                        end
                    end
                end
                L_CR: begin
                    if (can_tx) begin
                        tx_wr   <= 1'b1;
                        tx_data <= 8'h0D;
                        st      <= L_LF;
                    end
                end
                L_LF: begin
                    if (can_tx) begin
                        tx_wr   <= 1'b1;
                        tx_data <= 8'h0A;
                        st      <= L_IDLE;
                        done    <= 1'b1;
                    end
                end
                default: st <= L_IDLE;
            endcase
        end
    end
endmodule
