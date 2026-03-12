// ============================================================
// tb_mesh.sv
// Full 4×4 Mesh NoC Testbench
// ============================================================
// Instantiates the complete 4×4 mesh and exercises it with:
//   - 16 traffic generators (one per node)
//   - 16 monitors (one per node)
//   - 1 global scoreboard
//
// Simulation scenarios selected by SIM_MODE parameter:
//   0 = UNIFORM_RANDOM   (default)
//   1 = HOTSPOT          (all traffic to node (2,2))
//   2 = TRANSPOSE        ((x,y) → (y,x))
//
// After simulation, latency and throughput are printed.
// ============================================================

`timescale 1ns/1ps

`include "../rtl/noc_pkg.sv"

module tb_mesh;
    import noc_pkg::*;

    // -------------------------------------------------------
    // Simulation configuration
    // -------------------------------------------------------
    localparam int SIM_MODE      = 0;     // 0=uniform, 1=hotspot, 2=transpose
    localparam int INJECT_RATE   = 25;    // packets per 100 cycles per node
    localparam int PKTS_PER_NODE = 50;    // packets to inject per node
    localparam int PKT_LEN       = 3;     // flits per packet
    localparam int HOTSPOT_NODE  = 10;    // (x=2,y=2) hotspot target

    // -------------------------------------------------------
    // Clock and reset
    // -------------------------------------------------------
    logic clk = 0;
    logic rst_n;

    always #5 clk = ~clk;   // 100 MHz

    initial begin
        rst_n = 0;
        repeat(10) @(posedge clk);
        rst_n = 1;
    end

    // -------------------------------------------------------
    // DUT interface arrays
    // -------------------------------------------------------
    logic [DATA_WIDTH-1:0] pe_inject_data  [0:N_NODES-1];
    logic                  pe_inject_valid [0:N_NODES-1];
    logic                  pe_inject_ready [0:N_NODES-1];
    logic [DATA_WIDTH-1:0] pe_eject_data   [0:N_NODES-1];
    logic                  pe_eject_valid  [0:N_NODES-1];
    logic                  pe_eject_ready  [0:N_NODES-1];

    // -------------------------------------------------------
    // DUT instantiation
    // -------------------------------------------------------
    mesh_network #(
        .MX    (MESH_SIZE_X),
        .MY    (MESH_SIZE_Y),
        .DW    (DATA_WIDTH),
        .FIFO_D(FIFO_DEPTH),
        .NVC   (NUM_VC)
    ) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .pe_inject_data  (pe_inject_data),
        .pe_inject_valid (pe_inject_valid),
        .pe_inject_ready (pe_inject_ready),
        .pe_eject_data   (pe_eject_data),
        .pe_eject_valid  (pe_eject_valid),
        .pe_eject_ready  (pe_eject_ready)
    );

    // -------------------------------------------------------
    // Traffic generators (one per node)
    // -------------------------------------------------------
    logic        tg_done         [0:N_NODES-1];
    logic [31:0] tg_injected     [0:N_NODES-1];

    genvar gn;
    generate
        for (gn = 0; gn < N_NODES; gn++) begin : gen_tg
            traffic_gen #(
                .NODE_X          (gn % MESH_SIZE_X),
                .NODE_Y          (gn / MESH_SIZE_X),
                .INJECT_RATE     (INJECT_RATE),
                .TRAFFIC_PATTERN (SIM_MODE),
                .HOTSPOT_NODE    (HOTSPOT_NODE),
                .HOTSPOT_FRAC    (50),
                .NUM_PACKETS     (PKTS_PER_NODE),
                .PACKET_LEN      (PKT_LEN),
                .SEED            (gn * 7 + 100)
            ) u_tg (
                .clk            (clk),
                .rst_n          (rst_n),
                .inject_data    (pe_inject_data [gn]),
                .inject_valid   (pe_inject_valid[gn]),
                .inject_ready   (pe_inject_ready[gn]),
                .done           (tg_done       [gn]),
                .total_injected (tg_injected   [gn])
            );
        end
    endgenerate

    // -------------------------------------------------------
    // Monitors (one per node)
    // -------------------------------------------------------
    logic [31:0] mon_received     [0:N_NODES-1];
    logic [63:0] mon_total_lat    [0:N_NODES-1];
    logic [31:0] mon_max_lat      [0:N_NODES-1];
    logic [31:0] mon_min_lat      [0:N_NODES-1];

    generate
        for (gn = 0; gn < N_NODES; gn++) begin : gen_mon
            monitor #(
                .NODE_X (gn % MESH_SIZE_X),
                .NODE_Y (gn / MESH_SIZE_X),
                .NODE_ID(gn)
            ) u_mon (
                .clk           (clk),
                .rst_n         (rst_n),
                .eject_data    (pe_eject_data  [gn]),
                .eject_valid   (pe_eject_valid [gn]),
                .eject_ready   (pe_eject_ready [gn]),
                .pkts_received (mon_received  [gn]),
                .total_latency (mon_total_lat [gn]),
                .max_latency   (mon_max_lat   [gn]),
                .min_latency   (mon_min_lat   [gn])
            );
        end
    endgenerate

    // -------------------------------------------------------
    // Scoreboard
    // -------------------------------------------------------
    logic [31:0] sb_sent, sb_received, sb_errors;
    logic        sb_all_done;

    scoreboard #(
        .TOTAL_NODES (N_NODES),
        .MAX_IN_FLIGHT(512)
    ) u_sb (
        .clk           (clk),
        .rst_n         (rst_n),
        .inject_data   (pe_inject_data),
        .inject_valid  (pe_inject_valid),
        .inject_ready  (pe_inject_ready),
        .eject_data    (pe_eject_data),
        .eject_valid   (pe_eject_valid),
        .total_sent    (sb_sent),
        .total_received(sb_received),
        .total_errors  (sb_errors),
        .all_done      (sb_all_done)
    );

    // -------------------------------------------------------
    // Wait for all generators to finish, then drain
    // -------------------------------------------------------
    logic all_tg_done;
    always_comb begin
        all_tg_done = &{tg_done[15], tg_done[14], tg_done[13], tg_done[12],
                        tg_done[11], tg_done[10], tg_done[ 9], tg_done[ 8],
                        tg_done[ 7], tg_done[ 6], tg_done[ 5], tg_done[ 4],
                        tg_done[ 3], tg_done[ 2], tg_done[ 1], tg_done[ 0]};
    end

    // -------------------------------------------------------
    // Simulation control
    // -------------------------------------------------------
    integer total_pkts_received;
    longint avg_latency;
    longint sum_lat;
    longint sum_rx;

    initial begin
        $dumpfile("tb_mesh.vcd");
        $dumpvars(0, tb_mesh);

        $display("===============================================");
        $display("  NoC 4x4 Mesh Simulation");
        $display("  Mode: %0s  Rate: %0d%%  Pkts/node: %0d",
                 (SIM_MODE==0) ? "UNIFORM" :
                 (SIM_MODE==1) ? "HOTSPOT" : "TRANSPOSE",
                 INJECT_RATE, PKTS_PER_NODE);
        $display("===============================================");

        // Wait for reset
        @(posedge rst_n);
        repeat(5) @(posedge clk);

        // Wait for all generators to complete
        wait (all_tg_done);
        $display("[TB] All traffic generators done at t=%0t", $time);

        // Drain: wait until scoreboard confirms all received
        // or timeout
        fork
            begin
                wait (sb_all_done);
                $display("[TB] All packets confirmed received at t=%0t", $time);
            end
            begin
                // Drain timeout: 5000 cycles after injection ends
                repeat(5000) @(posedge clk);
                $display("[TB] Drain timeout — some packets may be in flight");
            end
        join_any

        // -----------------------------------------------
        // Print final statistics
        // -----------------------------------------------
        repeat(10) @(posedge clk);

        $display("\n=== GLOBAL STATISTICS ===");
        $display("  Packets injected  : %0d", sb_sent);
        $display("  Packets received  : %0d", sb_received);
        $display("  Errors            : %0d", sb_errors);

        sum_lat = 0;
        sum_rx  = 0;
        for (int i = 0; i < N_NODES; i++) begin
            sum_lat += mon_total_lat[i];
            sum_rx  += mon_received[i];
        end
        if (sum_rx > 0)
            $display("  Global avg latency: %0d cycles", sum_lat / sum_rx);

        $display("\n=== PER-NODE LATENCY TABLE ===");
        $display("  Node(x,y)  | Received | Avg Lat | Min | Max");
        $display("  -----------+----------+---------+-----+-----");
        for (int i = 0; i < N_NODES; i++) begin
            if (mon_received[i] > 0)
                $display("  Node(%0d,%0d)  |  %3d     |   %4d  | %3d | %3d",
                         i % MESH_SIZE_X, i / MESH_SIZE_X,
                         mon_received[i],
                         mon_total_lat[i] / mon_received[i],
                         mon_min_lat[i],
                         mon_max_lat[i]);
        end

        $display("\n=== SIMULATION COMPLETE ===\n");

        if (sb_errors == 0 && sb_received == sb_sent)
            $display("OVERALL RESULT: *** PASS ***\n");
        else
            $display("OVERALL RESULT: *** FAIL *** (errors=%0d)\n", sb_errors);

        $finish;
    end

    // -------------------------------------------------------
    // Global watchdog
    // -------------------------------------------------------
    initial begin
        #10_000_000;  // 10ms @ 1ns resolution = 1M cycles
        $error("[TB] Global watchdog timeout!");
        $finish;
    end

endmodule : tb_mesh
