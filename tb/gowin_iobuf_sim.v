// Simulation-only stand-in for the Gowin IOBUF primitive (gw5a prim_sim.v
// model: buf + bufif0, i.e. OEN is active low). Used by the testbench only;
// synthesis uses the vendor primitive.
`timescale 1ns / 1ps
module IOBUF (
    output O,
    inout  IO,
    input  I,
    input  OEN
);
    buf    (O, IO);
    bufif0 (IO, I, OEN);
endmodule

// Global clock buffer stand-in (behavioural).
module BUFG (input I, output O);
    buf (O, I);
endmodule
