`timescale 1ns / 1ps

module apb_spi_master #(
    parameter APB_ADDR_WIDTH = 32,
    parameter APB_DATA_WIDTH = 32,
    parameter FIFO_DEPTH      = 8,
    parameter NUM_CS          = 4
)(
    input  logic                      CLK,
    input  logic                      RSTN,
    input  logic                      PSEL,
    input  logic                      PENABLE,
    input  logic                      PWRITE,
    input  logic [APB_ADDR_WIDTH-1:0] PADDR,
    input  logic [APB_DATA_WIDTH-1:0] PWDATA,
    output logic [APB_DATA_WIDTH-1:0] PRDATA,
    output logic                      PREADY,
    output logic                      PSLVERR,

    // SPI Interface
    output logic                      spi_sclk_o,
    output logic                      spi_mosi_o,
    input  logic                      spi_miso_i,
    output logic [NUM_CS-1:0]         spi_cs_n_o,

    // Interrupt / Event to PLIC
    output logic                      event_o
);

    // Register Offsets
    localparam REG_STATUS = 6'h00; // 0x00
    localparam REG_CLKDIV = 6'h04; // 0x04
    localparam REG_SPICMD = 6'h08; // 0x08
    localparam REG_SPIADR = 6'h0C; // 0x0C
    localparam REG_SPILEN = 6'h10; // 0x10
    localparam REG_SPIDUM = 6'h14; // 0x14
    localparam REG_TXFIFO = 6'h18; // 0x18
    localparam REG_RXFIFO = 6'h1C; // 0x1C
    localparam REG_INTCFG = 6'h20; // 0x20
    localparam REG_SPICS  = 6'h24; // 0x24
    localparam REG_CTRL   = 6'h28; // 0x28

    // Internal Registers
    logic [7:0]        reg_clkdiv;
    logic [31:0]       reg_spicmd;
    logic [31:0]       reg_spiadr;
    logic [31:0]       reg_spilen;
    logic [31:0]       reg_spidum;
    logic [31:0]       reg_intcfg;
    logic [NUM_CS-1:0] reg_spics;
    logic [6:0]        reg_ctrl; // [0]=START, [1]=CPOL, [2]=CPHA, [3]=LSB_FIRST, [4]=TX_ONLY, [5]=RX_ONLY, [6]=FIFO_RESET
    logic              done_sticky;

    wire ctrl_start      = reg_ctrl[0];
    wire ctrl_cpol       = reg_ctrl[1];
    wire ctrl_cpha       = reg_ctrl[2];
    wire ctrl_lsb_first  = reg_ctrl[3];
    wire ctrl_tx_only    = reg_ctrl[4];
    wire ctrl_rx_only    = reg_ctrl[5];
    wire ctrl_fifo_reset = reg_ctrl[6];

    // Decode SPILEN fields
    wire [5:0] len_data = (reg_spilen[5:0] == 6'd0) ? 6'd32 : reg_spilen[5:0];
    wire [5:0] len_addr = reg_spilen[13:8];
    wire [5:0] len_cmd  = reg_spilen[21:16];
    wire [5:0] len_dum  = reg_spilen[29:24];

    // 8-Entry TX FIFO (32-bit words)
    logic [31:0] tx_fifo [0:FIFO_DEPTH-1];
    logic [2:0]  tx_wptr, tx_rptr;
    logic [3:0]  tx_count;
    wire         tx_full  = (tx_count == FIFO_DEPTH);
    wire         tx_empty = (tx_count == 0);

    // 8-Entry RX FIFO (32-bit words)
    logic [31:0] rx_fifo [0:FIFO_DEPTH-1];
    logic [2:0]  rx_wptr, rx_rptr;
    logic [3:0]  rx_count;
    wire         rx_full  = (rx_count == FIFO_DEPTH);
    wire         rx_empty = (rx_count == 0);

    // Synchronize MISO input
    logic miso_sync_1, miso_sync_2;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            miso_sync_1 <= 1'b0;
            miso_sync_2 <= 1'b0;
        end else begin
            miso_sync_1 <= spi_miso_i;
            miso_sync_2 <= miso_sync_1;
        end
    end

    // Clock Generator for SCLK
    logic [7:0] clk_cnt;
    logic       sclk_reg;
    logic       sclk_rising_edge;
    logic       sclk_falling_edge;

    // FSM States
    typedef enum logic [2:0] {
        IDLE,
        CMD_PHASE,
        ADDR_PHASE,
        DUMMY_PHASE,
        DATA_PHASE,
        CLEANUP
    } spi_state_t;

    spi_state_t state;
    logic [5:0]  bit_cnt;
    logic [31:0] shift_tx;
    logic [31:0] shift_rx;
    logic        tx_pop;
    logic        rx_push;
    logic [31:0] rx_push_data;
    logic        transfer_done;
    logic        busy;

    // Sample and Shift edges
    wire sample_edge = (ctrl_cpol ^ ctrl_cpha) ? sclk_falling_edge : sclk_rising_edge;
    wire shift_edge  = (ctrl_cpol ^ ctrl_cpha) ? sclk_rising_edge  : sclk_falling_edge;

    // APB Write & Read Transfers
    wire apb_write = PSEL && PENABLE && PWRITE;
    wire apb_read  = PSEL && PENABLE && !PWRITE;

    wire fsm_starting = (state == IDLE) && ctrl_start && !busy;

    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            reg_clkdiv  <= 8'h01;
            reg_spicmd  <= 32'h0;
            reg_spiadr  <= 32'h0;
            reg_spilen  <= 32'h0;
            reg_spidum  <= 32'h0;
            reg_intcfg  <= 32'h0;
            reg_spics   <= {NUM_CS{1'b1}};
            reg_ctrl    <= 7'h0;
            done_sticky <= 1'b0;
        end else begin
            if (transfer_done) begin
                done_sticky <= 1'b1;
            end
            if (fsm_starting) begin
                reg_ctrl[0] <= 1'b0; // Auto-clear START bit immediately
            end

            if (apb_write) begin
                case (PADDR[5:0])
                    REG_STATUS: done_sticky <= 1'b0;
                    REG_CLKDIV: reg_clkdiv <= PWDATA[7:0];
                    REG_SPICMD: reg_spicmd <= PWDATA;
                    REG_SPIADR: reg_spiadr <= PWDATA;
                    REG_SPILEN: reg_spilen <= PWDATA;
                    REG_SPIDUM: reg_spidum <= PWDATA;
                    REG_INTCFG: reg_intcfg <= PWDATA;
                    REG_SPICS:  reg_spics  <= PWDATA[NUM_CS-1:0];
                    REG_CTRL: begin
                        reg_ctrl <= PWDATA[6:0];
                        if (PWDATA[0]) done_sticky <= 1'b0;
                    end
                    default: ;
                endcase
            end
        end
    end

    // TX FIFO Logic
    wire tx_push = apb_write && (PADDR[5:0] == REG_TXFIFO) && !tx_full;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN || ctrl_fifo_reset) begin
            tx_wptr  <= '0;
            tx_rptr  <= '0;
            tx_count <= '0;
        end else begin
            if (tx_push) begin
                tx_fifo[tx_wptr] <= PWDATA;
                tx_wptr          <= tx_wptr + 1'b1;
            end
            if (tx_pop) begin
                tx_rptr <= tx_rptr + 1'b1;
            end
            if (tx_push && !tx_pop)
                tx_count <= tx_count + 1'b1;
            else if (!tx_push && tx_pop)
                tx_count <= tx_count - 1'b1;
        end
    end

    // RX FIFO Logic
    wire rx_pop = apb_read && (PADDR[5:0] == REG_RXFIFO) && !rx_empty;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN || ctrl_fifo_reset) begin
            rx_wptr  <= '0;
            rx_rptr  <= '0;
            rx_count <= '0;
        end else begin
            if (rx_push && !rx_full) begin
                rx_fifo[rx_wptr] <= rx_push_data;
                rx_wptr          <= rx_wptr + 1'b1;
            end
            if (rx_pop) begin
                rx_rptr <= rx_rptr + 1'b1;
            end
            if (rx_push && !rx_full && !rx_pop)
                rx_count <= rx_count + 1'b1;
            else if (!(rx_push && !rx_full) && rx_pop)
                rx_count <= rx_count - 1'b1;
        end
    end

    // SCLK Generator
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            clk_cnt           <= '0;
            sclk_reg          <= 1'b0;
            sclk_rising_edge  <= 1'b0;
            sclk_falling_edge <= 1'b0;
        end else begin
            sclk_rising_edge  <= 1'b0;
            sclk_falling_edge <= 1'b0;
            if (state == IDLE) begin
                clk_cnt  <= '0;
                sclk_reg <= ctrl_cpol;
            end else begin
                if (clk_cnt >= reg_clkdiv) begin
                    clk_cnt  <= '0;
                    sclk_reg <= ~sclk_reg;
                    if (~sclk_reg)
                        sclk_rising_edge  <= 1'b1;
                    else
                        sclk_falling_edge <= 1'b1;
                end else begin
                    clk_cnt <= clk_cnt + 1'b1;
                end
            end
        end
    end

    // Main SPI Master Transfer FSM
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            state         <= IDLE;
            bit_cnt       <= '0;
            shift_tx      <= '0;
            shift_rx      <= '0;
            tx_pop        <= 1'b0;
            rx_push       <= 1'b0;
            rx_push_data  <= '0;
            spi_mosi_o    <= 1'b0;
            spi_cs_n_o    <= {NUM_CS{1'b1}};
            transfer_done <= 1'b0;
            busy          <= 1'b0;
        end else begin
            tx_pop        <= 1'b0;
            rx_push       <= 1'b0;
            transfer_done <= 1'b0;

            case (state)
                IDLE: begin
                    busy       <= 1'b0;
                    spi_cs_n_o <= {NUM_CS{1'b1}};
                    spi_mosi_o <= 1'b0;

                    if (fsm_starting) begin
                        busy       <= 1'b1;
                        spi_cs_n_o <= reg_spics;

                        if (len_cmd > 0) begin
                            state      <= CMD_PHASE;
                            bit_cnt    <= len_cmd;
                            shift_tx   <= reg_spicmd << (32 - len_cmd);
                            spi_mosi_o <= reg_spicmd[len_cmd-1];
                        end else if (len_addr > 0) begin
                            state      <= ADDR_PHASE;
                            bit_cnt    <= len_addr;
                            shift_tx   <= reg_spiadr << (32 - len_addr);
                            spi_mosi_o <= reg_spiadr[len_addr-1];
                        end else if (len_dum > 0) begin
                            state   <= DUMMY_PHASE;
                            bit_cnt <= len_dum;
                        end else begin
                            state   <= DATA_PHASE;
                            bit_cnt <= len_data;
                            if (!tx_empty) begin
                                shift_tx   <= tx_fifo[tx_rptr];
                                tx_pop     <= 1'b1;
                                spi_mosi_o <= tx_fifo[tx_rptr][31];
                            end else begin
                                shift_tx   <= '0;
                                spi_mosi_o <= 1'b0;
                            end
                        end
                    end
                end

                CMD_PHASE: begin
                    if (shift_edge) begin
                        if (bit_cnt == 6'd1) begin
                            if (len_addr > 0) begin
                                state      <= ADDR_PHASE;
                                bit_cnt    <= len_addr;
                                shift_tx   <= reg_spiadr << (32 - len_addr);
                                spi_mosi_o <= reg_spiadr[len_addr-1];
                            end else if (len_dum > 0) begin
                                state      <= DUMMY_PHASE;
                                bit_cnt    <= len_dum;
                                spi_mosi_o <= 1'b0;
                            end else begin
                                state    <= DATA_PHASE;
                                bit_cnt  <= len_data;
                                shift_rx <= '0;
                                if (!tx_empty) begin
                                    shift_tx   <= tx_fifo[tx_rptr];
                                    tx_pop     <= 1'b1;
                                    spi_mosi_o <= tx_fifo[tx_rptr][31];
                                end else begin
                                    shift_tx   <= '0;
                                    spi_mosi_o <= 1'b0;
                                end
                            end
                        end else begin
                            bit_cnt    <= bit_cnt - 1'b1;
                            shift_tx   <= {shift_tx[30:0], 1'b0};
                            spi_mosi_o <= shift_tx[30];
                        end
                    end
                end

                ADDR_PHASE: begin
                    if (shift_edge) begin
                        if (bit_cnt == 6'd1) begin
                            if (len_dum > 0) begin
                                state      <= DUMMY_PHASE;
                                bit_cnt    <= len_dum;
                                spi_mosi_o <= 1'b0;
                            end else begin
                                state    <= DATA_PHASE;
                                bit_cnt  <= len_data;
                                shift_rx <= '0;
                                if (!tx_empty) begin
                                    shift_tx   <= tx_fifo[tx_rptr];
                                    tx_pop     <= 1'b1;
                                    spi_mosi_o <= tx_fifo[tx_rptr][31];
                                end else begin
                                    shift_tx   <= '0;
                                    spi_mosi_o <= 1'b0;
                                end
                            end
                        end else begin
                            bit_cnt    <= bit_cnt - 1'b1;
                            shift_tx   <= {shift_tx[30:0], 1'b0};
                            spi_mosi_o <= shift_tx[30];
                        end
                    end
                end

                DUMMY_PHASE: begin
                    if (shift_edge) begin
                        if (bit_cnt == 6'd1) begin
                            state    <= DATA_PHASE;
                            bit_cnt  <= len_data;
                            shift_rx <= '0;
                            if (!tx_empty) begin
                                shift_tx   <= tx_fifo[tx_rptr];
                                tx_pop     <= 1'b1;
                                spi_mosi_o <= tx_fifo[tx_rptr][31];
                            end else begin
                                shift_tx   <= '0;
                                spi_mosi_o <= 1'b0;
                            end
                        end else begin
                            bit_cnt <= bit_cnt - 1'b1;
                        end
                    end
                end

                DATA_PHASE: begin
                    if (sample_edge && !ctrl_tx_only) begin
                        shift_rx <= {shift_rx[30:0], miso_sync_2};
                    end

                    if (shift_edge) begin
                        if (bit_cnt == 6'd1) begin
                            if (!ctrl_tx_only) begin
                                rx_push      <= 1'b1;
                                rx_push_data <= shift_rx;
                            end
                            state <= CLEANUP;
                        end else begin
                            bit_cnt    <= bit_cnt - 1'b1;
                            shift_tx   <= {shift_tx[30:0], 1'b0};
                            spi_mosi_o <= shift_tx[30];
                        end
                    end
                end

                CLEANUP: begin
                    if (shift_edge || (clk_cnt >= reg_clkdiv)) begin
                        transfer_done <= 1'b1;
                        busy          <= 1'b0;
                        spi_cs_n_o    <= {NUM_CS{1'b1}};
                        spi_mosi_o    <= 1'b0;
                        state         <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    // Drive SCLK Output
    assign spi_sclk_o = (state == IDLE) ? ctrl_cpol : sclk_reg;

    // Interrupt / Event generation
    wire irq_done  = reg_intcfg[0] && done_sticky;
    wire irq_tx_wm = reg_intcfg[1] && (tx_count <= reg_intcfg[7:4]);
    wire irq_rx_wm = reg_intcfg[2] && (rx_count >= reg_intcfg[11:8]);
    assign event_o = irq_done || irq_tx_wm || irq_rx_wm;

    // APB Ready & Error responses
    assign PREADY  = 1'b1;
    assign PSLVERR = 1'b0;

    // APB Read Multiplexer
    always @(*) begin
        PRDATA = 32'h0000_0000;
        if (PSEL && !PWRITE) begin
            case (PADDR[5:0])
                REG_STATUS: PRDATA = {12'h0, rx_count[3:0], tx_count[3:0], 3'h0, rx_full, rx_empty, tx_empty, tx_full, busy};
                REG_CLKDIV: PRDATA = {24'h0, reg_clkdiv};
                REG_SPICMD: PRDATA = reg_spicmd;
                REG_SPIADR: PRDATA = reg_spiadr;
                REG_SPILEN: PRDATA = reg_spilen;
                REG_SPIDUM: PRDATA = reg_spidum;
                REG_RXFIFO: PRDATA = rx_fifo[rx_rptr];
                REG_INTCFG: PRDATA = reg_intcfg;
                REG_SPICS:  PRDATA = {{(32-NUM_CS){1'b0}}, reg_spics};
                REG_CTRL:   PRDATA = {25'h0, reg_ctrl};
                default:    PRDATA = 32'h0000_0000;
            endcase
        end
    end

endmodule
