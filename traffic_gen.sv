// ============================================================
// traffic_gen.sv
// Synthetic Traffic Generator for NoC Simulation
// ============================================================
// Generates packets with configurable traffic patterns:
//   0 = UNIFORM_RANDOM : random destination for each packet
//   1 = HOTSPOT        : fraction of traffic targets one node
//   2 = TRANSPOSE      : (x,y) → (y,x) destination
//   3 = BIT_REVERSAL   : reverse binary node index
//   4 = TORNADO        : (x+Mx/2-1)%Mx, y fixed
//
// Parameters:
//   NODE_X / NODE_Y  : source router coordinates
//   INJECT_RATE      : average injection rate (packets per 100 cycles)
//   TRAFFIC_PATTERN  : 0–4 as listed above
//   HOTSPOT_NODE     : node index for HOTSPOT pattern
//   HOTSPOT_FRAC     : percentage of traffic to hotspot (0–100)
//   NUM_PACKETS      : total packets to inject (0 = unlimited)
// ============================================================

`timescale 1ns/1ps

`include "../rtl/noc_pkg.sv"

module traffic_gen
    import noc_pkg::*;
#(
    parameter int NODE_X         = 0,
    parameter int NODE_Y         = 0,
    parameter int INJECT_RATE    = 30,      // packets per 100 cycles
    parameter int TRAFFIC_PATTERN = 0,      // 0=UNIFORM_RANDOM
    parameter int HOTSPOT_NODE   = 0,       // node to concentrate traffic at
    parameter int HOTSPOT_FRAC   = 50,      // % of traffic to hotspot
    parameter int NUM_PACKETS    = 100,     // total packets to generate
    parameter int PACKET_LEN     = 3,       // flits per packet (head+body+tail)
    parameter int SEED           = 12345    // random seed
)(
    input  logic clk,
    input  logic rst_n,

    // Injection port to network LOCAL port
    output logic [DATA_WIDTH-1:0] inject_data,
    output logic                  inject_valid,
    input  logic                  inject_ready,

    // Status
    output logic         done,           // all packets sent
    output logic [31:0]  total_injected  // counter
);

    // -------------------------------------------------------
    // Traffic pattern encoding
    // -------------------------------------------------------
    localparam UNIFORM_RANDOM = 0;
    localparam HOTSPOT        = 1;
    localparam TRANSPOSE      = 2;
    localparam BIT_REVERSAL   = 3;
    localparam TORNADO        = 4;

    // -------------------------------------------------------
    // State machine
    // -------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE     = 2'b00,
        HEADER   = 2'b01,
        BODY     = 2'b10,
        TAIL     = 2'b11
    } state_t;

    state_t state;

    // -------------------------------------------------------
    // Internal signals
    // -------------------------------------------------------
    logic [31:0] rng_state;
    logic [3:0]  dest_x_reg, dest_y_reg;
    logic [5:0]  body_count;       // body flits remaining
    logic [7:0]  inject_gap;       // cycles to wait before next packet
    logic [7:0]  gap_counter;
    logic [31:0] pkt_count;

    // -------------------------------------------------------
    // Simple LFSR for pseudo-random number generation
    // -------------------------------------------------------
    function automatic logic [31:0] lfsr_next(input logic [31:0] s);
        // Galois LFSR with 32-bit polynomial
        lfsr_next = {s[30:0], 1'b0} ^ (s[31] ? 32'hB400_0000 : 32'h0);
    endfunction

    // -------------------------------------------------------
    // Compute destination based on traffic pattern
    // -------------------------------------------------------
    function automatic void get_dest(
        input  logic [31:0] rng,
        output logic [3:0]  dx,
        output logic [3:0]  dy
    );
        logic [3:0] src_x_l, src_y_l;
        logic [3:0] raw_x, raw_y;
        logic [7:0] hotspot_roll;
        int         node_idx;

        src_x_l = NODE_X[3:0];
        src_y_l = NODE_Y[3:0];

        case (TRAFFIC_PATTERN)
            UNIFORM_RANDOM: begin
                // Pick any node except ourselves
                raw_x = rng[3:0] % MESH_SIZE_X;
                raw_y = rng[7:4] % MESH_SIZE_Y;
                // Retry if same as source (simplified: just use as-is)
                dx = raw_x;
                dy = raw_y;
            end

            HOTSPOT: begin
                hotspot_roll = rng[7:0] % 100;
                if (hotspot_roll < HOTSPOT_FRAC) begin
                    // Send to hotspot node
                    dx = HOTSPOT_NODE % MESH_SIZE_X;
                    dy = HOTSPOT_NODE / MESH_SIZE_X;
                end else begin
                    dx = rng[3:0] % MESH_SIZE_X;
                    dy = rng[7:4] % MESH_SIZE_Y;
                end
            end

            TRANSPOSE: begin
                // Swap x and y
                dx = src_y_l % MESH_SIZE_X;
                dy = src_x_l % MESH_SIZE_Y;
            end

            BIT_REVERSAL: begin
                // Reverse bits of node index
                node_idx = NODE_Y * MESH_SIZE_X + NODE_X;
                // Reverse 4-bit node index (for 4x4=16 nodes)
                dx = {node_idx[0], node_idx[1], node_idx[2], node_idx[3]} % MESH_SIZE_X;
                dy = ({node_idx[0], node_idx[1], node_idx[2], node_idx[3]} / MESH_SIZE_X) % MESH_SIZE_Y;
            end

            TORNADO: begin
                // (x + Mx/2 - 1) mod Mx
                dx = (NODE_X + MESH_SIZE_X/2 - 1) % MESH_SIZE_X;
                dy = NODE_Y % MESH_SIZE_Y;
            end

            default: begin
                dx = rng[3:0] % MESH_SIZE_X;
                dy = rng[7:4] % MESH_SIZE_Y;
            end
        endcase
    endfunction

    // -------------------------------------------------------
    // State machine
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state          <= IDLE;
            rng_state      <= SEED + NODE_X + NODE_Y * MESH_SIZE_X;
            dest_x_reg     <= '0;
            dest_y_reg     <= '0;
            body_count     <= '0;
            gap_counter    <= '0;
            inject_gap     <= (100 / (INJECT_RATE > 0 ? INJECT_RATE : 1));
            pkt_count      <= '0;
            total_injected <= '0;
            inject_data    <= '0;
            inject_valid   <= 1'b0;
            done           <= 1'b0;
        end else begin
            rng_state <= lfsr_next(rng_state);

            case (state)
                // -------------------------------------------
                IDLE: begin
                    inject_valid <= 1'b0;
                    if (done) begin
                        // All packets sent
                    end else if (gap_counter >= inject_gap) begin
                        gap_counter <= '0;
                        // Compute destination
                        get_dest(rng_state, dest_x_reg, dest_y_reg);
                        // Transition to header
                        state <= HEADER;
                    end else begin
                        gap_counter <= gap_counter + 1'b1;
                    end
                end

                // -------------------------------------------
                HEADER: begin
                    inject_data  <= make_header(dest_x_reg, dest_y_reg,
                                               22'(pkt_count));
                    inject_valid <= 1'b1;
                    if (inject_ready) begin
                        body_count <= PACKET_LEN - 2;   // body flits (excl header+tail)
                        state      <= (PACKET_LEN > 2) ? BODY : TAIL;
                    end
                end

                // -------------------------------------------
                BODY: begin
                    inject_data  <= make_body(dest_x_reg, dest_y_reg,
                                             22'(body_count));
                    inject_valid <= 1'b1;
                    if (inject_ready) begin
                        if (body_count == 0)
                            state <= TAIL;
                        else
                            body_count <= body_count - 1'b1;
                    end
                end

                // -------------------------------------------
                TAIL: begin
                    inject_data  <= make_tail(dest_x_reg, dest_y_reg,
                                             22'(pkt_count));
                    inject_valid <= 1'b1;
                    if (inject_ready) begin
                        inject_valid   <= 1'b0;
                        pkt_count      <= pkt_count + 1'b1;
                        total_injected <= total_injected + 1'b1;
                        if ((NUM_PACKETS > 0) && (pkt_count + 1 >= NUM_PACKETS)) begin
                            done  <= 1'b1;
                            state <= IDLE;
                        end else begin
                            // Randomize next gap slightly
                            inject_gap <= inject_gap + rng_state[1:0] - 1;
                            state      <= IDLE;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule : traffic_gen
