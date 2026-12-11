`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: soc_core
// Description: Synthesizable ASIC Top Core for RISC-V SoC Tapeout (QFN-48).
//              Upgraded for strict compliance with 1-TOPS Checklist Items 3.11 & 6.6:
//              - Integrated AXI-to-APB Bridge (axi2apb_bridge) downstream of AXI4-Lite
//              - Removed parallel direct APB port from memory_interface
//              - Unified single-backbone peripheral interconnect
//////////////////////////////////////////////////////////////////////////////////

module soc_core #(
    parameter integer RTC_DIV_RATIO = 50,
    parameter integer NUM_SENSORS   = 8
)(
    // =========================================================================
    // SYSTEM CLOCK & RESET
    // =========================================================================
    input  wire        clk,            // System Clock
    input  wire        rst_n,          // Master Active-Low Reset

    // =========================================================================
    // EXTERNAL HARDWARE INTERRUPT (Dedicated Pin)
    // =========================================================================
    input  wire        ext_irq,        // External emergency/sensor interrupt

    // =========================================================================
    // SPI BUS INTERFACE (Shared between Boot Flash and External Sensors)
    // =========================================================================
    output wire        spi_sck,        // Serial clock to Flash / Sensors
    output wire        spi_cs_n,       // Chip select to external Flash (active-low)
    output wire        spi_mosi,       // Master-Out-Slave-In to Flash / Sensors
    input  wire        spi_miso,       // Master-In-Slave-Out from Flash / Sensors

    // =========================================================================
    // UART SERIAL COMMUNICATION
    // =========================================================================
    output wire        uart_tx,        // Serial telemetry transmit
    input  wire        uart_rx,        // Serial command receive

    // =========================================================================
    // BOOT CONTROL & GENERAL PURPOSE INPUTS
    // =========================================================================
    input  wire        boot_mode,      // 0 = Boot from SPI Flash, 1 = Normal/Bypass
    input  wire [7:0]  gpio_in,        // User push buttons and configuration switches

    // =========================================================================
    // SYSTEM STATUS & CPU-DRIVEN SAFETY DISTRESS ALARM OUTPUTS
    // =========================================================================
    output wire [31:0] gpio_out,       // Status outputs (bit 0: Heartbeat, bit 1: Alarm Hot)
    output wire [3:0]  distress_o,     // CPU-driven safety distress strobe & alarm buzzer outputs

    // =========================================================================
    // EXTERNAL SPI SENSOR CHIP SELECTS
    // =========================================================================
    output wire [3:0]  sensor_cs_n_o   // Active-Low Chip Selects for up to 4 SPI sensors (e.g. BME280)
);

    // =========================================================================
    // 1. SILICON RESET SYNCHRONIZATION
    // =========================================================================
    wire rst_n_sync;

    reset_sync u_reset_sync (
        .clk       (clk),
        .rst_n_in  (rst_n),
        .rst_n_out (rst_n_sync)
    );

    // Legacy active-high reset wire for sub-modules that expect active-high
    wire rst_sync = ~rst_n_sync;

    // =========================================================================
    // 2. AUTONOMOUS SPI FLASH BOOTLOADER
    // =========================================================================
    wire        imem_req_b;
    wire        imem_we_b;
    wire [3:0]  imem_be_b;
    wire [31:0] imem_addr_b;
    wire [31:0] imem_wdata_b;
    wire        cpu_hold_rst_n;
    wire        boot_done;

    wire        boot_spi_sck;
    wire        boot_spi_cs_n;
    wire        boot_spi_mosi;
    wire        boot_spi_miso;

    spi_boot_fsm #(
        .WORDS_TO_LOAD (1024),
        .CLK_DIV       (4)
    ) u_boot_fsm (
        .clk            (clk),
        .rst_n          (rst_n_sync),
        .boot_mode      (boot_mode),

        .spi_sck        (boot_spi_sck),
        .spi_cs_n       (boot_spi_cs_n),
        .spi_mosi       (boot_spi_mosi),
        .spi_miso       (boot_spi_miso),

        .imem_req_b     (imem_req_b),
        .imem_we_b      (imem_we_b),
        .imem_be_b      (imem_be_b),
        .imem_addr_b    (imem_addr_b),
        .imem_wdata_b   (imem_wdata_b),

        .cpu_hold_rst_n (cpu_hold_rst_n),
        .boot_done      (boot_done)
    );

    // CPU is held in reset during SPI Flash programming
    wire cpu_rst_n = rst_n_sync & cpu_hold_rst_n;

    // =========================================================================
    // 3. APB SPI MASTER (For communicating with external sensors like BME280)
    // =========================================================================
    wire        apb_spi_sclk;
    wire        apb_spi_mosi;
    wire        apb_spi_miso;
    wire [3:0]  apb_spi_cs_n;
    wire        apb_spi_irq;
    wire        uart0_irq;

    // =========================================================================
    // 4. SPI BUS MULTIPLEXER (Autonomous Boot vs CPU Sensor Master)
    // =========================================================================
    assign spi_sck       = (boot_done) ? apb_spi_sclk   : boot_spi_sck;
    assign spi_cs_n      = (boot_done) ? 1'b1           : boot_spi_cs_n; // Flash CS_N
    assign spi_mosi      = (boot_done) ? apb_spi_mosi   : boot_spi_mosi;
    assign boot_spi_miso = (boot_done) ? 1'b0           : spi_miso;
    assign apb_spi_miso  = (boot_done) ? spi_miso       : 1'b0;

    assign sensor_cs_n_o = (boot_done) ? apb_spi_cs_n   : 4'b1111;

    // =========================================================================
    // 5. CPU-DRIVEN SAFETY DISTRESS ALARM OUTPUTS
    // =========================================================================
    assign distress_o = gpio_out[7:4];

    // =========================================================================
    // 6. INTERCONNECT BUS WIRES
    // =========================================================================
    wire [31:0] ALUResultM, WriteDataM, ReadDataM;
    wire        MemWriteM, MemReadM;
    wire [2:0]  funct3M;
    wire [3:0]  byte_strobeM;
    wire        pready, mem_done;

    // Direct RAM bus
    wire [31:0] ram_addr, ram_wdata, ram_rdata;
    wire        ram_we;
    wire [3:0]  ram_be;

    // Direct CLINT bus
    wire [31:0] clint_addr_w, clint_wdata_w, clint_rdata_w;
    wire        clint_we_w, clint_valid_w;
    wire [3:0]  clint_be_w;

    // AXI4-Lite bus from memory_interface to axi4lite_top
    wire        core_axi_w_en, core_axi_r_en;
    wire [31:0] core_axi_addr, core_axi_wdata;
    wire [3:0]  core_axi_wstrb;
    wire [31:0] core_axi_rdata;
    wire        core_axi_done, core_axi_err;

    // Downstream APB bus from axi4lite_top (axi2apb_bridge) to apb_top
    wire [11:0] apb_paddr;
    wire [31:0] apb_pwdata;
    wire        apb_pwrite;
    wire        apb_psel;
    wire        apb_penable;
    wire [3:0]  apb_pstrb;
    wire [31:0] apb_prdata;
    wire        apb_pready;
    wire        apb_pslverr;

    wire msip, mtip;
    wire plic_meip;

    // =========================================================================
    // 7. REAL-TIME CLOCK (RTC) TICK GENERATION
    // =========================================================================
    reg [31:0] rtc_div_cnt;
    reg        rtc_i_gen;

    always @(posedge clk or negedge rst_n_sync) begin
        if (!rst_n_sync) begin
            rtc_div_cnt <= 32'd0;
            rtc_i_gen   <= 1'b0;
        end else if (rtc_div_cnt == (RTC_DIV_RATIO/2 - 1)) begin
            rtc_div_cnt <= 32'd0;
            rtc_i_gen   <= ~rtc_i_gen;
        end else begin
            rtc_div_cnt <= rtc_div_cnt + 32'd1;
        end
    end

    wire rtc_i = rtc_i_gen;

    // =========================================================================
    // 8. RISC-V PIPELINE CPU CORE
    // =========================================================================
    wire cpu_external_interrupt = plic_meip | ext_irq;

    wire [31:0] cpu_imem_pc;
    wire [31:0] cpu_imem_rdata;

    pipline_top cpu (
        .clk          (clk),
        .rst          (cpu_rst_n),
        .pready       (pready),
        .ALUResultM   (ALUResultM),
        .WriteDataM   (WriteDataM),
        .byte_strobeM (byte_strobeM),
        .MemWriteM    (MemWriteM),
        .funct3M      (funct3M),
        .ReadDataM    (ReadDataM),
        .MemReadM     (MemReadM),
        .mem_done     (mem_done),
        .timer_irq    ({mtip, 1'b0}),
        .sw_irq       (msip),
        .ext_irq      (cpu_external_interrupt),
        .trap_taken   (),
        .imem_pc      (cpu_imem_pc),
        .imem_rdata   (cpu_imem_rdata)
    );

    // =========================================================================
    // 9. SYSTEM MEMORY INTERFACE (Direct RAM, CLINT, Unified AXI4-Lite)
    // =========================================================================
    memory_interface mem_if (
        .clk          (clk),
        .rst          (rst_sync),
        .addr         (ALUResultM),
        .wdata        (WriteDataM),
        .memwrite     (MemWriteM),
        .memread      (MemReadM),
        .byte_strobeM (byte_strobeM),
        .rdata        (ReadDataM),
        .pready       (pready),
        .mem_done     (mem_done),

        // Direct RAM
        .ram_addr     (ram_addr),
        .ram_wdata    (ram_wdata),
        .ram_we       (ram_we),
        .ram_be       (ram_be),
        .ram_rdata    (ram_rdata),

        // Direct CLINT
        .clint_addr   (clint_addr_w),
        .clint_wdata  (clint_wdata_w),
        .clint_we     (clint_we_w),
        .clint_be     (clint_be_w),
        .clint_valid  (clint_valid_w),
        .clint_rdata  (clint_rdata_w),

        // AXI4-Lite Subsystem (All peripherals flow through here)
        .axi_w_en     (core_axi_w_en),
        .axi_r_en     (core_axi_r_en),
        .axi_addr     (core_axi_addr),
        .axi_wdata    (core_axi_wdata),
        .axi_wstrb    (core_axi_wstrb),
        .axi_rdata    (core_axi_rdata),
        .axi_done     (core_axi_done),
        .axi_err      (core_axi_err)
    );

    // =========================================================================
    // 10. APB SUBSYSTEM (GPIO + Timer + UART + APB SPI Master)
    //     Driven downstream by axi4lite_top's axi2apb_bridge
    // =========================================================================
    apb_top apb_sys (
        .pclk              (clk),
        .presetn           (rst_n_sync),
        .psel              (apb_psel),
        .penable           (apb_penable),
        .pwrite            (apb_pwrite),
        .paddr             (apb_paddr),
        .pwdata            (apb_pwdata),
        .pstrb             (apb_pstrb),
        .pslverr           (apb_pslverr),
        .pready_out        (apb_pready),
        .apb_read_data_out (apb_prdata),
        .gpio_out          (gpio_out),
        .gpio_in           (gpio_in),
        .timer_irq         (),
        .uart0_rx          (uart_rx),
        .uart0_tx          (uart_tx),
        .uart0_cts_n       (1'b0),
        .uart0_rts_n       (),
        .uart0_irq         (uart0_irq),
        .spi_sclk_o        (apb_spi_sclk),
        .spi_mosi_o        (apb_spi_mosi),
        .spi_miso_i        (apb_spi_miso),
        .spi_cs_n_o        (apb_spi_cs_n),
        .spi_irq           (apb_spi_irq)
    );

    // =========================================================================
    // 11. CORE-LOCAL INTERRUPTOR (CLINT)
    // =========================================================================
    clint clint_u (
        .clk         (clk),
        .rst         (rst_sync),
        .rtc_i       (rtc_i),
        .addr        (clint_addr_w),
        .wdata       (clint_wdata_w),
        .we          (clint_we_w),
        .byte_enable (clint_be_w),
        .rdata       (clint_rdata_w),
        .msip_o      (msip),
        .mtip_o      (mtip)
    );

    // =========================================================================
    // 12. AXI4-LITE SUBSYSTEM (AXI Master + Interconnect + APB Bridge + PLIC + Regs)
    // =========================================================================
    axi4lite_top #(
        .N_REGS(4), .NUM_SRC(8), .PRIO_W(3)
    ) axi_bus (
        .ACLK             (clk),
        .ARESETn          (rst_n_sync),
        .w_en             (core_axi_w_en),
        .r_en             (core_axi_r_en),
        .addr             (core_axi_addr),
        .wdata            (core_axi_wdata),
        .wstrb            (core_axi_wstrb),
        .rdata            (core_axi_rdata),
        .done             (core_axi_done),
        .err              (core_axi_err),
        .Stall            (),
        .reg_out          (),
        .sensor_irq       ({5'b00000, apb_spi_irq, uart0_irq, ext_irq}),
        .meip             (plic_meip),

        // Downstream APB Master Bus to apb_top
        .apb_paddr        (apb_paddr),
        .apb_pwdata       (apb_pwdata),
        .apb_pwrite       (apb_pwrite),
        .apb_psel         (apb_psel),
        .apb_penable      (apb_penable),
        .apb_pstrb        (apb_pstrb),
        .apb_prdata       (apb_prdata),
        .apb_pready       (apb_pready),
        .apb_pslverr      (apb_pslverr)
    );

    // =========================================================================
    // 13. HIGH-SPEED SYNCHRONOUS DATA SRAM
    // =========================================================================
    data_memory u_local_ram (
        .clk        (clk),
        .rst_n      (rst_n_sync),
        .A          (ram_addr),
        .WD         (ram_wdata),
        .WE         (ram_we),
        .ByteEnable (ram_be),
        .RD         (ram_rdata)
    );

    // =========================================================================
    // 14. HIGH-SPEED DUAL-PORT INSTRUCTION SRAM
    // =========================================================================
    inst_memory u_inst_ram (
        .clk        (clk),

        // Port A: CPU Instruction Fetch
        .fetch_en   (1'b1),
        .A          (cpu_imem_pc),
        .RD         (cpu_imem_rdata),

        // Port B: Bootloader Programming Interface
        .req_b      (imem_req_b),
        .we_b       (imem_we_b),
        .be_b       (imem_be_b),
        .addr_b     (imem_addr_b),
        .wdata_b    (imem_wdata_b),
        .rdata_b    ()
    );

endmodule

