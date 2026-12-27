`timescale 1ns/1ps
// Fast digital stand-in for integration regressions ONLY (separate library).
// The clock/reset waveform test binds the real Gowin prim_sim.v instead.
module PLL #(
    parameter FCLKIN = "100.0",
    parameter DYN_IDIV_SEL= "FALSE",
    parameter IDIV_SEL = 1,
    parameter DYN_FBDIV_SEL= "FALSE",
    parameter FBDIV_SEL = 1,
    parameter DYN_ODIV0_SEL= "FALSE",
    parameter ODIV0_SEL = 8,
    parameter DYN_ODIV1_SEL= "FALSE",
    parameter ODIV1_SEL = 8,
    parameter DYN_ODIV2_SEL= "FALSE",
    parameter ODIV2_SEL = 8,
    parameter DYN_ODIV3_SEL= "FALSE",
    parameter ODIV3_SEL = 8,
    parameter DYN_ODIV4_SEL= "FALSE",
    parameter ODIV4_SEL = 8,
    parameter DYN_ODIV5_SEL= "FALSE",
    parameter ODIV5_SEL = 8,
    parameter DYN_ODIV6_SEL= "FALSE",
    parameter ODIV6_SEL = 8,
    parameter DYN_MDIV_SEL= "FALSE",
    parameter MDIV_SEL = 8,
    parameter MDIV_FRAC_SEL = 0,
    parameter ODIV0_FRAC_SEL = 0,
    parameter CLKOUT0_EN = "TRUE",
    parameter CLKOUT1_EN = "FALSE",
    parameter CLKOUT2_EN = "FALSE",
    parameter CLKOUT3_EN = "FALSE",
    parameter CLKOUT4_EN = "FALSE",
    parameter CLKOUT5_EN = "FALSE",
    parameter CLKOUT6_EN = "FALSE",
    parameter CLKFB_SEL = "INTERNAL",
    parameter DYN_DT0_SEL = "FALSE",
    parameter DYN_DT1_SEL = "FALSE",
    parameter DYN_DT2_SEL = "FALSE",
    parameter DYN_DT3_SEL = "FALSE",
    parameter CLKOUT0_DT_DIR = 1'b1,
    parameter CLKOUT1_DT_DIR = 1'b1,
    parameter CLKOUT2_DT_DIR = 1'b1,
    parameter CLKOUT3_DT_DIR = 1'b1,
    parameter CLKOUT0_DT_STEP = 0,
    parameter CLKOUT1_DT_STEP = 0,
    parameter CLKOUT2_DT_STEP = 0,
    parameter CLKOUT3_DT_STEP = 0,
    parameter CLK0_IN_SEL = 1'b0,
    parameter CLK0_OUT_SEL = 1'b0,
    parameter CLK1_IN_SEL = 1'b0,
    parameter CLK1_OUT_SEL = 1'b0,
    parameter CLK2_IN_SEL = 1'b0,
    parameter CLK2_OUT_SEL = 1'b0,
    parameter CLK3_IN_SEL = 1'b0,
    parameter CLK3_OUT_SEL = 1'b0,
    parameter CLK4_IN_SEL = 2'b00,
    parameter CLK4_OUT_SEL = 1'b0,
    parameter CLK5_IN_SEL = 1'b0,
    parameter CLK5_OUT_SEL = 1'b0,
    parameter CLK6_IN_SEL = 1'b0,
    parameter CLK6_OUT_SEL = 1'b0,
    parameter DYN_DPA_EN = "FALSE",
    parameter CLKOUT0_PE_COARSE = 0,
    parameter CLKOUT0_PE_FINE = 0,
    parameter CLKOUT1_PE_COARSE = 0,
    parameter CLKOUT1_PE_FINE = 0,
    parameter CLKOUT2_PE_COARSE = 0,
    parameter CLKOUT2_PE_FINE = 0,
    parameter CLKOUT3_PE_COARSE = 0,
    parameter CLKOUT3_PE_FINE = 0,
    parameter CLKOUT4_PE_COARSE = 0,
    parameter CLKOUT4_PE_FINE = 0,
    parameter CLKOUT5_PE_COARSE = 0,
    parameter CLKOUT5_PE_FINE = 0,
    parameter CLKOUT6_PE_COARSE = 0,
    parameter CLKOUT6_PE_FINE = 0,
    parameter DYN_PE0_SEL = "FALSE",
    parameter DYN_PE1_SEL = "FALSE",
    parameter DYN_PE2_SEL = "FALSE",
    parameter DYN_PE3_SEL = "FALSE",
    parameter DYN_PE4_SEL = "FALSE",
    parameter DYN_PE5_SEL = "FALSE",
    parameter DYN_PE6_SEL = "FALSE",
    parameter DE0_EN = "FALSE",
    parameter DE1_EN = "FALSE",
    parameter DE2_EN = "FALSE",
    parameter DE3_EN = "FALSE",
    parameter DE4_EN = "FALSE",
    parameter DE5_EN = "FALSE",
    parameter DE6_EN = "FALSE",
    parameter RESET_I_EN = "FALSE",
    parameter RESET_O_EN =  "FALSE",
    parameter DYN_ICP_SEL= "FALSE",
    parameter ICP_SEL = 6'bXXXXXX,
    parameter DYN_LPF_SEL= "FALSE",
    parameter LPF_RES = 3'bXXX,
    parameter LPF_CAP = 2'b00,
    parameter SSC_EN = "FALSE"
)(
    input wire CLKIN,CLKFB,RESET,PLLPWD,RESET_I,RESET_O,
    input wire ENCLK0,ENCLK1,ENCLK2,ENCLK3,ENCLK4,ENCLK5,ENCLK6,
    input wire [5:0] FBDSEL,IDSEL,ICPSEL,
    input wire [6:0] MDSEL,ODSEL0,ODSEL1,ODSEL2,ODSEL3,ODSEL4,ODSEL5,ODSEL6,SSCMDSEL,
    input wire [2:0] MDSEL_FRAC,ODSEL0_FRAC,LPFRES,PSSEL,SSCMDSEL_FRAC,
    input wire [3:0] DT0,DT1,DT2,DT3,
    input wire [1:0] LPFCAP,
    input wire PSDIR,PSPULSE,SSCPOL,SSCON,
    output reg CLKOUT0=0, CLKOUT4=0, LOCK=0,
    output wire CLKOUT1,CLKOUT2,CLKOUT3,CLKOUT5,CLKOUT6,CLKFBOUT
);
    localparam real INPUT_PERIOD=(FCLKIN=="50") ? 20.0 : (1000.0/33.6);
    localparam real HALF=INPUT_PERIOD*IDIV_SEL*(ODIV0_SEL+ODIV0_FRAC_SEL/8.0)/(2.0*FBDIV_SEL*MDIV_SEL);
    localparam real HALF4=INPUT_PERIOD*IDIV_SEL*
        ((CLK4_IN_SEL==2'b01) ? ODIV6_SEL*ODIV4_SEL : ODIV4_SEL)/(2.0*FBDIV_SEL*MDIV_SEL);
    integer stable=0;
    realtime last_input=0;
    always @(posedge CLKIN or posedge RESET) begin
        if(RESET) begin stable=0; LOCK=0; end
        else begin
            last_input=$realtime;
            if(stable<32) stable=stable+1;
            else LOCK=1;
        end
    end
    always begin
        #(HALF);
        if(RESET || !LOCK || CLKOUT0_EN!="TRUE" || $realtime-last_input>2*INPUT_PERIOD) CLKOUT0=0;
        else CLKOUT0=~CLKOUT0;
    end
    generate if(CLKOUT4_EN=="TRUE") begin: clock4_model
        always begin
            #(HALF4);
            if(RESET || !LOCK || !ENCLK4 || $realtime-last_input>2*INPUT_PERIOD) CLKOUT4=0;
            else CLKOUT4=~CLKOUT4;
        end
    end endgenerate
    assign {CLKOUT1,CLKOUT2,CLKOUT3,CLKOUT5,CLKOUT6,CLKFBOUT}=0;
endmodule
