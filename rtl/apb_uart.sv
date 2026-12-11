`timescale 1ns / 1ps






module apb_uart #(
    parameter APB_ADDR_WIDTH = 32,
    parameter APB_DATA_WIDTH = 32,
    parameter FIFO_DEPTH      = 16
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
    output logic                      tx_o,
    input  logic                      rx_i,
    input  logic                      cts_n_i,
    output logic                      rts_n_o,
    output logic                      event_o
);
    wire [2:0] reg_addr         = PADDR[4:2];
    localparam [2:0] ADDR_RBR_THR_DLL = 3'h0;
    localparam [2:0] ADDR_IER_DLM     = 3'h1;
    localparam [2:0] ADDR_IIR_FCR     = 3'h2;
    localparam [2:0] ADDR_LCR         = 3'h3;
    localparam [2:0] ADDR_MCR         = 3'h4;
    localparam [2:0] ADDR_LSR         = 3'h5;
    localparam [2:0] ADDR_SCR         = 3'h7;
    logic [7:0] reg_lcr;
    logic [7:0] reg_ier;
    logic [7:0] reg_mcr;
    logic [7:0] reg_scr;
    logic [7:0] reg_dll;
    logic [7:0] reg_dlm;
    wire [1:0] lcr_word_length = reg_lcr[1:0];
    wire       lcr_stop_bits   = reg_lcr[2];
    wire       lcr_parity_en   = reg_lcr[3];
    wire       lcr_even_parity = reg_lcr[4];
    wire       lcr_dlab        = reg_lcr[7];
    wire fcr_write  = PSEL && PENABLE && PWRITE && (reg_addr == ADDR_IIR_FCR);
    wire fcr_rx_clr = fcr_write && PWDATA[1];
    wire fcr_tx_clr = fcr_write && PWDATA[2];
    logic rx_sync_1, rx_sync_2;
    logic cts_sync_1, cts_sync_2;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            rx_sync_1  <= 1'b1;
            rx_sync_2  <= 1'b1;
            cts_sync_1 <= 1'b1;
            cts_sync_2 <= 1'b1;
        end else begin
            rx_sync_1  <= rx_i;
            rx_sync_2  <= rx_sync_1;
            cts_sync_1 <= cts_n_i;
            cts_sync_2 <= cts_sync_1;
        end
    end
    wire [15:0] divisor = {reg_dlm, reg_dll};
    logic [15:0] baud_cnt;
    logic        baud_tick_16x;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            baud_cnt      <= '0;
            baud_tick_16x <= 1'b0;
        end else begin
            if (divisor == 16'd0) begin
                baud_cnt      <= '0;
                baud_tick_16x <= 1'b0;
            end else if (baud_cnt >= (divisor - 1'b1)) begin
                baud_cnt      <= '0;
                baud_tick_16x <= 1'b1;
            end else begin
                baud_cnt      <= baud_cnt + 1'b1;
                baud_tick_16x <= 1'b0;
            end
        end
    end
    logic [3:0] baud_16x_cnt;
    logic       baud_tick_1x;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            baud_16x_cnt <= '0;
            baud_tick_1x <= 1'b0;
        end else if (baud_tick_16x) begin
            baud_16x_cnt <= baud_16x_cnt + 1'b1;
            baud_tick_1x <= (baud_16x_cnt == 4'hF);
        end else begin
            baud_tick_1x <= 1'b0;
        end
    end
    logic [7:0] tx_fifo [0:15];
    logic [3:0] tx_fifo_wptr, tx_fifo_rptr;
    logic [4:0] tx_fifo_count;
    wire        tx_fifo_full  = (tx_fifo_count == 5'd16);
    wire        tx_fifo_empty = (tx_fifo_count == 5'd0);
    typedef enum logic [2:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_PARITY,
        TX_STOP
    } tx_state_t;
    tx_state_t tx_state;
    logic [7:0] tx_shift_reg;
    logic [2:0] tx_bit_cnt;
    logic       tx_parity_bit;
    logic       tx_pop;
    wire auto_cts_en = reg_mcr[5];
    wire cts_allow   = !auto_cts_en || !cts_sync_2;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            tx_state      <= TX_IDLE;
            tx_o          <= 1'b1;
            tx_shift_reg  <= '0;
            tx_bit_cnt    <= '0;
            tx_parity_bit <= 1'b0;
            tx_pop        <= 1'b0;
        end else begin
            tx_pop <= 1'b0;
            case (tx_state)
                TX_IDLE: begin
                    tx_o <= 1'b1;
                    // Assert start bit on the baud_tick_1x boundary so all
                    // subsequent data bits are correctly spaced.
                    if (!tx_fifo_empty && cts_allow && baud_tick_1x) begin
                        tx_shift_reg  <= tx_fifo[tx_fifo_rptr];
                        tx_pop        <= 1'b1;
                        tx_o          <= 1'b0;   // START BIT â€“ goes low immediately
                        tx_bit_cnt    <= '0;
                        tx_parity_bit <= lcr_even_parity ? ^tx_shift_reg : ~(^tx_shift_reg);
                        tx_state      <= TX_DATA; // Skip TX_START (was wasting 1 bit period)
                    end
                end
                TX_START: begin  // Dead state â€“ kept so enum compiles; never entered
                    tx_state <= TX_DATA;
                end
                TX_DATA: begin
                    if (baud_tick_1x) begin
                        tx_o         <= tx_shift_reg[0];
                        tx_shift_reg <= {1'b0, tx_shift_reg[7:1]};
                        if (tx_bit_cnt == 3'd7) begin
                            if (lcr_parity_en)
                                tx_state <= TX_PARITY;
                            else
                                tx_state <= TX_STOP;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                        end
                    end
                end
                TX_PARITY: begin
                    if (baud_tick_1x) begin
                        tx_o     <= tx_parity_bit;
                        tx_state <= TX_STOP;
                    end
                end
                TX_STOP: begin
                    if (baud_tick_1x) begin
                        tx_o     <= 1'b1;
                        tx_state <= TX_IDLE;
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end
    wire thr_write = PSEL && PENABLE && PWRITE && (reg_addr == ADDR_RBR_THR_DLL) && !lcr_dlab;

    always @(posedge CLK) begin
        if (thr_write)
            $display("[%0t ns] UART_HW_THR_WRITE: CPU Wrote 0x%02h ('%c') to UART THR!", $time, PWDATA[7:0], PWDATA[7:0]);
    end
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            tx_fifo_wptr  <= '0;
            tx_fifo_rptr  <= '0;
            tx_fifo_count <= '0;
        end else if (fcr_tx_clr) begin
            tx_fifo_wptr  <= '0;
            tx_fifo_rptr  <= '0;
            tx_fifo_count <= '0;
        end else begin
            if (thr_write && !tx_fifo_full) begin
                tx_fifo[tx_fifo_wptr] <= PWDATA[7:0];
                tx_fifo_wptr          <= tx_fifo_wptr + 1'b1;
            end
            if (tx_pop) begin
                tx_fifo_rptr <= tx_fifo_rptr + 1'b1;
            end
            if (thr_write && !tx_fifo_full && !tx_pop)
                tx_fifo_count <= tx_fifo_count + 1'b1;
            else if (!(thr_write && !tx_fifo_full) && tx_pop)
                tx_fifo_count <= tx_fifo_count - 1'b1;
        end
    end
    logic [7:0] rx_fifo [0:15];
    logic [3:0] rx_fifo_wptr, rx_fifo_rptr;
    logic [4:0] rx_fifo_count;
    wire        rx_fifo_full  = (rx_fifo_count == 5'd16);
    wire        rx_fifo_empty = (rx_fifo_count == 5'd0);
    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_PARITY,
        RX_STOP
    } rx_state_t;
    rx_state_t rx_state;
    logic [3:0] rx_sample_cnt;
    logic [2:0] rx_bit_cnt;
    logic [7:0] rx_shift_reg;
    logic       rx_push;
    logic [7:0] rx_push_data;
    logic       err_overrun, err_parity, err_framing;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            rx_state      <= RX_IDLE;
            rx_sample_cnt <= '0;
            rx_bit_cnt    <= '0;
            rx_shift_reg  <= '0;
            rx_push       <= 1'b0;
            rx_push_data  <= '0;
            err_framing   <= 1'b0;
            err_parity    <= 1'b0;
            err_overrun   <= 1'b0;
        end else begin
            rx_push <= 1'b0;
            if (baud_tick_16x) begin
                case (rx_state)
                    RX_IDLE: begin
                        if (!rx_sync_2) begin
                            rx_sample_cnt <= '0;
                            rx_state      <= RX_START;
                        end
                    end
                    RX_START: begin
                        if (rx_sample_cnt == 4'h7) begin
                            if (!rx_sync_2) begin
                                rx_sample_cnt <= '0;
                                rx_bit_cnt    <= '0;
                                rx_state      <= RX_DATA;
                            end else begin
                                rx_state <= RX_IDLE;
                            end
                        end else begin
                            rx_sample_cnt <= rx_sample_cnt + 1'b1;
                        end
                    end
                    RX_DATA: begin
                        if (rx_sample_cnt == 4'hF) begin
                            rx_sample_cnt <= '0;
                            rx_shift_reg  <= {rx_sync_2, rx_shift_reg[7:1]};
                            if (rx_bit_cnt == 3'd7) begin
                                if (lcr_parity_en)
                                    rx_state <= RX_PARITY;
                                else
                                    rx_state <= RX_STOP;
                            end else begin
                                rx_bit_cnt <= rx_bit_cnt + 1'b1;
                            end
                        end else begin
                            rx_sample_cnt <= rx_sample_cnt + 1'b1;
                        end
                    end
                    RX_PARITY: begin
                        if (rx_sample_cnt == 4'h7) begin
                            if (rx_sync_2 != (lcr_even_parity ? ^rx_shift_reg : ~(^rx_shift_reg))) begin
                                err_parity <= 1'b1;
                            end
                        end
                        if (rx_sample_cnt == 4'hF) begin
                            rx_sample_cnt <= '0;
                            rx_state      <= RX_STOP;
                        end else begin
                            rx_sample_cnt <= rx_sample_cnt + 1'b1;
                        end
                    end
                    RX_STOP: begin
                        if (rx_sample_cnt == 4'hF) begin
                            rx_sample_cnt <= '0;
                            if (rx_sync_2) begin
                                rx_push      <= 1'b1;
                                rx_push_data <= rx_shift_reg;
                                if (rx_fifo_full) begin
                                    err_overrun <= 1'b1;
                                end
                            end else begin
                                err_framing  <= 1'b1;
                            end
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_sample_cnt <= rx_sample_cnt + 1'b1;
                        end
                    end
                    default: rx_state <= RX_IDLE;
                endcase
            end
        end
    end
    wire rbr_read = PSEL && PENABLE && !PWRITE && (reg_addr == ADDR_RBR_THR_DLL) && !lcr_dlab;
    wire [7:0] rx_data_out = rx_fifo[rx_fifo_rptr];
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            rx_fifo_wptr  <= '0;
            rx_fifo_rptr  <= '0;
            rx_fifo_count <= '0;
        end else if (fcr_rx_clr) begin
            rx_fifo_wptr  <= '0;
            rx_fifo_rptr  <= '0;
            rx_fifo_count <= '0;
        end else begin
            if (rx_push && !rx_fifo_full) begin
                rx_fifo[rx_fifo_wptr] <= rx_push_data;
                rx_fifo_wptr          <= rx_fifo_wptr + 1'b1;
            end
            if (rbr_read && !rx_fifo_empty) begin
                rx_fifo_rptr <= rx_fifo_rptr + 1'b1;
            end
            if (rx_push && !rx_fifo_full && !(rbr_read && !rx_fifo_empty))
                rx_fifo_count <= rx_fifo_count + 1'b1;
            else if (!(rx_push && !rx_fifo_full) && (rbr_read && !rx_fifo_empty))
                rx_fifo_count <= rx_fifo_count - 1'b1;
        end
    end
    wire auto_rts_en = reg_mcr[1];
    always_comb begin
        if (auto_rts_en)
            rts_n_o = (rx_fifo_count >= 5'd14);
        else
            rts_n_o = reg_mcr[1];
    end
    wire lsr_dr   = !rx_fifo_empty;
    wire lsr_oe   = err_overrun;
    wire lsr_pe   = err_parity;
    wire lsr_fe   = err_framing;
    wire lsr_thre = tx_fifo_empty;
    wire lsr_temt = tx_fifo_empty && (tx_state == TX_IDLE);
    wire [7:0] reg_lsr = {1'b0, lsr_temt, lsr_thre, 1'b0, lsr_fe, lsr_pe, lsr_oe, lsr_dr};
    wire ier_erbfi = reg_ier[0];
    wire ier_etbei = reg_ier[1];
    wire ier_elsi  = reg_ier[2];
    assign event_o = (ier_erbfi && lsr_dr)   ||
                     (ier_etbei && lsr_thre) ||
                     (ier_elsi  && (lsr_oe || lsr_pe || lsr_fe));
    assign PREADY  = 1'b1;

    always @(tx_o) begin

    end
    assign PSLVERR = 1'b0;
    always_ff @(posedge CLK or negedge RSTN) begin
        if (!RSTN) begin
            reg_ier <= 8'h00;
            reg_lcr <= 8'h00;
            reg_mcr <= 8'h00;
            reg_scr <= 8'h00;
            reg_dll <= 8'h01;
            reg_dlm <= 8'h00;
        end else if (PSEL && PENABLE && PWRITE) begin
            case (reg_addr)
                ADDR_RBR_THR_DLL: if (lcr_dlab) reg_dll <= PWDATA[7:0];
                ADDR_IER_DLM:     if (lcr_dlab) reg_dlm <= PWDATA[7:0]; else reg_ier <= PWDATA[7:0];
                ADDR_LCR:         reg_lcr <= PWDATA[7:0];
                ADDR_MCR:         reg_mcr <= PWDATA[7:0];
                ADDR_SCR:         reg_scr <= PWDATA[7:0];
                default: ;
            endcase
        end
    end
    always @(*) begin
        PRDATA = 32'h0000_0000;
        if (PSEL && !PWRITE) begin
            case (reg_addr)
                ADDR_RBR_THR_DLL: PRDATA = lcr_dlab ? {24'b0, reg_dll} : {24'b0, rx_data_out};
                ADDR_IER_DLM:     PRDATA = lcr_dlab ? {24'b0, reg_dlm} : {24'b0, reg_ier};
                ADDR_IIR_FCR: PRDATA = {24'b0, 4'b1100,
                                (ier_erbfi && lsr_dr)   ? 3'b010 :
                                (ier_etbei && lsr_thre) ? 3'b001 :
                                                          3'b000,
                                !(ier_erbfi && lsr_dr) && !(ier_etbei && lsr_thre)};
                ADDR_LCR:         PRDATA = {24'b0, reg_lcr};
                ADDR_MCR:         PRDATA = {24'b0, reg_mcr};
                ADDR_LSR:         PRDATA = {24'b0, reg_lsr};
                ADDR_SCR:         PRDATA = {24'b0, reg_scr};
                default:          PRDATA = 32'h0000_0000;
            endcase
        end
    end
endmodule
