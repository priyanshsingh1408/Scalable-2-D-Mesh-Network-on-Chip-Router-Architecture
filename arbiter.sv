// ============================================================
// arbiter.sv
// Round-Robin Arbiter
// Resolves contention when multiple inputs request the same
// output port through the crossbar switch
// ============================================================
// Parameters:
//   N_PORTS : Number of input ports competing (default 5)
//
// Operation:
//   - On each clock cycle, grants ONE of the requesting inputs
//   - Uses round-robin priority with rotating base pointer
//   - Grant is registered for timing closure
// ============================================================

`timescale 1ns/1ps

module arbiter #(
    parameter N_PORTS = 5
)(
    input  logic             clk,
    input  logic             rst_n,

    // Request and grant vectors (one bit per input port)
    input  logic [N_PORTS-1:0] req,    // Request signals (1 = wants access)
    output logic [N_PORTS-1:0] grant   // Grant signal (one-hot, 1 = granted)
);

    // -------------------------------------------------------
    // Round-robin pointer: tracks which port has priority
    // -------------------------------------------------------
    logic [$clog2(N_PORTS)-1:0] rr_ptr;

    // -------------------------------------------------------
    // Internal grant (combinational)
    // -------------------------------------------------------
    logic [N_PORTS-1:0] grant_comb;

    // -------------------------------------------------------
    // Double-width masked request for rotation trick
    // -------------------------------------------------------
    logic [2*N_PORTS-1:0] req_double;
    logic [2*N_PORTS-1:0] grant_double;

    // -------------------------------------------------------
    // Combinational arbitration using priority encoder
    // Starting from rr_ptr, find the next requestor
    // -------------------------------------------------------
    always_comb begin
        // Concatenate request vector with itself (rotation trick)
        req_double = {req, req};

        // Apply rotating mask: zero out everything below rr_ptr
        // Then find the lowest set bit (priority encoder)
        grant_double = '0;

        // Find first set bit starting at rr_ptr
        for (int i = 0; i < 2*N_PORTS; i++) begin
            if ((i >= rr_ptr) && req_double[i] && (grant_double == '0)) begin
                grant_double[i] = 1'b1;
            end
        end

        // Fold back into N_PORTS-wide result
        grant_comb = '0;
        for (int i = 0; i < N_PORTS; i++) begin
            grant_comb[i] = grant_double[i] | grant_double[i + N_PORTS];
        end

        // If no requests, grant nothing
        if (req == '0) grant_comb = '0;
    end

    // -------------------------------------------------------
    // Register grant output
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            grant <= '0;
        end else begin
            grant <= grant_comb;
        end
    end

    // -------------------------------------------------------
    // Advance round-robin pointer after a grant
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rr_ptr <= '0;
        end else if (grant_comb != '0) begin
            // Advance pointer to one past the granted port
            for (int i = 0; i < N_PORTS; i++) begin
                if (grant_comb[i]) begin
                    rr_ptr <= (i + 1) % N_PORTS;
                end
            end
        end
    end

endmodule : arbiter
