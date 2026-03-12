// ============================================================
// mesh_network.sv
// 4×4 2-D Mesh NoC — Top-Level
// ============================================================
// Instantiates MESH_SIZE_X × MESH_SIZE_Y routers and connects
// them with point-to-point links.
//
// Coordinate convention:
//   (0,0) is top-left corner
//   X increases East, Y increases South
//
// Link connections:
//   Router (x,y) EAST  → Router (x+1,y) WEST
//   Router (x,y) SOUTH → Router (x,y+1) NORTH
//   Border ports are tied off (no wrap-around — pure mesh)
//
// Each Processing Element (PE) attaches to the LOCAL port (0)
// of its corresponding router.
// ============================================================

`timescale 1ns/1ps

`include "noc_pkg.sv"

module mesh_network
    import noc_pkg::*;
#(
    parameter MX         = MESH_SIZE_X,
    parameter MY         = MESH_SIZE_Y,
    parameter DW         = DATA_WIDTH,
    parameter FIFO_D     = FIFO_DEPTH,
    parameter NVC        = NUM_VC
)(
    input  logic clk,
    input  logic rst_n,

    // PE ↔ Network injection/ejection (LOCAL port of each router)
    // Indexed as [y*MX + x]
    input  logic [DW-1:0] pe_inject_data  [0:MX*MY-1],  // PE sends a flit
    input  logic          pe_inject_valid [0:MX*MY-1],
    output logic          pe_inject_ready [0:MX*MY-1],  // Network can accept

    output logic [DW-1:0] pe_eject_data   [0:MX*MY-1],  // PE receives a flit
    output logic          pe_eject_valid  [0:MX*MY-1],
    input  logic          pe_eject_ready  [0:MX*MY-1]   // PE can accept
);

    // -------------------------------------------------------
    // Inter-router link signals
    // Dimension: [y][x][port]
    // -------------------------------------------------------
    logic [DW-1:0] link_data  [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          link_valid [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          link_ready [0:MY-1][0:MX-1][0:N_PORTS-1];

    // Credit signals
    logic [3:0] link_credit_out [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic [3:0] link_credit_in  [0:MY-1][0:MX-1][0:N_PORTS-1];

    // -------------------------------------------------------
    // Input arrays for each router (collected from neighbors)
    // -------------------------------------------------------
    logic [DW-1:0] r_in_data  [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          r_in_valid [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          r_in_ready [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic [DW-1:0] r_out_data  [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          r_out_valid [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic          r_out_ready [0:MY-1][0:MX-1][0:N_PORTS-1];
    logic [3:0]    r_credit_out[0:MY-1][0:MX-1][0:N_PORTS-1];
    logic [3:0]    r_credit_in [0:MY-1][0:MX-1][0:N_PORTS-1];

    // -------------------------------------------------------
    // Instantiate routers in a generate loop
    // -------------------------------------------------------
    genvar gx, gy;
    generate
        for (gy = 0; gy < MY; gy++) begin : gen_row
            for (gx = 0; gx < MX; gx++) begin : gen_col

                // -- LOCAL port (port 0) wired to PE interface --
                assign r_in_data [gy][gx][PORT_LOCAL]  = pe_inject_data [gy*MX + gx];
                assign r_in_valid[gy][gx][PORT_LOCAL]  = pe_inject_valid[gy*MX + gx];
                assign pe_inject_ready[gy*MX + gx]     = r_in_ready[gy][gx][PORT_LOCAL];
                assign pe_eject_data  [gy*MX + gx]     = r_out_data [gy][gx][PORT_LOCAL];
                assign pe_eject_valid [gy*MX + gx]     = r_out_valid[gy][gx][PORT_LOCAL];
                assign r_out_ready[gy][gx][PORT_LOCAL]  = pe_eject_ready[gy*MX + gx];

                // -- NORTH port (port 1) --
                if (gy == 0) begin : north_edge
                    // Top row: NORTH is a dead end
                    assign r_in_data [gy][gx][PORT_NORTH]  = '0;
                    assign r_in_valid[gy][gx][PORT_NORTH]  = 1'b0;
                    assign r_out_ready[gy][gx][PORT_NORTH] = 1'b0;
                    assign r_credit_in[gy][gx][PORT_NORTH] = '0;
                end else begin : north_conn
                    // Connect to router (gx, gy-1) SOUTH output
                    assign r_in_data [gy][gx][PORT_NORTH]     = r_out_data [gy-1][gx][PORT_SOUTH];
                    assign r_in_valid[gy][gx][PORT_NORTH]     = r_out_valid[gy-1][gx][PORT_SOUTH];
                    assign r_out_ready[gy-1][gx][PORT_SOUTH]  = r_in_ready[gy][gx][PORT_NORTH];
                    assign r_credit_in[gy][gx][PORT_NORTH]    = r_credit_out[gy-1][gx][PORT_SOUTH];
                end

                // -- SOUTH port (port 2) --
                if (gy == MY-1) begin : south_edge
                    // Bottom row: SOUTH is a dead end
                    assign r_in_data [gy][gx][PORT_SOUTH]  = '0;
                    assign r_in_valid[gy][gx][PORT_SOUTH]  = 1'b0;
                    assign r_out_ready[gy][gx][PORT_SOUTH] = 1'b0;
                    assign r_credit_in[gy][gx][PORT_SOUTH] = '0;
                end else begin : south_conn
                    // Connect to router (gx, gy+1) NORTH output
                    assign r_in_data [gy][gx][PORT_SOUTH]     = r_out_data [gy+1][gx][PORT_NORTH];
                    assign r_in_valid[gy][gx][PORT_SOUTH]     = r_out_valid[gy+1][gx][PORT_NORTH];
                    assign r_out_ready[gy+1][gx][PORT_NORTH]  = r_in_ready[gy][gx][PORT_SOUTH];
                    assign r_credit_in[gy][gx][PORT_SOUTH]    = r_credit_out[gy+1][gx][PORT_NORTH];
                end

                // -- EAST port (port 3) --
                if (gx == MX-1) begin : east_edge
                    // Rightmost column: EAST is a dead end
                    assign r_in_data [gy][gx][PORT_EAST]  = '0;
                    assign r_in_valid[gy][gx][PORT_EAST]  = 1'b0;
                    assign r_out_ready[gy][gx][PORT_EAST] = 1'b0;
                    assign r_credit_in[gy][gx][PORT_EAST] = '0;
                end else begin : east_conn
                    // Connect to router (gx+1, gy) WEST output
                    assign r_in_data [gy][gx][PORT_EAST]      = r_out_data [gy][gx+1][PORT_WEST];
                    assign r_in_valid[gy][gx][PORT_EAST]      = r_out_valid[gy][gx+1][PORT_WEST];
                    assign r_out_ready[gy][gx+1][PORT_WEST]   = r_in_ready[gy][gx][PORT_EAST];
                    assign r_credit_in[gy][gx][PORT_EAST]     = r_credit_out[gy][gx+1][PORT_WEST];
                end

                // -- WEST port (port 4) --
                if (gx == 0) begin : west_edge
                    // Leftmost column: WEST is a dead end
                    assign r_in_data [gy][gx][PORT_WEST]  = '0;
                    assign r_in_valid[gy][gx][PORT_WEST]  = 1'b0;
                    assign r_out_ready[gy][gx][PORT_WEST] = 1'b0;
                    assign r_credit_in[gy][gx][PORT_WEST] = '0;
                end else begin : west_conn
                    // Connect to router (gx-1, gy) EAST output
                    assign r_in_data [gy][gx][PORT_WEST]      = r_out_data [gy][gx-1][PORT_EAST];
                    assign r_in_valid[gy][gx][PORT_WEST]      = r_out_valid[gy][gx-1][PORT_EAST];
                    assign r_out_ready[gy][gx-1][PORT_EAST]   = r_in_ready[gy][gx][PORT_WEST];
                    assign r_credit_in[gy][gx][PORT_WEST]     = r_credit_out[gy][gx-1][PORT_EAST];
                end

                // -- Instantiate router --
                router #(
                    .MESH_SIZE_X(MX),
                    .MESH_SIZE_Y(MY),
                    .DATA_WIDTH (DW),
                    .FIFO_DEPTH (FIFO_D),
                    .NUM_VC     (NVC)
                ) u_router (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .router_x   (gx[$clog2(MX)-1:0]),
                    .router_y   (gy[$clog2(MY)-1:0]),
                    .in_data    (r_in_data [gy][gx]),
                    .in_valid   (r_in_valid[gy][gx]),
                    .in_ready   (r_in_ready[gy][gx]),
                    .out_data   (r_out_data [gy][gx]),
                    .out_valid  (r_out_valid[gy][gx]),
                    .out_ready  (r_out_ready[gy][gx]),
                    .credit_out (r_credit_out[gy][gx]),
                    .credit_in  (r_credit_in [gy][gx])
                );

            end
        end
    endgenerate

endmodule : mesh_network
