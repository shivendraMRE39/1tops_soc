`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: spi_boot_fsm
// Description: Autonomous SPI Flash Bootloader Hardware State Machine.
//              Targeted for TSMC 28nm ASIC tapeout.
//
// Operation:
// 1. On power-up (or system reset), holds the CPU core in reset (cpu_hold_rst_n = 0).
// 2. Asserts spi_cs_n = 0 and transmits Read Command (0x03) + 24-bit address (0x000000).
// 3. Streams data bits from external SPI Flash via spi_miso.
// 4. Assembles bytes into 32-bit words (little-endian: {Byte3, Byte2, Byte1, Byte0}).
// 5. Fires an atomic 1-cycle write pulse (imem_we_b = 1) into inst_memory Port B.
// 6. Increments imem_addr_b by 4 after each word until WORDS_TO_LOAD is reached.
// 7. Releases spi_cs_n = 1, releases cpu_hold_rst_n = 1, and asserts boot_done = 1.
//////////////////////////////////////////////////////////////////////////////////

module spi_boot_fsm #(
    parameter integer WORDS_TO_LOAD = 1024,  // 4KB instruction memory (1024 x 32 bits)
    parameter integer CLK_DIV       = 4      // SPI clock divider (System Clock / 4)
)(
    input  logic        clk,
    input  logic        rst_n,              // Master active-low chip reset
    input  logic        boot_mode,          // 0 = Normal SPI Flash Boot, 1 = Bypass/UART mode

    // Physical SPI Bus Lines (to external Flash chip / pad cells)
    output logic        spi_sck,            // Serial clock to Flash
    output logic        spi_cs_n,           // Chip select to Flash (active low)
    output logic        spi_mosi,           // Master-Out-Slave-In to Flash
    input  logic        spi_miso,           // Master-In-Slave-Out from Flash

    // inst_memory Port B Write Interface
    output logic        imem_req_b,         // Request enable
    output logic        imem_we_b,          // Write enable strobe
    output logic [3:0]  imem_be_b,          // Byte enables (always 4'b1111)
    output logic [31:0] imem_addr_b,        // Target byte address (0x0, 0x4, 0x8...)
    output logic [31:0] imem_wdata_b,       // 32-bit assembled instruction word

    // CPU Control and Status Flags
    output logic        cpu_hold_rst_n,     // Internal active-low CPU reset line
    output logic        boot_done           // High when all words are written into SRAM
);

    // =========================================================================
    // STATE ENCODING
    // =========================================================================
    typedef enum logic [2:0] {
        ST_RESET     = 3'b000,
        ST_SEND_CMD  = 3'b001,
        ST_READ_DATA = 3'b010,
        ST_WRITE_MEM = 3'b011,
        ST_DONE      = 3'b100
    } state_t;

    state_t state;

    // =========================================================================
    // INTERNAL REGISTERS AND COUNTERS
    // =========================================================================
    logic [$clog2(CLK_DIV)-1:0] clk_div_cnt;
    logic                       sck_enable;
    logic                       spi_sck_reg;
    logic                       sck_rising;
    logic                       sck_falling;

    logic [31:0] cmd_shift_reg;             // Holds 8-bit opcode 0x03 + 24-bit address 0x000000
    logic [5:0]  cmd_bit_cnt;               // Counts 0 to 32 command bits

    logic [2:0]  byte_bit_cnt;              // Counts 0 to 7 bits per byte
    logic [1:0]  byte_cnt;                  // Counts 0 to 3 bytes per 32-bit word
    logic [7:0]  byte_shifter;              // Assembles 1 byte (MSB first)
    logic [31:0] word_buffer;               // Assembles {Byte3, Byte2, Byte1, Byte0}
    logic [31:0] word_count;                // Counts up to WORDS_TO_LOAD

    // =========================================================================
    // SPI CLOCK GENERATOR (Mode 0: Idle Low)
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_div_cnt <= '0;
            spi_sck_reg <= 1'b0;
            sck_rising  <= 1'b0;
            sck_falling <= 1'b0;
        end else if (sck_enable) begin
            if (clk_div_cnt == (CLK_DIV/2 - 1)) begin
                clk_div_cnt <= '0;
                spi_sck_reg <= ~spi_sck_reg;
                sck_rising  <= ~spi_sck_reg;
                sck_falling <= spi_sck_reg;
            end else begin
                clk_div_cnt <= clk_div_cnt + 1'b1;
                sck_rising  <= 1'b0;
                sck_falling <= 1'b0;
            end
        end else begin
            clk_div_cnt <= '0;
            spi_sck_reg <= 1'b0;
            sck_rising  <= 1'b0;
            sck_falling <= 1'b0;
        end
    end

    assign spi_sck = spi_sck_reg;

    // =========================================================================
    // BOOTLOADER FINITE STATE MACHINE
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_RESET;
            sck_enable     <= 1'b0;
            spi_cs_n       <= 1'b1;
            spi_mosi       <= 1'b0;
            cmd_shift_reg  <= 32'h03_000000; // Read command 0x03 + 24-bit address 0x000000
            cmd_bit_cnt    <= 6'd0;
            byte_bit_cnt   <= 3'd0;
            byte_cnt       <= 2'd0;
            byte_shifter   <= 8'd0;
            word_buffer    <= 32'd0;
            word_count     <= 32'd0;
            imem_req_b     <= 1'b0;
            imem_we_b      <= 1'b0;
            imem_be_b      <= 4'b1111;
            imem_addr_b    <= 32'd0;
            imem_wdata_b   <= 32'd0;
            cpu_hold_rst_n <= 1'b0;          // Clamped in reset
            boot_done      <= 1'b0;
        end else begin
            case (state)

                // -------------------------------------------------------------
                // ST_RESET: Wait for boot selection
                // -------------------------------------------------------------
                ST_RESET: begin
                    imem_we_b  <= 1'b0;
                    imem_req_b <= 1'b0;
                    if (boot_mode == 1'b1) begin
                        // Bypass mode: Skip SPI boot, release CPU immediately
                        state          <= ST_DONE;
                        cpu_hold_rst_n <= 1'b1;
                        boot_done      <= 1'b1;
                    end else begin
                        // Normal mode: Prepare to read SPI Flash
                        spi_cs_n      <= 1'b0;         // Assert chip select
                        sck_enable    <= 1'b1;
                        spi_mosi      <= 1'b0;         // Bit 31 of 0x03_000000 is 0
                        cmd_shift_reg <= 32'h06_000000;// (32'h03_000000 << 1)
                        cmd_bit_cnt   <= 6'd0;         // Bit 31 driven, count 0..31
                        word_count    <= 32'd0;
                        imem_addr_b   <= 32'd0;
                        state         <= ST_SEND_CMD;
                    end
                end

                // -------------------------------------------------------------
                // ST_SEND_CMD: Clock out 32 bits (8-bit command + 24-bit address)
                // -------------------------------------------------------------
                ST_SEND_CMD: begin
                    if (sck_falling) begin
                        if (cmd_bit_cnt == 6'd31) begin
                            state        <= ST_READ_DATA;
                            byte_bit_cnt <= 3'd0;
                            byte_cnt     <= 2'd0;
                        end else begin
                            spi_mosi      <= cmd_shift_reg[31];
                            cmd_shift_reg <= {cmd_shift_reg[30:0], 1'b0};
                            cmd_bit_cnt   <= cmd_bit_cnt + 6'd1;
                        end
                    end
                end

                // -------------------------------------------------------------
                // ST_READ_DATA: Shift serial bits into 32-bit Little-Endian word
                // -------------------------------------------------------------
                ST_READ_DATA: begin
                    imem_we_b  <= 1'b0;
                    imem_req_b <= 1'b0;

                    if (sck_rising) begin
                        // Shift in bit from Flash (MSB first per byte)
                        byte_shifter <= {byte_shifter[6:0], spi_miso};
                        byte_bit_cnt <= byte_bit_cnt + 3'd1;

                        if (byte_bit_cnt == 3'd7) begin
                            // One byte completed! Store into little-endian word slot
                            case (byte_cnt)
                                2'd0: word_buffer[ 7: 0] <= {byte_shifter[6:0], spi_miso};
                                2'd1: word_buffer[15: 8] <= {byte_shifter[6:0], spi_miso};
                                2'd2: word_buffer[23:16] <= {byte_shifter[6:0], spi_miso};
                                2'd3: begin
                                    word_buffer[31:24] <= {byte_shifter[6:0], spi_miso};
                                    // Full 32-bit word assembled! Trigger SRAM write
                                    state <= ST_WRITE_MEM;
                                end
                            endcase
                            byte_cnt <= byte_cnt + 2'd1;
                        end
                    end
                end

                // -------------------------------------------------------------
                // ST_WRITE_MEM: Atomic 1-cycle write into inst_memory Port B
                // -------------------------------------------------------------
                ST_WRITE_MEM: begin
                    imem_req_b   <= 1'b1;
                    imem_we_b    <= 1'b1;
                    imem_be_b    <= 4'b1111;
                    imem_wdata_b <= word_buffer;
                    imem_addr_b  <= word_count << 2; // Word count multiplied by 4 (byte address)

                    word_count   <= word_count + 32'd1;

                    if (word_count + 1 >= WORDS_TO_LOAD) begin
                        state <= ST_DONE;
                    end else begin
                        state        <= ST_READ_DATA;
                        byte_cnt     <= 2'd0;
                        byte_bit_cnt <= 3'd0;
                    end
                end

                // -------------------------------------------------------------
                // ST_DONE: Boot complete, release Flash and start CPU
                // -------------------------------------------------------------
                ST_DONE: begin
                    imem_we_b      <= 1'b0;
                    imem_req_b     <= 1'b0;
                    sck_enable     <= 1'b0;
                    spi_cs_n       <= 1'b1;         // De-select Flash (put to sleep)
                    cpu_hold_rst_n <= 1'b1;         // Release CPU core reset!
                    boot_done      <= 1'b1;
                end

                default: state <= ST_RESET;
            endcase
        end
    end

endmodule
