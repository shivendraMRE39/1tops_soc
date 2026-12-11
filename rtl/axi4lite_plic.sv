`timescale 1ns / 1ps
// ============================================================
// AXI4-Lite wrapper around the `plic` core (unchanged internally).
// Mirrors axi4lite_slave.sv's AW/W independent-acceptance tracking,
// but instead of writing a regs[] array directly, it pulses the
// plic core's psel/penable/pwrite for exactly one cycle per AXI
// write, and one cycle per AXI read (needed because PLIC's
// CLAIM/COMPLETE register has a real side-effect on each access --
// it must fire exactly once per transaction, never held/re-fired).
// ============================================================

module axi4lite_plic #(
    parameter AW       = 32,
    parameter DW       = 32,
    parameter NUM_SRC  = 8,
    parameter PRIO_W   = 3
)(
    input  logic             ACLK,
    input  logic             ARESETn,

    // Write Address
    input  logic [AW-1:0]    AWADDR,
    input  logic [2:0]       AWPROT,
    input  logic             AWVALID,
    output logic              AWREADY,

    // Write Data
    input  logic [DW-1:0]    WDATA,
    input  logic [DW/8-1:0]  WSTRB,
    input  logic             WVALID,
    output logic             WREADY,

    // Write Response
    output logic [1:0]       BRESP,
    output logic             BVALID,
    input  logic             BREADY,

    // Read Address
    input  logic [AW-1:0]    ARADDR,
    input  logic [2:0]       ARPROT,
    input  logic             ARVALID,
    output logic             ARREADY,

    // Read Data
    output logic [DW-1:0]    RDATA,
    output logic [1:0]       RRESP,
    output logic             RVALID,
    input  logic             RREADY,

    // PLIC-specific
    input  logic [NUM_SRC-1:0] irq_src_i,
    output logic                eip_o
);

    localparam logic [1:0] OKAY = 2'b00;
 logic [31:0] plic_prdata;
    // ------------------------------------------------------------
    // AW/W independent-acceptance tracking (same shape as axi4lite_slave)
    // ------------------------------------------------------------
    logic [AW-1:0]   awaddr_reg;
    logic             aw_seen, w_seen;
    logic [DW-1:0]    wdata_reg;
    logic [DW/8-1:0]  wstrb_reg;
    logic             bvalid_reg;

    assign AWREADY = !aw_seen;
    assign WREADY  = !w_seen;
    assign BVALID  = bvalid_reg;
    assign BRESP   = OKAY;   // PLIC's 256B window has no illegal-offset trap; always OKAY

    logic [AW-1:0]   write_addr;
    logic [DW-1:0]   write_data;

    assign write_addr = aw_seen ? awaddr_reg : AWADDR;
    assign write_data = w_seen  ? wdata_reg  : WDATA;

    logic write_fire;
    assign write_fire = (aw_seen || (AWVALID && AWREADY)) &&
                         (w_seen  || (WVALID  && WREADY))  &&
                         !bvalid_reg;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            aw_seen    <= 1'b0;
            w_seen     <= 1'b0;
            awaddr_reg <= '0;
            wdata_reg  <= '0;
            wstrb_reg  <= '0;
            bvalid_reg <= 1'b0;
        end else begin
            if (AWVALID && AWREADY) begin
                aw_seen    <= 1'b1;
                awaddr_reg <= AWADDR;
            end
            if (WVALID && WREADY) begin
                w_seen    <= 1'b1;
                wdata_reg <= WDATA;
                wstrb_reg <= WSTRB;
            end
            if (write_fire) begin
                bvalid_reg <= 1'b1;
            end
            if (BVALID && BREADY) begin
                bvalid_reg <= 1'b0;
                aw_seen    <= 1'b0;
                w_seen     <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Read path: mirrors axi4lite_slave's RD_IDLE/RD_RESP FSM. The
    // ARVALID&&ARREADY acceptance cycle IS the cycle we pulse the
    // plic core's read (so its claim side-effect, if this is the
    // CLAIM register, commits exactly once, at accept time).
    // ------------------------------------------------------------
    typedef enum logic { RD_IDLE, RD_RESP } rd_state_t;
    rd_state_t rd_state, rd_next;

    logic [DW-1:0] rdata_reg;
    logic          rd_accept_pulse; // 1 cycle: the ARVALID&&ARREADY accept

    assign rd_accept_pulse = (rd_state == RD_IDLE) && ARVALID && ARREADY;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rd_state  <= RD_IDLE;
            rdata_reg <= '0;
        end else begin
            rd_state <= rd_next;
            if (rd_accept_pulse) begin
                rdata_reg <= plic_prdata; // sampled combinationally, same cycle as the pulse below
            end
        end
    end

    always_comb begin
        rd_next = rd_state;
        ARREADY = 1'b0;
        RVALID  = 1'b0;
        RDATA   = rdata_reg;
        RRESP   = OKAY;
        case (rd_state)
            RD_IDLE: begin
                ARREADY = 1'b1;
                if (ARVALID && ARREADY) rd_next = RD_RESP;
            end
            RD_RESP: begin
                RVALID = 1'b1;
                if (RREADY && RVALID) rd_next = RD_IDLE;
            end
            default: rd_next = RD_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Drive the plic core: psel tied high (this wrapper is its sole
    // owner), penable pulsed exactly one cycle per write/read, pwrite
    // set accordingly. paddr takes the low 8 bits of whichever access
    // is live this cycle (write_addr during a write pulse, ARADDR
    // during a read pulse) -- see axi4lite_interconnect.sv's header
    // comment: this only works because the interconnect passes the
    // raw un-offset address and every base in the map is aligned to
    // at least 4KB, so the low 8 bits are already PLIC's own offset.
    // ------------------------------------------------------------
//    logic [31:0] plic_prdata;
    logic        plic_pready, plic_pslverr; // unused (single-cycle core, never errors)

    plic #(
        .NUM_SRC (NUM_SRC),
        .PRIO_W  (PRIO_W)
    ) plic_core (
        .pclk      (ACLK),
        .presetn   (ARESETn),
        .psel      (1'b1),
        .penable   (write_fire | rd_accept_pulse),
        .pwrite    (write_fire),
        .paddr     ({4'b0000, write_fire ? write_addr[7:0] : ARADDR[7:0]}),
        .pwdata    (write_data),
        .prdata    (plic_prdata),
        .pready    (plic_pready),
        .pslverr   (plic_pslverr),
        .irq_src_i (irq_src_i),
        .eip_o     (eip_o)
    );

endmodule