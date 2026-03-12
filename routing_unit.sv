// ============================================================
// routing_unit.sv
// XY Dimension-Ordered Routing (DOR) Unit
// Determines the output port for an incoming packet
// ============================================================
// Routing rule:
//   1. Move in X direction (East/West) until X matches dest_x
//   2. Then move in Y direction (North/South) until Y matches dest_y
//   3. If at destination, route to LOCAL port
//
// Port encoding:
//   0 = LOCAL
//   1 = NORTH
//   2 = SOUTH
//   3 = EAST
//   4 = WEST
// ============================================================

`timescale 1ns/1ps

module routing_unit #(
    parameter MESH_SIZE_X = 4,   // Number of columns
    parameter MESH_SIZE_Y = 4    // Number of rows
)(
    // Current router coordinates
    input  logic [$clog2(MESH_SIZE_X)-1:0] curr_x,
    input  logic [$clog2(MESH_SIZE_Y)-1:0] curr_y,

    // Destination coordinates from packet header
    input  logic [$clog2(MESH_SIZE_X)-1:0] dest_x,
    input  logic [$clog2(MESH_SIZE_Y)-1:0] dest_y,

    // Output port decision
    output logic [2:0] out_port     // 0=LOCAL, 1=NORTH, 2=SOUTH, 3=EAST, 4=WEST
);

    // -------------------------------------------------------
    // Port encoding constants
    // -------------------------------------------------------
    localparam PORT_LOCAL = 3'd0;
    localparam PORT_NORTH = 3'd1;
    localparam PORT_SOUTH = 3'd2;
    localparam PORT_EAST  = 3'd3;
    localparam PORT_WEST  = 3'd4;

    // -------------------------------------------------------
    // XY Routing logic (combinational)
    // Priority: X movement first, then Y movement
    // -------------------------------------------------------
    always_comb begin
        if (dest_x > curr_x) begin
            // Need to go East
            out_port = PORT_EAST;
        end else if (dest_x < curr_x) begin
            // Need to go West
            out_port = PORT_WEST;
        end else if (dest_y > curr_y) begin
            // X matches, need to go South (increasing Y)
            out_port = PORT_SOUTH;
        end else if (dest_y < curr_y) begin
            // X matches, need to go North (decreasing Y)
            out_port = PORT_NORTH;
        end else begin
            // Both X and Y match → deliver locally
            out_port = PORT_LOCAL;
        end
    end

endmodule : routing_unit
