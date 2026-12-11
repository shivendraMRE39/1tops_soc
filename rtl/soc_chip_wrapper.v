`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: soc_chip_wrapper
// Description: Clean Digital Top-Level SoC Wrapper (Pure RTL, No Foundry Pads).
//              Provides a clean pin interface for simulation, FPGA prototyping,
//              and generic ASIC synthesis without foundry IO cell dependencies.
//////////////////////////////////////////////////////////////////////////////////

module soc_chip_wrapper (
    // =========================================================================
    // System Clock & Active-Low Reset
    // =========================================================================
    input  wire        clk,                 // Primary oscillator system clock
    input  wire        rst_n,               // Master active-low asynchronous reset

    // =========================================================================
    // Dedicated External Interrupt Input
    // =========================================================================
    input  wire        ext_irq,             // External alert / emergency push-button

    // =========================================================================
    // UART Serial Interface
    // =========================================================================
    output wire        uart_tx,             // Telemetry serial transmit output
    input  wire        uart_rx,             // Command serial receive input

    // =========================================================================
    // External SPI Bus Interface (Shared between Boot Flash and Sensors)
    // =========================================================================
    output wire        spi_sck,             // Serial clock to external Flash / Sensors
    output wire        spi_cs_n,            // Chip select to external Flash (active-low)
    output wire        spi_mosi,            // Master-Out-Slave-In to Flash / Sensors
    input  wire        spi_miso,            // Master-In-Slave-Out from Flash / Sensors

    // =========================================================================
    // Boot Configuration & User Inputs
    // =========================================================================
    input  wire        boot_mode,           // 0 = Boot from SPI Flash, 1 = Normal/Bypass
    input  wire [3:0]  gpio_in,             // User push-buttons / DIP switches

    // =========================================================================
    // Status and Safety Alarm Outputs
    // =========================================================================
    output wire [3:0]  gpio_out,            // Status LEDs (bit 0: Heartbeat, bit 1: Boot Done)
    output wire [3:0]  distress_o,          // Emergency buzzer / optical strobe outputs

    // =========================================================================
    // External Sensor SPI Chip Select Lines
    // =========================================================================
    output wire [3:0]  sensor_cs_n          // Active-low chip selects for external SPI sensors (BME280)
);

    // =========================================================================
    // Internal GPIO Extension (4-bit package pad to 8-bit core port)
    // =========================================================================
    wire [7:0]  core_gpio_in = {4'b0000, gpio_in};
    wire [31:0] core_gpio_out;

    assign gpio_out = core_gpio_out[3:0];

    // =========================================================================
    // Synthesizable Silicon Core Instantiation (Clean Digital Logic)
    // =========================================================================
    soc_core #(
        .RTC_DIV_RATIO (50),
        .NUM_SENSORS   (8)
    ) u_soc_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .ext_irq       (ext_irq),

        .spi_sck       (spi_sck),
        .spi_cs_n      (spi_cs_n),
        .spi_mosi      (spi_mosi),
        .spi_miso      (spi_miso),

        .uart_tx       (uart_tx),
        .uart_rx       (uart_rx),

        .boot_mode     (boot_mode),
        .gpio_in       (core_gpio_in),

        .gpio_out      (core_gpio_out),
        .distress_o    (distress_o),
        .sensor_cs_n_o (sensor_cs_n)
    );

endmodule
