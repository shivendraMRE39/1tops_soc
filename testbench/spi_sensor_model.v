`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: spi_sensor_model
// Description: Behavioral SPI Slave Model for Digital Environmental Sensors
//              (e.g., Bosch BME280 / Temperature / Pressure sensors).
// Features:
// 1. SPI Mode 0: CPOL=0, CPHA=0 (Samples MOSI on posedge, shifts MISO on negedge).
// 2. High-Impedance MISO when CS_N is HIGH (allows multiple sensors on shared bus).
// 3. Dynamic real-time data input: responds with dynamic sensor reading (temperature).
// 4. Asynchronous CS_N reset: Cleanly resets and primes on every transaction boundary.
//////////////////////////////////////////////////////////////////////////////////

module spi_sensor_model #(
    parameter [7:0]  SENSOR_ID    = 8'h00,
    parameter [31:0] DEFAULT_DATA = 32'd25 // Default 25 deg C
)(
    input  wire        sclk,
    input  wire        cs_n,
    input  wire        mosi,
    output wire        miso,
    input  wire [31:0] sensor_data_i // Dynamic temperature/value fed by testbench
);

    reg [31:0] shift_reg;
    reg        sensor_miso_reg;

    assign miso = (!cs_n) ? sensor_miso_reg : 1'bz;

    initial begin
        shift_reg       = DEFAULT_DATA;
        sensor_miso_reg = DEFAULT_DATA[31];
    end

    // Whenever CS_N is high, keep shift_reg and miso_reg primed with fresh data
    always @(cs_n or sensor_data_i) begin
        if (cs_n) begin
            shift_reg       <= sensor_data_i;
            sensor_miso_reg <= sensor_data_i[31];
        end
    end

    // During active transfer (CS_N == 0), shift on falling edge of SCLK
    always @(negedge sclk) begin
        if (!cs_n) begin
            sensor_miso_reg <= shift_reg[30];
            shift_reg       <= {shift_reg[30:0], 1'b0};
        end
    end

endmodule
