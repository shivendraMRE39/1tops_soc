`timescale 1ns / 1ps

module spi_flash_model #(
    parameter HEX_FILE = "flash_firmware.hex"
)(
    input  wire sck,
    input  wire cs_n,
    input  wire mosi,
    output wire miso
);

    reg [7:0] flash_mem [0:65535];
    reg [7:0] cmd_byte;
    reg [23:0] addr_reg;
    integer i;
    integer bit_idx;
    integer curr_addr;
    reg [7:0] data_byte;
    reg flash_miso_reg;

    // Hard continuous tri-state: When CS_N is HIGH, MISO is 100% high-Z
    assign miso = (!cs_n) ? flash_miso_reg : 1'bz;

    initial begin
        for (i = 0; i < 65536; i = i + 1)
            flash_mem[i] = 8'h00;
        $readmemh(HEX_FILE, flash_mem);
        $display("[SPI_FLASH_MODEL] Initialized external SPI Flash memory from %s", HEX_FILE);
        flash_miso_reg = 1'b0;
    end

    always @(negedge cs_n) begin
        flash_miso_reg <= 1'b0;

        // Step 1: Sample 8-bit SPI Command on posedge sck
        for (bit_idx = 7; bit_idx >= 0; bit_idx = bit_idx - 1) begin
            @(posedge sck or posedge cs_n);
            if (cs_n) disable read_transfer;
            cmd_byte[bit_idx] = mosi;
        end

        // Step 2: Sample 24-bit Flash Address on posedge sck
        for (bit_idx = 23; bit_idx >= 0; bit_idx = bit_idx - 1) begin
            @(posedge sck or posedge cs_n);
            if (cs_n) disable read_transfer;
            addr_reg[bit_idx] = mosi;
        end

        curr_addr = addr_reg;
        $display("[SPI_FLASH_MODEL] Received Command 0x%02X, Start Address: 0x%06X", cmd_byte, curr_addr);

        // Step 3: Stream bytes continuously on negedge sck while cs_n is low
        if (cmd_byte == 8'h03) begin : read_transfer
            while (!cs_n) begin
                data_byte = flash_mem[curr_addr];
                for (bit_idx = 7; bit_idx >= 0; bit_idx = bit_idx - 1) begin
                    @(negedge sck or posedge cs_n);
                    if (cs_n) disable read_transfer;
                    flash_miso_reg <= data_byte[bit_idx];
                end
                curr_addr = curr_addr + 1;
            end
        end
    end

endmodule
