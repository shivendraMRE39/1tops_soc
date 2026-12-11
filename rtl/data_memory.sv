`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: data_memory
// Description: 4KB Synchronous Data SRAM (1024 words x 32 bits).
//              Targeted for TSMC 28nm ASIC standard cell / SRAM Macro synthesis.
//
// Key Silicon Features:
// 1. Eliminates non-synthesizable 32,768-bit asynchronous reset loop.
// 2. Synchronous clock-edge read operation (required by foundry SRAM macros).
// 3. Byte-lane write masking using ByteEnable[3:0].
// 4. TSMC 28nm SRAM Macro (TS1N28HPCPHVTB1024X32M4SW) instantiation under USE_TSMC_MACRO.
//////////////////////////////////////////////////////////////////////////////////

module data_memory (
    input  logic        clk,
    input  logic        rst_n,          // Active-low asynchronous reset
    input  logic [31:0] A,              // 32-bit byte address from LSU
    input  logic [31:0] WD,             // 32-bit formatted write data
    input  logic        WE,             // Write enable (1 = Write, 0 = Read)
    input  logic [3:0]  ByteEnable,     // Byte lane write strobes
    output logic [31:0] RD              // 32-bit synchronous read data output
);

    // Word address: 10 bits decode 1024 unique 32-bit words (4096 bytes)
    wire [9:0] word_addr;
    assign word_addr = A[11:2];

`ifdef USE_SCL_MACRO
    // =========================================================================
    // SCL 180nm Synchronous Dual-Port SRAM Macros with Byte-Lane Write Masking
    // 4 x rd3_1024x8 (1024 words x 8 bits each = 4096 bytes total)
    // =========================================================================
    // Byte Lane 0: bits [7:0]
    rd3_1024x8 u_dmem_byte0 (
        .A1    (word_addr),
        .CE1   (clk),
        .WEB1  (~(WE & ByteEnable[0])),
        .OEB1  (1'b0),
        .CSB1  (1'b0),
        .I1    (WD[7:0]),
        .O1    (RD[7:0]),

        .A2    (10'd0),
        .CE2   (clk),
        .WEB2  (1'b1),
        .OEB2  (1'b1),
        .CSB2  (1'b1),
        .I2    (8'd0),
        .O2    ()
    );

    // Byte Lane 1: bits [15:8]
    rd3_1024x8 u_dmem_byte1 (
        .A1    (word_addr),
        .CE1   (clk),
        .WEB1  (~(WE & ByteEnable[1])),
        .OEB1  (1'b0),
        .CSB1  (1'b0),
        .I1    (WD[15:8]),
        .O1    (RD[15:8]),

        .A2    (10'd0),
        .CE2   (clk),
        .WEB2  (1'b1),
        .OEB2  (1'b1),
        .CSB2  (1'b1),
        .I2    (8'd0),
        .O2    ()
    );

    // Byte Lane 2: bits [23:16]
    rd3_1024x8 u_dmem_byte2 (
        .A1    (word_addr),
        .CE1   (clk),
        .WEB1  (~(WE & ByteEnable[2])),
        .OEB1  (1'b0),
        .CSB1  (1'b0),
        .I1    (WD[23:16]),
        .O1    (RD[23:16]),

        .A2    (10'd0),
        .CE2   (clk),
        .WEB2  (1'b1),
        .OEB2  (1'b1),
        .CSB2  (1'b1),
        .I2    (8'd0),
        .O2    ()
    );

    // Byte Lane 3: bits [31:24]
    rd3_1024x8 u_dmem_byte3 (
        .A1    (word_addr),
        .CE1   (clk),
        .WEB1  (~(WE & ByteEnable[3])),
        .OEB1  (1'b0),
        .CSB1  (1'b0),
        .I1    (WD[31:24]),
        .O1    (RD[31:24]),

        .A2    (10'd0),
        .CE2   (clk),
        .WEB2  (1'b1),
        .OEB2  (1'b1),
        .CSB2  (1'b1),
        .I2    (8'd0),
        .O2    ()
    );

`elsif USE_TSMC_MACRO
    // =========================================================================
    // TSMC 28nm High-Density Single-Port / Two-Port SRAM Macro
    // =========================================================================
    // Active-low bit-write masks: 0 = write this bit, 1 = preserve this bit
    wire [31:0] bweb_mask;
    assign bweb_mask = { {8{~ByteEnable[3]}},
                         {8{~ByteEnable[2]}},
                         {8{~ByteEnable[1]}},
                         {8{~ByteEnable[0]}} };

    TS1N28HPCPHVTB1024X32M4SW u_dmem (
        .CLK   (clk),
        .CEB   (1'b0),              // Chip Enable Bar: active low (clock memory each cycle)
        .WEB   (~WE),               // Write Enable Bar: 0 = write, 1 = read
        .BWEB  (bweb_mask),         // Byte-level bit-write enable mask
        .A     (word_addr),         // 10-bit word address
        .D     (WD),                // 32-bit data input
        .Q     (RD)                 // 32-bit data output
    );

`else
    // =========================================================================
    // Behavioral ASIC Model (Pure Synchronous Standard Cell / Simulation)
    // =========================================================================
    logic [31:0] Mem [0:1023];

    // Synchronous Write Operation with Byte Lane Enables
    always_ff @(posedge clk) begin
        if (WE) begin
            if (ByteEnable[0]) Mem[word_addr][ 7: 0] <= WD[ 7: 0];
            if (ByteEnable[1]) Mem[word_addr][15: 8] <= WD[15: 8];
            if (ByteEnable[2]) Mem[word_addr][23:16] <= WD[23:16];
            if (ByteEnable[3]) Mem[word_addr][31:24] <= WD[31:24];
        end
    end

    // Combinational read for single-cycle RISC-V M-stage LSU
    assign RD = Mem[word_addr];

`endif

endmodule
