// ============================================================
// fifo.sv
// Parameterizable Synchronous FIFO Buffer
// Used as input buffers at each router port
// ============================================================
// Parameters:
//   DATA_WIDTH : Width of each data word (default 32 bits)
//   DEPTH      : Number of entries in FIFO (default 8)
// ============================================================

`timescale 1ns/1ps

module fifo #(
    parameter DATA_WIDTH = 32,
    parameter DEPTH      = 8
)(
    input  logic                  clk,
    input  logic                  rst_n,       // Active-low synchronous reset

    // Write interface
    input  logic                  wr_en,       // Write enable
    input  logic [DATA_WIDTH-1:0] wr_data,     // Data to write

    // Read interface
    input  logic                  rd_en,       // Read enable
    output logic [DATA_WIDTH-1:0] rd_data,     // Data read out

    // Status signals
    output logic                  full,        // FIFO is full
    output logic                  empty,       // FIFO is empty
    output logic [$clog2(DEPTH):0] count       // Number of entries stored
);

    // -------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------
    localparam ADDR_WIDTH = $clog2(DEPTH);

    // -------------------------------------------------------
    // Internal storage array
    // -------------------------------------------------------
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // -------------------------------------------------------
    // Head and tail pointers (extra bit for full/empty detection)
    // -------------------------------------------------------
    logic [ADDR_WIDTH:0] wr_ptr;   // Write pointer
    logic [ADDR_WIDTH:0] rd_ptr;   // Read pointer

    // -------------------------------------------------------
    // Write logic
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= '0;
        end else if (wr_en && !full) begin
            mem[wr_ptr[ADDR_WIDTH-1:0]] <= wr_data;
            wr_ptr <= wr_ptr + 1'b1;
        end
    end

    // -------------------------------------------------------
    // Read logic
    // -------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr  <= '0;
            rd_data <= '0;
        end else if (rd_en && !empty) begin
            rd_data <= mem[rd_ptr[ADDR_WIDTH-1:0]];
            rd_ptr  <= rd_ptr + 1'b1;
        end
    end

    // -------------------------------------------------------
    // Full / Empty / Count flags
    // The MSB of each pointer tells us if we've wrapped around
    // -------------------------------------------------------
    assign full  = (wr_ptr[ADDR_WIDTH] != rd_ptr[ADDR_WIDTH]) &&
                   (wr_ptr[ADDR_WIDTH-1:0] == rd_ptr[ADDR_WIDTH-1:0]);
    assign empty = (wr_ptr == rd_ptr);
    assign count = wr_ptr - rd_ptr;

    // -------------------------------------------------------
    // Assertions (synthesis OFF, simulation only)
    // -------------------------------------------------------
    // pragma translate_off
    always_ff @(posedge clk) begin
        if (rst_n) begin
            FIFO_OVERFLOW  : assert (!wr_en || !full)
                else $error("FIFO overflow at time %0t", $time);
            FIFO_UNDERFLOW : assert (!rd_en || !empty)
                else $error("FIFO underflow at time %0t", $time);
        end
    end
    // pragma translate_on

endmodule : fifo
