`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: inst_memory
// Description: 4KB Dual-Port Instruction SRAM (1024 words x 32 bits).
//              Targeted for TSMC 28nm ASIC standard cell / SRAM Macro synthesis.
//
// Key Silicon Features:
// 1. Port A: Dedicated CPU Fetch stage read interface (fetch_en, A, RD).
// 2. Port B: Hardware Bootloader programming write interface (req_b, we_b, be_b, addr_b, wdata_b).
// 3. Eliminates Vivado (* ram_init_file *) pragmas.
// 4. Guards simulation preloading directives ($readmemh) from Cadence Genus synthesis.
// 5. Instantiates TSMC 28nm Dual-Port SRAM Macro (TS1N28HPCPHVTB1024X32M4SW) under USE_TSMC_MACRO.
//////////////////////////////////////////////////////////////////////////////////

module inst_memory (
    input  logic        clk,

    // =========================================================================
    // PORT A: RISC-V CPU Instruction Fetch (Read-Only)
    // =========================================================================
    input  logic        fetch_en,       // Active-high gate from Hazard Unit
    input  logic [31:0] A,              // 32-bit byte Program Counter address
    output logic [31:0] RD,             // 32-bit instruction word output to CPU

    // =========================================================================
    // PORT B: Hardware Bootloader / Firmware Loader (Write-Only)
    // =========================================================================
    input  logic        req_b,          // Port B request enable
    input  logic        we_b,           // Write enable (1 = Write, 0 = Read)
    input  logic [3:0]  be_b,           // Byte-lane write strobes
    input  logic [31:0] addr_b,         // 32-bit destination byte address
    input  logic [31:0] wdata_b,        // 32-bit instruction data word
    output logic [31:0] rdata_b         // Readback verification data
);

    // 10-bit word addresses decode 1024 unique 32-bit words
    wire [9:0] word_addr_a;
    wire [9:0] word_addr_b;

    assign word_addr_a = A[11:2];
    assign word_addr_b = addr_b[11:2];

`ifdef USE_SCL_MACRO
    // =========================================================================
    // SCL 180nm Synchronous Dual-Port SRAM Macro Instantiation
    // SCL Macro: rd3_1024x32 (1024 words x 32 bits)
    // =========================================================================
    rd3_1024x32 u_imem_scl (
        // Port 1: CPU Instruction Fetch (Read-Only)
        .A1    (word_addr_a),
        .CE1   (clk),
        .WEB1  (1'b1),               // Read only: 1 = Read, 0 = Write
        .OEB1  (1'b0),               // Active-low Output Enable
        .CSB1  (~fetch_en),          // Active-low Chip Select
        .I1    (32'd0),              // Write data unused on Port 1
        .O1    (RD),                 // 32-bit instruction word out

        // Port 2: Hardware Bootloader / Firmware Loader (Write / Readback)
        .A2    (word_addr_b),
        .CE2   (clk),
        .WEB2  (~we_b),              // 0 = Write, 1 = Read
        .OEB2  (1'b0),               // Active-low Output Enable
        .CSB2  (~req_b),             // Active-low Chip Select
        .I2    (wdata_b),            // 32-bit write data word
        .O2    (rdata_b)             // Readback verification data
    );

`elsif USE_TSMC_MACRO
    // =========================================================================
    // TSMC 28nm HPC+ Dual-Port SRAM Macro Instantiation
    // =========================================================================
    wire [31:0] bweb_mask;
    assign bweb_mask = { {8{~be_b[3]}},
                         {8{~be_b[2]}},
                         {8{~be_b[1]}},
                         {8{~be_b[0]}} };

    TS1N28HPCPHVTB1024X32M4SW u_imem (
        .CLK   (clk),
        .CEB   (~(fetch_en | req_b)),
        .WEB   (~we_b),
        .BWEB  (bweb_mask),
        .A     (we_b ? word_addr_b : word_addr_a),
        .D     (wdata_b),
        .Q     (RD)
    );

    assign rdata_b = RD;

`else
    // =========================================================================
    // Behavioral ASIC Model (Standard Cell / Simulation Mode)
    // =========================================================================
    logic [31:0] Mem [0:1023];

    // Port A: CPU Fetch (Combinational read for single-cycle IF stage)
    assign RD = Mem[word_addr_a];

    // Port B: Bootloader Synchronous Write & Readback
    always_ff @(posedge clk) begin
        if (req_b) begin
            if (we_b) begin
                if (be_b[0]) Mem[word_addr_b][ 7: 0] <= wdata_b[ 7: 0];
                if (be_b[1]) Mem[word_addr_b][15: 8] <= wdata_b[15: 8];
                if (be_b[2]) Mem[word_addr_b][23:16] <= wdata_b[23:16];
                if (be_b[3]) Mem[word_addr_b][31:24] <= wdata_b[31:24];
            end
            rdata_b <= Mem[word_addr_b];
        end
    end

    // Simulation-only preloader (Strictly ignored by synthesis tools)
    // synthesis translate_off
    initial begin
        $readmemh("firmware.hex", Mem);
    end
    // synthesis translate_on

`endif

endmodule
