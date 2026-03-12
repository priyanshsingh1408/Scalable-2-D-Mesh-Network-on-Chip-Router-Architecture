// ============================================================
// noc_pkg.sv
// Shared Package: Types, Constants, and Enumerations
// ============================================================

`timescale 1ns/1ps

package noc_pkg;

    // -------------------------------------------------------
    // Network topology parameters
    // -------------------------------------------------------
    parameter int MESH_SIZE_X = 4;        // Columns in mesh
    parameter int MESH_SIZE_Y = 4;        // Rows in mesh
    parameter int N_NODES     = MESH_SIZE_X * MESH_SIZE_Y;  // 16 total nodes
    parameter int N_PORTS     = 5;        // Ports per router: LOCAL,N,S,E,W
    parameter int NUM_VC      = 2;        // Virtual channels per port
    parameter int DATA_WIDTH  = 32;       // Flit width in bits
    parameter int FIFO_DEPTH  = 8;        // Depth of each input buffer

    // -------------------------------------------------------
    // Port index encoding
    // -------------------------------------------------------
    parameter int PORT_LOCAL = 0;
    parameter int PORT_NORTH = 1;
    parameter int PORT_SOUTH = 2;
    parameter int PORT_EAST  = 3;
    parameter int PORT_WEST  = 4;

    // -------------------------------------------------------
    // Flit type encoding (bits [23:22] in 32-bit flit)
    // -------------------------------------------------------
    parameter logic [1:0] FLIT_HEAD = 2'b00;  // First flit in a packet
    parameter logic [1:0] FLIT_BODY = 2'b01;  // Middle flits
    parameter logic [1:0] FLIT_TAIL = 2'b10;  // Last flit in a packet
    parameter logic [1:0] FLIT_SOLO = 2'b11;  // Single-flit packet (head+tail)

    // -------------------------------------------------------
    // Flit layout (32-bit)
    // -------------------------------------------------------
    //  [31:28]  dest_x      4 bits
    //  [27:24]  dest_y      4 bits
    //  [23:22]  flit_type   2 bits
    //  [21:0]   payload    22 bits
    // -------------------------------------------------------
    localparam DEST_X_HIGH = 31;
    localparam DEST_X_LOW  = 28;
    localparam DEST_Y_HIGH = 27;
    localparam DEST_Y_LOW  = 24;
    localparam FTYPE_HIGH  = 23;
    localparam FTYPE_LOW   = 22;
    localparam PAYLOAD_HIGH = 21;
    localparam PAYLOAD_LOW  =  0;

    // -------------------------------------------------------
    // Helper function: Build a header flit
    // -------------------------------------------------------
    function automatic logic [DATA_WIDTH-1:0] make_header(
        input logic [3:0] dx,
        input logic [3:0] dy,
        input logic [21:0] payload
    );
        make_header = {dx, dy, FLIT_HEAD, payload};
    endfunction

    // -------------------------------------------------------
    // Helper function: Build a body flit
    // -------------------------------------------------------
    function automatic logic [DATA_WIDTH-1:0] make_body(
        input logic [3:0] dx,
        input logic [3:0] dy,
        input logic [21:0] payload
    );
        make_body = {dx, dy, FLIT_BODY, payload};
    endfunction

    // -------------------------------------------------------
    // Helper function: Build a tail flit
    // -------------------------------------------------------
    function automatic logic [DATA_WIDTH-1:0] make_tail(
        input logic [3:0] dx,
        input logic [3:0] dy,
        input logic [21:0] payload
    );
        make_tail = {dx, dy, FLIT_TAIL, payload};
    endfunction

    // -------------------------------------------------------
    // Helper function: Build a single-flit packet
    // -------------------------------------------------------
    function automatic logic [DATA_WIDTH-1:0] make_solo(
        input logic [3:0] dx,
        input logic [3:0] dy,
        input logic [21:0] payload
    );
        make_solo = {dx, dy, FLIT_SOLO, payload};
    endfunction

    // -------------------------------------------------------
    // Compute 1-D node index from (x,y) coordinates
    // -------------------------------------------------------
    function automatic int node_id(input int x, input int y);
        node_id = y * MESH_SIZE_X + x;
    endfunction

endpackage : noc_pkg
