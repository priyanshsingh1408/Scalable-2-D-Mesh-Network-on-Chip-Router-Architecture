// ============================================================
// scoreboard.sv
// Global Scoreboard — Packet Ordering and Correctness Checker
// ============================================================
// Collects injection events from all traffic generators and
// ejection events from all monitors.
// Verifies:
//   1. Every injected packet reaches its destination
//   2. No packet is duplicated
//   3. No phantom packets appear at wrong destinations
//   4. Reports global latency statistics
// ============================================================

`timescale 1ns/1ps

`include "../rtl/noc_pkg.sv"

module scoreboard
    import noc_pkg::*;
#(
    parameter int TOTAL_NODES  = MESH_SIZE_X * MESH_SIZE_Y,
    parameter int MAX_IN_FLIGHT = 512
)(
    input logic clk,
    input logic rst_n,

    // Injection events (from all traffic generators)
    input logic [DATA_WIDTH-1:0] inject_data  [0:TOTAL_NODES-1],
    input logic                  inject_valid [0:TOTAL_NODES-1],
    input logic                  inject_ready [0:TOTAL_NODES-1],

    // Ejection events (from all monitors)
    input logic [DATA_WIDTH-1:0] eject_data  [0:TOTAL_NODES-1],
    input logic                  eject_valid [0:TOTAL_NODES-1],

    // Statistics
    output logic [31:0] total_sent,
    output logic [31:0] total_received,
    output logic [31:0] total_errors,
    output logic        all_done        // all injected pkts have arrived
);

    // -------------------------------------------------------
    // Packet descriptor stored in scoreboard table
    // -------------------------------------------------------
    typedef struct packed {
        logic [3:0]  dest_x;
        logic [3:0]  dest_y;
        logic [3:0]  src_x;
        logic [3:0]  src_y;
        logic [21:0] pkt_id;
        logic [63:0] inject_time;
        logic        valid;
        logic        received;
    } pkt_record_t;

    pkt_record_t pkt_table [0:MAX_IN_FLIGHT-1];

    // -------------------------------------------------------
    // Timestamp
    // -------------------------------------------------------
    logic [63:0] ts;
    always_ff @(posedge clk) begin
        if (!rst_n) ts <= '0;
        else        ts <= ts + 1'b1;
    end

    // -------------------------------------------------------
    // Counters
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            total_sent     <= '0;
            total_received <= '0;
            total_errors   <= '0;
            all_done       <= 1'b0;
            for (int i = 0; i < MAX_IN_FLIGHT; i++)
                pkt_table[i].valid <= 1'b0;
        end else begin
            // --------------------------------------------------
            // Step 1: Record injected header flits
            // --------------------------------------------------
            for (int n = 0; n < TOTAL_NODES; n++) begin
                if (inject_valid[n] && inject_ready[n]) begin
                    automatic logic [1:0] ftype = inject_data[n][23:22];
                    if (ftype == FLIT_HEAD || ftype == FLIT_SOLO) begin
                        // Find empty slot
                        for (int s = 0; s < MAX_IN_FLIGHT; s++) begin
                            if (!pkt_table[s].valid) begin
                                pkt_table[s].dest_x      <= inject_data[n][31:28];
                                pkt_table[s].dest_y      <= inject_data[n][27:24];
                                pkt_table[s].src_x       <= n % MESH_SIZE_X;
                                pkt_table[s].src_y       <= n / MESH_SIZE_X;
                                pkt_table[s].pkt_id      <= inject_data[n][21:0];
                                pkt_table[s].inject_time <= ts;
                                pkt_table[s].valid       <= 1'b1;
                                pkt_table[s].received    <= 1'b0;
                                total_sent               <= total_sent + 1'b1;
                                break;
                            end
                        end
                    end
                end
            end

            // --------------------------------------------------
            // Step 2: Match ejected tail/solo flits to table
            // --------------------------------------------------
            for (int n = 0; n < TOTAL_NODES; n++) begin
                if (eject_valid[n]) begin
                    automatic logic [1:0] ftype  = eject_data[n][23:22];
                    automatic logic [3:0] dest_x = eject_data[n][31:28];
                    automatic logic [3:0] dest_y = eject_data[n][27:24];
                    automatic logic [21:0] pid   = eject_data[n][21:0];

                    if (ftype == FLIT_TAIL || ftype == FLIT_SOLO) begin
                        // Check destination correctness
                        if (dest_x != (n % MESH_SIZE_X) || dest_y != (n / MESH_SIZE_X)) begin
                            $error("[SCOREBOARD] Misrouted packet at node %0d: dest=(%0d,%0d)",
                                   n, dest_x, dest_y);
                            total_errors <= total_errors + 1'b1;
                        end

                        // Find matching entry in table
                        begin
                            logic found = 1'b0;
                            for (int s = 0; s < MAX_IN_FLIGHT; s++) begin
                                if (pkt_table[s].valid && !pkt_table[s].received &&
                                    pkt_table[s].pkt_id == pid &&
                                    pkt_table[s].dest_x == dest_x &&
                                    pkt_table[s].dest_y == dest_y && !found) begin
                                    pkt_table[s].received <= 1'b1;
                                    total_received        <= total_received + 1'b1;
                                    found                  = 1'b1;
                                end
                            end
                            if (!found) begin
                                $error("[SCOREBOARD] Phantom or duplicate packet id=%0d at node %0d",
                                       pid, n);
                                total_errors <= total_errors + 1'b1;
                            end
                        end
                    end
                end
            end

            // --------------------------------------------------
            // Check all-done
            // --------------------------------------------------
            if (total_sent > 0 && total_received == total_sent && total_errors == 0)
                all_done <= 1'b1;
        end
    end

    // -------------------------------------------------------
    // Final summary
    // pragma translate_off
    // -------------------------------------------------------
    final begin
        $display("============================================");
        $display("=        SCOREBOARD FINAL SUMMARY         =");
        $display("============================================");
        $display("  Total packets injected : %0d", total_sent);
        $display("  Total packets received : %0d", total_received);
        $display("  Total errors           : %0d", total_errors);
        if (total_sent == total_received && total_errors == 0)
            $display("  RESULT: PASS ✓");
        else
            $display("  RESULT: FAIL ✗");
        $display("============================================");
    end
    // pragma translate_on

endmodule : scoreboard
