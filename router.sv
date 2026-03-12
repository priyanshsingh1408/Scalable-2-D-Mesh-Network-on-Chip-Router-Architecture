// ============================================================
// router.sv
// Complete NoC Router with Virtual Channels
// ============================================================
// Each router has 5 ports: LOCAL, NORTH, SOUTH, EAST, WEST
// Each port has NUM_VC virtual channel FIFOs on the input side
//
// Pipeline stages:
//   Stage 1: Buffer Write (BW)  - flit enters input buffer
//   Stage 2: Route Compute (RC) - header flit decoded, output port determined
//   Stage 3: VC Alloc (VA)      - virtual channel allocated at next router
//   Stage 4: Switch Alloc (SA)  - crossbar port granted by arbiter
//   Stage 5: Switch Traverse (ST) - flit crosses the switch to output
//
// Packet format (32-bit flit):
//   [31:28] dest_x  (4 bits)
//   [27:24] dest_y  (4 bits)
//   [23:22] flit_type: 2'b00=header, 2'b01=body, 2'b10=tail
//   [21:0]  payload (22 bits)
//
// Flow control: Credit-based
//   Each output port tracks credits (# of free slots at downstream)
// ============================================================

`timescale 1ns/1ps

`include "noc_pkg.sv"

module router
    import noc_pkg::*;
