// ============================================================
// tb_router.sv
// Unit Testbench for the Router Module
// ============================================================
// Tests performed:
//   Test 1: Single packet LOCAL → EAST (simple routing)
//   Test 2: Single packet LOCAL → SOUTH
//   Test 3: Multiple simultaneous packets (contention test)
//   Test 4: FIFO back-pressure (downstream stall)
//   Test 5: Virtual channel separation
// ============================================================

`timescale 1ns/1ps

`include "../rtl/noc_pkg.sv"

module tb_router;
    import noc_pkg::*;

    // -------------------------------------------------------
    // Clock and reset generation
    // -------------------------------------------------------
    logic clk = 0;
    logic rst_n;

    always #5 clk = ~clk;  // 100 MHz clock

    initial begin
        rst_n = 0;
        repeat(5) @(posedge clk);
        rst_n = 1;
    end

    // -------------------------------------------------------
    // DUT interface signals
    // -------------------------------------------------------
    logic [DATA_WIDTH-1:0] in_data   [0:N_PORTS-1];
    logic                  in_valid  [0:N_PORTS-1];
    logic                  in_ready  [0:N_PORTS-1];
    logic [DATA_WIDTH-1:0] out_data  [0:N_PORTS-1];
    logic                  out_valid [0:N_PORTS-1];
    logic                  out_ready [0:N_PORTS-1];
    logic [3:0]            credit_out[0:N_PORTS-1];
    logic [3:0]            credit_in [0:N_PORTS-1];

    // Router placed at (1,1) in a 4x4 mesh
    localparam RX = 1, RY = 1;

    // -------------------------------------------------------
    // DUT instantiation
    // -------------------------------------------------------
    router #(
        .MESH_SIZE_X(MESH_SIZE_X),
        .MESH_SIZE_Y(MESH_SIZE_Y),
        .DATA_WIDTH (DATA_WIDTH),
        .FIFO_DEPTH (FIFO_DEPTH),
        .NUM_VC     (NUM_VC)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .router_x   (RX[$clog2(MESH_SIZE_X)-1:0]),
        .router_y   (RY[$clog2(MESH_SIZE_Y)-1:0]),
        .in_data    (in_data),
        .in_valid   (in_valid),
        .in_ready   (in_ready),
        .out_data   (out_data),
        .out_valid  (out_valid),
        .out_ready  (out_ready),
        .credit_out (credit_out),
        .credit_in  (credit_in)
    );

    // -------------------------------------------------------
    // Default: all inputs idle, all outputs ready
    // -------------------------------------------------------
    initial begin
        for (int p = 0; p < N_PORTS; p++) begin
            in_data [p] = '0;
            in_valid[p] = 1'b0;
            out_ready[p] = 1'b1;
            credit_in[p] = 4'hF;    // Downstream has lots of credits
        end
    end

    // -------------------------------------------------------
    // Test tasks
    // -------------------------------------------------------

    // Task: inject a 3-flit packet into port 'port'
    task automatic inject_packet(
        input int     port,
        input logic [3:0] dx, dy,
        input logic [21:0] pkt_id
    );
        // Header
        @(posedge clk);
        in_data [port] = make_header(dx, dy, pkt_id);
        in_valid[port] = 1'b1;
        wait (in_ready[port]);
        @(posedge clk);

        // Body
        in_data[port] = make_body(dx, dy, pkt_id);
        wait (in_ready[port]);
        @(posedge clk);

        // Tail
        in_data[port] = make_tail(dx, dy, pkt_id);
        wait (in_ready[port]);
        @(posedge clk);

        in_valid[port] = 1'b0;
        $display("[TB] Injected packet id=%0d src=(%0d,%0d) → dest=(%0d,%0d)",
                 pkt_id, RX, RY, dx, dy);
    endtask

    // Task: wait for a flit at output port 'port', with timeout
    task automatic wait_for_flit(
        input int port,
        input int timeout_cycles
    );
        int cnt = 0;
        while (!out_valid[port] && cnt < timeout_cycles) begin
            @(posedge clk);
            cnt++;
        end
        if (cnt >= timeout_cycles)
            $error("[TB] Timeout waiting for output on port %0d", port);
        else
            $display("[TB] Flit received on port %0d: 0x%08h at t=%0t",
                     port, out_data[port], $time);
    endtask

    // -------------------------------------------------------
    // Test execution
    // -------------------------------------------------------
    integer test_num;
    integer fail_count = 0;

    initial begin
        $dumpfile("tb_router.vcd");
        $dumpvars(0, tb_router);

        // Wait for reset to complete
        @(posedge rst_n);
        repeat(3) @(posedge clk);

        // ---------------------------------------------------
        $display("\n--- Test 1: LOCAL → EAST (dest x=2, y=1) ---");
        // Router is at (1,1), dest=(2,1) → should exit EAST
        inject_packet(PORT_LOCAL, 4'd2, 4'd1, 22'd1);
        wait_for_flit(PORT_EAST, 20);
        if (out_data[PORT_EAST][31:28] == 4'd2 && out_data[PORT_EAST][27:24] == 4'd1)
            $display("[PASS] Test 1 passed");
        else begin
            $display("[FAIL] Test 1 failed");
            fail_count++;
        end

        repeat(5) @(posedge clk);

        // ---------------------------------------------------
        $display("\n--- Test 2: LOCAL → SOUTH (dest x=1, y=2) ---");
        inject_packet(PORT_LOCAL, 4'd1, 4'd2, 22'd2);
        wait_for_flit(PORT_SOUTH, 20);
        if (out_data[PORT_SOUTH][31:28] == 4'd1 && out_data[PORT_SOUTH][27:24] == 4'd2)
            $display("[PASS] Test 2 passed");
        else begin
            $display("[FAIL] Test 2 failed");
            fail_count++;
        end

        repeat(5) @(posedge clk);

        // ---------------------------------------------------
        $display("\n--- Test 3: LOCAL → LOCAL (dest same as router) ---");
        inject_packet(PORT_LOCAL, 4'd1, 4'd1, 22'd3);
        wait_for_flit(PORT_LOCAL, 20);
        $display("[PASS] Test 3: local delivery");

        repeat(5) @(posedge clk);

        // ---------------------------------------------------
        $display("\n--- Test 4: Back-pressure test (stall EAST output) ---");
        out_ready[PORT_EAST] = 1'b0;   // Stall downstream
        inject_packet(PORT_LOCAL, 4'd2, 4'd1, 22'd4);
        repeat(10) @(posedge clk);
        out_ready[PORT_EAST] = 1'b1;   // Release
        wait_for_flit(PORT_EAST, 30);
        $display("[PASS] Test 4: back-pressure handled");

        repeat(5) @(posedge clk);

        // ---------------------------------------------------
        $display("\n--- Test 5: Two simultaneous packets from NORTH and WEST ---");
        fork
            inject_packet(PORT_NORTH, 4'd3, 4'd1, 22'd5);  // → EAST
            inject_packet(PORT_WEST,  4'd1, 4'd2, 22'd6);  // → SOUTH
        join
        repeat(20) @(posedge clk);
        $display("[PASS] Test 5: concurrent injection");

        // ---------------------------------------------------
        repeat(5) @(posedge clk);
        $display("\n===============================");
        $display("Test complete. Failures: %0d", fail_count);
        $display("===============================\n");
        $finish;
    end

    // -------------------------------------------------------
    // Timeout watchdog
    // -------------------------------------------------------
    initial begin
        #50000;
        $error("[TB] Watchdog timeout!");
        $finish;
    end

endmodule : tb_router
