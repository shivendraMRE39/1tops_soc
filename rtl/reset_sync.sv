`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: reset_sync
// Description: Two-Stage Asynchronous Assert, Synchronous Deassert Reset Synchronizer.
//              Targeted for TSMC 28nm standard cell ASIC synthesis.
//
// Key Silicon Features:
// 1. Asynchronous Reset Assertion: An external reset immediately forces internal
//    registers to reset without waiting for a clock edge.
// 2. Synchronous Reset Deassertion: The release of reset passes through two D-flip-flops
//    clocked by the system clock, eliminating metastability and ensuring clean startup.
// 3. Includes (* async_reg = "true" *) attribute to instruct physical layout and
//    compiler tools to place the two synchronizer flip-flops in close proximity.
//////////////////////////////////////////////////////////////////////////////////

module reset_sync (
    input  logic clk,           // System clock
    input  logic rst_n_in,      // Raw external asynchronous reset from pad (active-low)
    output logic rst_n_out      // Clean synchronized reset to internal core logic
);

    // Two-stage synchronizer flip-flop chain
    // Marked with synthesis attribute to preserve cells and prevent logic merging
    (* async_reg = "true" *) logic sync_stage1;
    (* async_reg = "true" *) logic sync_stage2;

    always_ff @(posedge clk or negedge rst_n_in) begin
        if (!rst_n_in) begin
            sync_stage1 <= 1'b0;
            sync_stage2 <= 1'b0;
        end else begin
            sync_stage1 <= 1'b1;
            sync_stage2 <= sync_stage1;
        end
    end

    assign rst_n_out = sync_stage2;

endmodule
