// ============================================================
// monitor.sv
// Packet Monitor and Latency Tracker
// ============================================================
// Observes the ejection port of each router's LOCAL output.
// For every packet received:
//   - Logs source, destination, packet ID, timestamp
//   - Computes per-packet latency
//   - Accumulates statistics
// ============================================================

`timescale 1ns/1ps

`include "../rtl/noc_pkg.sv"

module monitor
    import noc_pkg::*;
#(
    parameter int NODE_X  = 0,
    parameter int NODE_Y  = 0,
    parameter int NODE_ID = 0
)(
    input logic clk,
    input logic rst_n,

    // Observed ejection port
    input logic [DATA_WIDTH-1:0] eject_data,
    input logic                  eject_valid,
    output logic                 eject_ready,

    // Statistics outputs
    output logic [31:0] pkts_received,
    output logic [63:0] total_latency,    // Sum of all packet latencies (in cycles)
    output logic [31:0] max_latency,
    output logic [31:0] min_latency
);

    // -------------------------------------------------------
    // Always ready to accept (monitor never stalls)
    // -------------------------------------------------------
    assign eject_ready = 1'b1;

    // -------------------------------------------------------
    // In-flight packet tracking table
    // Key: packet_id (lower 22 bits of payload)
    // Value: injection timestamp (cycle when header was seen)
    //
    // For a real design we'd have a CAM; here we use a simple
    // array indexed by the low bits of the packet ID.
    // -------------------------------------------------------
    localparam TRACK_DEPTH = 256;
    logic [63:0] inject_time [0:TRACK_DEPTH-1];
    logic        in_flight   [0:TRACK_DEPTH-1];

    // -------------------------------------------------------
    // Timestamp counter
    // -------------------------------------------------------
    logic [63:0] cycle_count;

    always_ff @(posedge clk) begin
        if (!rst_n) cycle_count <= '0;
        else        cycle_count <= cycle_count + 1'b1;
    end

    // -------------------------------------------------------
    // Flit field extraction
    // -------------------------------------------------------
    logic [3:0]  rx_dest_x, rx_dest_y;
    logic [1:0]  rx_ftype;
    logic [21:0] rx_payload;

    assign rx_dest_x  = eject_data[31:28];
    assign rx_dest_y  = eject_data[27:24];
    assign rx_ftype   = eject_data[23:22];
    assign rx_payload = eject_data[21:0];

    // -------------------------------------------------------
    // Statistics registers
    // -------------------------------------------------------
    logic [31:0] lat;

    initial begin
        pkts_received = '0;
        total_latency = '0;
        max_latency   = '0;
        min_latency   = 32'hFFFF_FFFF;
        for (int i = 0; i < TRACK_DEPTH; i++) begin
            inject_time[i] = '0;
            in_flight[i]   = 1'b0;
        end
    end

    // -------------------------------------------------------
    // Observation logic
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pkts_received <= '0;
            total_latency <= '0;
            max_latency   <= '0;
            min_latency   <= 32'hFFFF_FFFF;
            for (int i = 0; i < TRACK_DEPTH; i++) begin
                inject_time[i] <= '0;
                in_flight[i]   <= 1'b0;
            end
        end else if (eject_valid) begin
            // ------------------------------------------------
            // Header flit: record injection time
            // (Re-use payload[7:0] as packet ID)
            // ------------------------------------------------
            if (rx_ftype == FLIT_HEAD || rx_ftype == FLIT_SOLO) begin
                inject_time[rx_payload[7:0]] <= cycle_count;
                in_flight  [rx_payload[7:0]] <= 1'b1;
            end

            // ------------------------------------------------
            // Tail / Solo flit: compute latency
            // ------------------------------------------------
            if (rx_ftype == FLIT_TAIL || rx_ftype == FLIT_SOLO) begin
                if (in_flight[rx_payload[7:0]]) begin
                    lat = 32'(cycle_count - inject_time[rx_payload[7:0]]);
                    pkts_received <= pkts_received + 1'b1;
                    total_latency <= total_latency + lat;
                    if (lat > max_latency) max_latency <= lat;
                    if (lat < min_latency) min_latency <= lat;
                    in_flight[rx_payload[7:0]] <= 1'b0;

                    // Display log (simulation only)
                    // pragma translate_off
                    $display("[MONITOR] t=%0t  Node(%0d,%0d) received pkt id=%0d  latency=%0d cycles",
                             $time, NODE_X, NODE_Y, rx_payload[7:0], lat);
                    // pragma translate_on
                end
            end

            // ------------------------------------------------
            // Destination check
            // ------------------------------------------------
            // pragma translate_off
            if (rx_dest_x != NODE_X[3:0] || rx_dest_y != NODE_Y[3:0]) begin
                $error("[MONITOR ERROR] t=%0t  Packet misrouted to Node(%0d,%0d) but dest=(%0d,%0d)!",
                       $time, NODE_X, NODE_Y, rx_dest_x, rx_dest_y);
            end
            // pragma translate_on
        end
    end

    // -------------------------------------------------------
    // Print summary at end of simulation
    // pragma translate_off
    // -------------------------------------------------------
    final begin
        if (pkts_received > 0) begin
            $display("=== MONITOR SUMMARY Node(%0d,%0d) ===", NODE_X, NODE_Y);
            $display("  Packets received : %0d",   pkts_received);
            $display("  Avg latency      : %0d cycles",
                     total_latency / pkts_received);
            $display("  Min latency      : %0d cycles", min_latency);
            $display("  Max latency      : %0d cycles", max_latency);
        end
    end
    // pragma translate_on

endmodule : monitor
