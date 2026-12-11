`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: memory_interface
// Description: Core Memory Interface Router.
//              Routes CPU load/store transactions to:
//                1. Local Synchronous Data RAM (0x0000_0000 - 0x0000_0FFF)
//                2. CLINT Direct-Mapped Timers (0x0000_2000 - 0x0000_DFFF)
//                3. Unified AXI4-Lite Subsystem:
//                   - APB Peripherals via AXI2APB Bridge (0x0000_1000 - 0x0000_1FFF)
//                   - Sensor Register File               (0x0000_E000 - 0x0000_EFFF)
//                   - PLIC Interrupt Controller          (0x0000_F000 - 0x0000_FFFF)
//
// Complies with 1-TOPS RISC-V SoC Project Signoff Checklist Item 3.11:
// All peripheral accesses (including APB) now flow strictly through the AXI4-Lite bus.
//////////////////////////////////////////////////////////////////////////////////

module memory_interface(
    input  logic        clk,
    input  logic        rst,

    // =========================================================================
    // RISC-V CPU Pipeline Interface (MEM Stage)
    // =========================================================================
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    input  logic        memwrite,
    input  logic        memread,
    input  logic [3:0]  byte_strobeM,
    output logic [31:0] rdata,
    output logic        pready,
    output logic        mem_done,

    // =========================================================================
    // Direct High-Speed Synchronous RAM Interface
    // =========================================================================
    output logic [31:0] ram_addr,
    output logic [31:0] ram_wdata,
    output logic        ram_we,
    output logic [3:0]  ram_be,
    input  logic [31:0] ram_rdata,

    // =========================================================================
    // Direct Core-Local Interruptor (CLINT) Interface
    // =========================================================================
    output logic [31:0] clint_addr,
    output logic [31:0] clint_wdata,
    output logic        clint_we,
    output logic [3:0]  clint_be,
    output logic        clint_valid,
    input  logic [31:0] clint_rdata,

    // =========================================================================
    // Unified AXI4-Lite Subsystem Interface (reaches axi4lite_top)
    // =========================================================================
    output logic        axi_w_en,
    output logic        axi_r_en,
    output logic [31:0] axi_addr,     // Full 32-bit absolute address passed to AXI interconnect
    output logic [31:0] axi_wdata,
    output logic [3:0]  axi_wstrb,
    input  logic [31:0] axi_rdata,
    input  logic        axi_done,
    input  logic        axi_err
);

    // Memory map boundary constants
    localparam CLINT_BASE = 32'h0000_2000;
    localparam CLINT_TOP  = 32'h0000_E000;

    logic is_ram;
    logic is_clint;
    logic is_axi;

    // Address Decoding
    assign is_ram   = (memread | memwrite) && (addr[31:12] == 20'h0000_0);
    assign is_clint = (memread | memwrite) && (addr >= CLINT_BASE) && (addr < CLINT_TOP);
    
    // All peripheral addresses (APB 0x1000-0x1FFF and AXI 0xE000-0xFFFF) route through AXI
    assign is_axi   = (memread | memwrite) && (
                        (addr[31:12] == 20'h0000_1) ||                   // APB Window: 0x0000_1000 - 0x0000_1FFF
                        (addr >= 32'h0000_E000 && addr < 32'h0001_0000)  // Regfile & PLIC: 0x0000_E000 - 0x0000_FFFF
                      );

    // -------------------------------------------------------------------------
    // 1. Direct RAM Routing
    // -------------------------------------------------------------------------
    assign ram_addr  = addr;
    assign ram_wdata = wdata;
    assign ram_we    = is_ram ? memwrite : 1'b0;
    assign ram_be    = is_ram ? byte_strobeM : 4'b0000;

    // -------------------------------------------------------------------------
    // 2. Direct CLINT Routing
    // -------------------------------------------------------------------------
    assign clint_addr  = addr - CLINT_BASE; // relative to CLINT_BASE
    assign clint_wdata = wdata;
    assign clint_we    = is_clint ? memwrite : 1'b0;
    assign clint_be    = is_clint ? byte_strobeM : 4'b0000;
    assign clint_valid = is_clint;

    // -------------------------------------------------------------------------
    // 3. AXI4-Lite Routing (One-shot pulse generator for AXI master)
    // -------------------------------------------------------------------------
    logic axi_req_fired;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst)
            axi_req_fired <= 1'b0;
        else if (is_axi && !axi_req_fired)
            axi_req_fired <= 1'b1;
        else if (axi_done)
            axi_req_fired <= 1'b0;
    end

    wire axi_pulse = is_axi && !axi_req_fired;

    assign axi_w_en  = axi_pulse && memwrite;
    assign axi_r_en  = axi_pulse && memread;
    assign axi_addr  = addr;
    assign axi_wdata = wdata;
    assign axi_wstrb = byte_strobeM;

    // -------------------------------------------------------------------------
    // 4. Read Data Multiplexer
    // -------------------------------------------------------------------------
    always_comb begin
        if (is_axi)
            rdata = axi_rdata;
        else if (is_clint)
            rdata = clint_rdata;
        else
            rdata = ram_rdata;
    end

    // -------------------------------------------------------------------------
    // 5. Stall Handshake Generation
    // -------------------------------------------------------------------------
    always_comb begin
        if (is_ram) begin
            pready   = 1'b1;
            mem_done = 1'b1;
        end else if (is_clint) begin
            pready   = 1'b1;
            mem_done = 1'b1;
        end else if (is_axi) begin
            pready   = axi_done;
            mem_done = axi_done;
        end else begin
            pready   = 1'b1;
            mem_done = 1'b1;
        end
    end

endmodule

