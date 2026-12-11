`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: apb_top
// Description: Standard AMBA APB3/APB4 Subsystem Slave.
//              Driven downstream by axi2apb_bridge in the AXI4-Lite interconnect.
//
// Peripherals Map (Offset within 0x0000_1000 - 0x0000_1FFF window):
//   0x100 (psel1): GPIO          (apb_gpio)
//   0x200 (psel2): Dual Timer    (timer)
//   0x300 (psel3): UART0 Console (apb_uart)
//   0x400 (psel4): SPI Master    (apb_spi_master)
//////////////////////////////////////////////////////////////////////////////////

module apb_top(
    input  wire        pclk,
    input  wire        presetn,

    // =========================================================================
    // Standard APB Slave Interface (from axi2apb_bridge)
    // =========================================================================
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [11:0] paddr,
    input  wire [31:0] pwdata,
    input  wire [3:0]  pstrb,
    output wire        pslverr,
    output wire        pready_out,
    output wire [31:0] apb_read_data_out,

    // =========================================================================
    // External GPIO & Status Pins
    // =========================================================================
    output wire [31:0] gpio_out,
    input  wire [7:0]  gpio_in,

    // =========================================================================
    // Interrupt Lines to PLIC / Core
    // =========================================================================
    output wire [1:0]  timer_irq,

    // UART0 -- Debug Telemetry Console (PLIC IRQ)
    input  wire        uart0_rx,
    output wire        uart0_tx,
    input  wire        uart0_cts_n,
    output wire        uart0_rts_n,
    output wire        uart0_irq,

    // SPI Master -- External Sensors / Flash (PLIC IRQ)
    output wire        spi_sclk_o,
    output wire        spi_mosi_o,
    input  wire        spi_miso_i,
    output wire [3:0]  spi_cs_n_o,
    output wire        spi_irq
);

    // -------------------------------------------------------------------------
    // Peripheral Read Data and Ready Signals
    // -------------------------------------------------------------------------
    wire [31:0] gpio_prdata;
    wire [31:0] timer_prdata;
    wire [31:0] uart0_prdata;
    wire [31:0] spi_prdata;

    wire        gpio_pready;
    wire        timer_pready;
    wire        timer_pslverr;
    wire        uart0_pready;
    wire        spi_pready;
    wire        uart0_pslverr;
    wire        spi_pslverr;

    // -------------------------------------------------------------------------
    // Address Decoding: paddr[11:8] Select Lines (Gated by PSEL)
    // -------------------------------------------------------------------------
    wire psel1 = psel && (paddr[11:8] == 4'h1); // GPIO @ 0x1100
    wire psel2 = psel && (paddr[11:8] == 4'h2); // Timer @ 0x1200
    wire psel3 = psel && (paddr[11:8] == 4'h3); // UART0 @ 0x1300
    wire psel4 = psel && (paddr[11:8] == 4'h4); // SPI0  @ 0x1400

    // -------------------------------------------------------------------------
    // Muxed PREADY and PRDATA Responses
    // -------------------------------------------------------------------------
    wire pready = (psel1) ? gpio_pready   :
                  (psel2) ? timer_pready  :
                  (psel3) ? uart0_pready  :
                  (psel4) ? spi_pready    : 1'b1;

    assign pready_out = pready;

    wire [31:0] prdata = (psel1) ? gpio_prdata   :
                         (psel2) ? timer_prdata  :
                         (psel3) ? uart0_prdata  :
                         (psel4) ? spi_prdata    : 32'h00000000;

    assign apb_read_data_out = prdata;

    assign pslverr = (psel2) ? timer_pslverr :
                     (psel3) ? uart0_pslverr :
                     (psel4) ? spi_pslverr   : 1'b0;

    // -------------------------------------------------------------------------
    // 1. GPIO Peripheral (APB 0x1100)
    // -------------------------------------------------------------------------
    apb_gpio gpio (
        .pclk     (pclk),
        .presetn  (presetn),
        .psel     (psel1),
        .penable  (penable),
        .pwrite   (pwrite),
        .paddr    (paddr),
        .pwdata   (pwdata),
        .prdata   (gpio_prdata),
        .pready   (gpio_pready),
        .gpio_out (gpio_out),
        .gpio_in  (gpio_in)
    );

    // -------------------------------------------------------------------------
    // 2. Dual-Channel Timer (APB 0x1200)
    // -------------------------------------------------------------------------
    timer timmer (
        .HCLK    (pclk),
        .HRESETn (presetn),
        .PADDR   (paddr),
        .PWDATA  (pwdata),
        .PWRITE  (pwrite),
        .PSEL    (psel2),
        .PENABLE (penable),
        .PRDATA  (timer_prdata),
        .PREADY  (timer_pready),
        .PSLVERR (timer_pslverr),
        .irq_o   (timer_irq)
    );

    // -------------------------------------------------------------------------
    // 3. APB UART0 Telemetry Controller (APB 0x1300, PLIC IRQ 1)
    // -------------------------------------------------------------------------
    apb_uart #(
        .APB_ADDR_WIDTH (12),
        .FIFO_DEPTH     (16)
    ) u_uart0 (
        .CLK      (pclk),
        .RSTN     (presetn),
        .PSEL     (psel3),
        .PENABLE  (penable),
        .PWRITE   (pwrite),
        .PADDR    (paddr),
        .PWDATA   (pwdata),
        .PRDATA   (uart0_prdata),
        .PREADY   (uart0_pready),
        .PSLVERR  (uart0_pslverr),
        .rx_i     (uart0_rx),
        .tx_o     (uart0_tx),
        .cts_n_i  (uart0_cts_n),
        .rts_n_o  (uart0_rts_n),
        .event_o  (uart0_irq)
    );

    // -------------------------------------------------------------------------
    // 4. APB SPI Master (PULP) for Sensors (APB 0x1400, PLIC IRQ 2)
    // -------------------------------------------------------------------------
    apb_spi_master #(
        .APB_ADDR_WIDTH (12),
        .APB_DATA_WIDTH (32),
        .FIFO_DEPTH     (8),
        .NUM_CS         (4)
    ) u_spi0 (
        .CLK        (pclk),
        .RSTN       (presetn),
        .PSEL       (psel4),
        .PENABLE    (penable),
        .PWRITE     (pwrite),
        .PADDR      ({{20{1'b0}}, paddr}),
        .PWDATA     (pwdata),
        .PRDATA     (spi_prdata),
        .PREADY     (spi_pready),
        .PSLVERR    (spi_pslverr),
        .spi_sclk_o (spi_sclk_o),
        .spi_mosi_o (spi_mosi_o),
        .spi_miso_i (spi_miso_i),
        .spi_cs_n_o (spi_cs_n_o),
        .event_o    (spi_irq)
    );

endmodule

