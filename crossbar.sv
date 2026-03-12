// ============================================================
// crossbar.sv
// 5×5 Non-Blocking Crossbar Switch
// Connects any of 5 input ports to any of 5 output ports
// ============================================================
// Port mapping:
//   0 = LOCAL
//   1 = NORTH
//   2 = SOUTH
//   3 = EAST
//   4 = WEST
//
// sel[i] selects which input drives output port i
//   sel[i] = 0..4 → connect input j to output i
//
// The switch allocator configures sel[] every cycle
// ============================================================

`timescale 1ns/1ps

module crossbar #(
    parameter N_PORTS   = 5,
    parameter DATA_WIDTH = 32
)(
    // Input data from each port's FIFO
    input  logic [DATA_WIDTH-1:0] data_in  [0:N_PORTS-1],
    input  logic                  valid_in [0:N_PORTS-1],

    // Selection signals from switch allocator
    // sel[i] = which input port drives output port i
    input  logic [$clog2(N_PORTS)-1:0] sel     [0:N_PORTS-1],
    input  logic                        sel_valid[0:N_PORTS-1], // 1 = sel[i] is active

    // Output data to neighboring routers/PE
    output logic [DATA_WIDTH-1:0] data_out  [0:N_PORTS-1],
    output logic                  valid_out [0:N_PORTS-1]
);

    // -------------------------------------------------------
    // Combinational crossbar steering
    // -------------------------------------------------------
    always_comb begin
        for (int i = 0; i < N_PORTS; i++) begin
            if (sel_valid[i]) begin
                data_out[i]  = data_in[sel[i]];
                valid_out[i] = valid_in[sel[i]];
            end else begin
                data_out[i]  = '0;
                valid_out[i] = 1'b0;
            end
        end
    end

endmodule : crossbar
