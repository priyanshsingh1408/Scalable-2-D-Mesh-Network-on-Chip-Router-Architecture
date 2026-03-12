// ============================================================
// vc_allocator.sv
// Virtual Channel Allocator
// Assigns a free output virtual channel to each requesting
// input virtual channel
// ============================================================
// Each physical port has NUM_VC virtual channels.
// This module performs:
//   1. VC request matching (input VC → output VC)
//   2. Round-robin selection when multiple inputs compete
//      for the same output VC
// ============================================================

`timescale 1ns/1ps

module vc_allocator #(
    parameter N_PORTS = 5,
    parameter NUM_VC  = 2
)(
    input  logic clk,
    input  logic rst_n,

    // Each input port's VC requests an output port and VC
    // req[in_port][in_vc] = 1 → this VC needs allocation
    input  logic [N_PORTS-1:0][NUM_VC-1:0]                       req,
    // Desired output port for each input VC
    input  logic [N_PORTS-1:0][NUM_VC-1:0][$clog2(N_PORTS)-1:0]  req_out_port,

    // Allocation result: which output VC was granted
    // granted[in_port][in_vc] = 1 → this VC has been allocated
    output logic [N_PORTS-1:0][NUM_VC-1:0]                       granted,
    output logic [N_PORTS-1:0][NUM_VC-1:0][$clog2(NUM_VC)-1:0]   alloc_vc,
    output logic [N_PORTS-1:0][NUM_VC-1:0][$clog2(N_PORTS)-1:0]  alloc_port
);

    // -------------------------------------------------------
    // Track free VCs per output port
    // free_vc[out_port][vc] = 1 → VC is available
    // -------------------------------------------------------
    logic [N_PORTS-1:0][NUM_VC-1:0] free_vc;

    // -------------------------------------------------------
    // Round-robin counters per output port
    // -------------------------------------------------------
    logic [N_PORTS-1:0][$clog2(N_PORTS*NUM_VC)-1:0] rr_ptr;

    // -------------------------------------------------------
    // Reset: all VCs free
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            free_vc <= '1;   // All VCs free on reset
            rr_ptr  <= '0;
            granted <= '0;
            alloc_vc   <= '0;
            alloc_port <= '0;
        end else begin
            // Default: no new grants this cycle
            granted <= '0;

            // Iterate over all output ports
            for (int op = 0; op < N_PORTS; op++) begin
                for (int ov = 0; ov < NUM_VC; ov++) begin
                    if (free_vc[op][ov]) begin
                        // Find requesting input VC targeting this out port
                        for (int ip = 0; ip < N_PORTS; ip++) begin
                            for (int iv = 0; iv < NUM_VC; iv++) begin
                                if (req[ip][iv] && (req_out_port[ip][iv] == op) && !granted[ip][iv]) begin
                                    // Grant this input VC the free output VC
                                    granted[ip][iv]    <= 1'b1;
                                    alloc_vc[ip][iv]   <= ov[$clog2(NUM_VC)-1:0];
                                    alloc_port[ip][iv] <= op[$clog2(N_PORTS)-1:0];
                                    free_vc[op][ov]    <= 1'b0;  // Mark VC as used
                                end
                            end
                        end
                    end
                end
            end
        end
    end

endmodule : vc_allocator