#(
    parameter MESH_SIZE_X = 4,
    parameter MESH_SIZE_Y = 4,
    parameter DATA_WIDTH  = 32,
    parameter FIFO_DEPTH  = 8,
    parameter NUM_VC      = 2
)(
    input  logic clk,
    input  logic rst_n,

    // Router coordinates in the mesh
    input  logic [$clog2(MESH_SIZE_X)-1:0] router_x,
    input  logic [$clog2(MESH_SIZE_Y)-1:0] router_y,

    // ---- Input ports (receive from neighbors) ----
    // [0]=LOCAL, [1]=NORTH, [2]=SOUTH, [3]=EAST, [4]=WEST
    input  logic [DATA_WIDTH-1:0] in_data  [0:N_PORTS-1],
    input  logic                  in_valid [0:N_PORTS-1],
    output logic                  in_ready [0:N_PORTS-1],  // backpressure

    // ---- Output ports (send to neighbors) ----
    output logic [DATA_WIDTH-1:0] out_data  [0:N_PORTS-1],
    output logic                  out_valid [0:N_PORTS-1],
    input  logic                  out_ready [0:N_PORTS-1],  // downstream ready

    // ---- Credit interface (flow control) ----
    output logic [3:0] credit_out [0:N_PORTS-1],  // credits sent to upstream
    input  logic [3:0] credit_in  [0:N_PORTS-1]   // credits from downstream
);

    // -------------------------------------------------------
    // Internal constants
    // -------------------------------------------------------
    localparam DEST_X_MSB = DATA_WIDTH - 1;
    localparam DEST_X_LSB = DATA_WIDTH - 4;
    localparam DEST_Y_MSB = DATA_WIDTH - 5;
    localparam DEST_Y_LSB = DATA_WIDTH - 8;
    localparam FTYPE_MSB  = DATA_WIDTH - 9;
    localparam FTYPE_LSB  = DATA_WIDTH - 10;

    // -------------------------------------------------------
    // Input Virtual Channel FIFOs
    // fifo_data[port][vc], fifo_empty[port][vc], etc.
    // -------------------------------------------------------
    logic [DATA_WIDTH-1:0] fifo_wr_data [0:N_PORTS-1][0:NUM_VC-1];
    logic                  fifo_wr_en   [0:N_PORTS-1][0:NUM_VC-1];
    logic [DATA_WIDTH-1:0] fifo_rd_data [0:N_PORTS-1][0:NUM_VC-1];
    logic                  fifo_rd_en   [0:N_PORTS-1][0:NUM_VC-1];
    logic                  fifo_full    [0:N_PORTS-1][0:NUM_VC-1];
    logic                  fifo_empty   [0:N_PORTS-1][0:NUM_VC-1];
    logic [$clog2(FIFO_DEPTH):0] fifo_count [0:N_PORTS-1][0:NUM_VC-1];

    // -------------------------------------------------------
    // Instantiate FIFOs for each port × VC
    // -------------------------------------------------------
    genvar gp, gv;
    generate
        for (gp = 0; gp < N_PORTS; gp++) begin : gen_port
            for (gv = 0; gv < NUM_VC; gv++) begin : gen_vc
                fifo #(
                    .DATA_WIDTH(DATA_WIDTH),
                    .DEPTH     (FIFO_DEPTH)
                ) u_fifo (
                    .clk     (clk),
                    .rst_n   (rst_n),
                    .wr_en   (fifo_wr_en  [gp][gv]),
                    .wr_data (fifo_wr_data[gp][gv]),
                    .rd_en   (fifo_rd_en  [gp][gv]),
                    .rd_data (fifo_rd_data[gp][gv]),
                    .full    (fifo_full   [gp][gv]),
                    .empty   (fifo_empty  [gp][gv]),
                    .count   (fifo_count  [gp][gv])
                );
            end
        end
    endgenerate

    // -------------------------------------------------------
    // Current VC selection per input port (simple round-robin)
    // For input: which VC does incoming flit go to?
    // -------------------------------------------------------
    logic [$clog2(NUM_VC)-1:0] in_vc_sel [0:N_PORTS-1];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int p = 0; p < N_PORTS; p++)
                in_vc_sel[p] <= '0;
        end else begin
            for (int p = 0; p < N_PORTS; p++) begin
                if (in_valid[p] && in_ready[p]) begin
                    // Advance VC on tail flit (end of packet)
                    if (in_data[p][FTYPE_MSB:FTYPE_LSB] == FLIT_TAIL)
                        in_vc_sel[p] <= (in_vc_sel[p] == NUM_VC-1) ? '0 : in_vc_sel[p] + 1'b1;
                end
            end
        end
    end

    // -------------------------------------------------------
    // Route the incoming flit into appropriate FIFO
    // -------------------------------------------------------
    always_comb begin
        for (int p = 0; p < N_PORTS; p++) begin
            for (int v = 0; v < NUM_VC; v++) begin
                fifo_wr_data[p][v] = in_data[p];
                fifo_wr_en  [p][v] = in_valid[p] && (in_vc_sel[p] == v[$clog2(NUM_VC)-1:0]) &&
                                     !fifo_full[p][v];
            end
            // Ready if the selected VC FIFO has space
            in_ready[p] = !fifo_full[p][in_vc_sel[p]];
        end
    end

    // -------------------------------------------------------
    // Routing Computation
    // For the head flit at each input VC, compute output port
    // -------------------------------------------------------
    logic [2:0] route_out_port [0:N_PORTS-1][0:NUM_VC-1];
    logic [$clog2(MESH_SIZE_X)-1:0] flit_dest_x [0:N_PORTS-1][0:NUM_VC-1];
    logic [$clog2(MESH_SIZE_Y)-1:0] flit_dest_y [0:N_PORTS-1][0:NUM_VC-1];

    generate
        for (gp = 0; gp < N_PORTS; gp++) begin : gen_rc_port
            for (gv = 0; gv < NUM_VC; gv++) begin : gen_rc_vc
                assign flit_dest_x[gp][gv] = fifo_rd_data[gp][gv][DEST_X_MSB:DEST_X_LSB];
                assign flit_dest_y[gp][gv] = fifo_rd_data[gp][gv][DEST_Y_MSB:DEST_Y_LSB];

                routing_unit #(
                    .MESH_SIZE_X(MESH_SIZE_X),
                    .MESH_SIZE_Y(MESH_SIZE_Y)
                ) u_route (
                    .curr_x   (router_x),
                    .curr_y   (router_y),
                    .dest_x   (flit_dest_x[gp][gv]),
                    .dest_y   (flit_dest_y[gp][gv]),
                    .out_port (route_out_port[gp][gv])
                );
            end
        end
    endgenerate

    // -------------------------------------------------------
    // Switch Allocation
    // For each output port, arbitrate among input VCs requesting it
    // -------------------------------------------------------
    // Build request vectors per output port
    logic [N_PORTS*NUM_VC-1:0] sw_req [0:N_PORTS-1];

    always_comb begin
        for (int op = 0; op < N_PORTS; op++) begin
            sw_req[op] = '0;
            for (int ip = 0; ip < N_PORTS; ip++) begin
                for (int iv = 0; iv < NUM_VC; iv++) begin
                    if (!fifo_empty[ip][iv] &&
                        (route_out_port[ip][iv] == op[$clog2(N_PORTS)-1:0])) begin
                        sw_req[op][ip*NUM_VC + iv] = 1'b1;
                    end
                end
            end
        end
    end

    // Instantiate one arbiter per output port
    logic [N_PORTS*NUM_VC-1:0] sw_grant [0:N_PORTS-1];

    generate
        for (gp = 0; gp < N_PORTS; gp++) begin : gen_arb
            arbiter #(
                .N_PORTS(N_PORTS*NUM_VC)
            ) u_arb (
                .clk   (clk),
                .rst_n (rst_n),
                .req   (sw_req  [gp]),
                .grant (sw_grant[gp])
            );
        end
    endgenerate

    // -------------------------------------------------------
    // Decode grants → which input VC drives which output port
    // -------------------------------------------------------
    logic [$clog2(N_PORTS)-1:0] xbar_sel      [0:N_PORTS-1];
    logic [$clog2(NUM_VC)-1:0]  xbar_sel_vc   [0:N_PORTS-1];
    logic                        xbar_sel_valid[0:N_PORTS-1];

    always_comb begin
        for (int op = 0; op < N_PORTS; op++) begin
            xbar_sel_valid[op] = 1'b0;
            xbar_sel[op]       = '0;
            xbar_sel_vc[op]    = '0;
            for (int ip = 0; ip < N_PORTS; ip++) begin
                for (int iv = 0; iv < NUM_VC; iv++) begin
                    if (sw_grant[op][ip*NUM_VC + iv]) begin
                        xbar_sel[op]       = ip[$clog2(N_PORTS)-1:0];
                        xbar_sel_vc[op]    = iv[$clog2(NUM_VC)-1:0];
                        xbar_sel_valid[op] = 1'b1;
                    end
                end
            end
        end
    end

    // -------------------------------------------------------
    // FIFO Read Enable: pop flit when crossbar grants it
    // -------------------------------------------------------
    always_comb begin
        for (int ip = 0; ip < N_PORTS; ip++) begin
            for (int iv = 0; iv < NUM_VC; iv++) begin
                fifo_rd_en[ip][iv] = 1'b0;
                for (int op = 0; op < N_PORTS; op++) begin
                    if (sw_grant[op][ip*NUM_VC + iv] && out_ready[op])
                        fifo_rd_en[ip][iv] = 1'b1;
                end
            end
        end
    end

    // -------------------------------------------------------
    // Crossbar Switch
    // -------------------------------------------------------
    // Mux selected VC data to crossbar input
    logic [DATA_WIDTH-1:0] xbar_in_data  [0:N_PORTS-1];
    logic                  xbar_in_valid [0:N_PORTS-1];

    always_comb begin
        for (int op = 0; op < N_PORTS; op++) begin
            if (xbar_sel_valid[op]) begin
                xbar_in_data [op] = fifo_rd_data[xbar_sel[op]][xbar_sel_vc[op]];
                xbar_in_valid[op] = !fifo_empty [xbar_sel[op]][xbar_sel_vc[op]];
            end else begin
                xbar_in_data [op] = '0;
                xbar_in_valid[op] = 1'b0;
            end
        end
    end

    crossbar #(
        .N_PORTS   (N_PORTS),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_xbar (
        .data_in   (xbar_in_data),
        .valid_in  (xbar_in_valid),
        .sel       (xbar_sel),
        .sel_valid (xbar_sel_valid),
        .data_out  (out_data),
        .valid_out (out_valid)
    );

    // -------------------------------------------------------
    // Credit-based flow control
    // Each output port sends credits back to upstream neighbor
    // Credit = number of free FIFO slots
    // -------------------------------------------------------
    always_comb begin
        for (int p = 0; p < N_PORTS; p++) begin
            // Sum free slots across all VCs for this port
            credit_out[p] = '0;
            for (int v = 0; v < NUM_VC; v++) begin
                credit_out[p] = credit_out[p] + (FIFO_DEPTH - fifo_count[p][v]);
            end
        end
    end

endmodule : router
