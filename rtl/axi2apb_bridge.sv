`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axi2apb_bridge
// Description: Synthesizable AXI4-Lite to AMBA APB3/APB4 Protocol Bridge.
//              Designed following the PULP Platform (pulp-platform/axi)
//              axi_lite_to_apb guidelines referenced in the 1-TOPS SoC guidelines.
//
// Signoff Compliance:
// - Checklist 3.11: AXI4-Lite to APB bridge in place for core-to-peripheral path
// - Checklist 6.6: Bus bridge protocol (ordering, responses, alignment, byte enables)
//
// Protocol Features:
// 1. Independent AW and W channel handshake tracking.
// 2. Strict APB Setup and Access phase generation with PREADY wait-state handling.
// 3. Translates APB PSLVERR into AXI SLVERR (2'b10) response.
// 4. Propagates write strobes (PSTRB / byte enables) down to APB peripherals.
//////////////////////////////////////////////////////////////////////////////////

module axi2apb_bridge #(
    parameter int AW             = 32,
    parameter int DW             = 32,
    parameter int APB_ADDR_WIDTH = 12
)(
    input  logic                      ACLK,
    input  logic                      ARESETn,

    // =========================================================================
    // AXI4-Lite Slave Interface
    // =========================================================================
    // Write Address Channel
    input  logic [AW-1:0]             AWADDR,
    input  logic [2:0]                AWPROT,
    input  logic                      AWVALID,
    output logic                      AWREADY,

    // Write Data Channel
    input  logic [DW-1:0]             WDATA,
    input  logic [(DW/8)-1:0]         WSTRB,
    input  logic                      WVALID,
    output logic                      WREADY,

    // Write Response Channel
    output logic [1:0]                BRESP,
    output logic                      BVALID,
    input  logic                      BREADY,

    // Read Address Channel
    input  logic [AW-1:0]             ARADDR,
    input  logic [2:0]                ARPROT,
    input  logic                      ARVALID,
    output logic                      ARREADY,

    // Read Data Channel
    output logic [DW-1:0]             RDATA,
    output logic [1:0]                RRESP,
    output logic                      RVALID,
    input  logic                      RREADY,

    // =========================================================================
    // APB Master Interface
    // =========================================================================
    output logic [APB_ADDR_WIDTH-1:0] PADDR,
    output logic [DW-1:0]             PWDATA,
    output logic                      PWRITE,
    output logic                      PSEL,
    output logic                      PENABLE,
    output logic [(DW/8)-1:0]         PSTRB,
    output logic [2:0]                PPROT,
    input  logic [DW-1:0]             PRDATA,
    input  logic                      PREADY,
    input  logic                      PSLVERR
);

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;

    // Bridge FSM States
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_APB_SETUP,
        ST_APB_ACCESS,
        ST_WRESP,
        ST_RRESP
    } bridge_state_t;

    bridge_state_t state_q, state_d;

    // Internal latch registers for decoupled AXI channels
    logic                    aw_seen_q, aw_seen_d;
    logic                    w_seen_q,  w_seen_d;
    logic [AW-1:0]           awaddr_q,  awaddr_d;
    logic [2:0]              awprot_q,  awprot_d;
    logic [DW-1:0]           wdata_q,   wdata_d;
    logic [(DW/8)-1:0]       wstrb_q,   wstrb_d;

    logic [AW-1:0]           araddr_q,  araddr_d;
    logic [2:0]              arprot_q,  arprot_d;

    logic [DW-1:0]           rdata_q,   rdata_d;
    logic [1:0]              rresp_q,   rresp_d;
    logic [1:0]              bresp_q,   bresp_d;

    // APB output registers
    logic [APB_ADDR_WIDTH-1:0] paddr_q,   paddr_d;
    logic [DW-1:0]             pwdata_q,  pwdata_d;
    logic                      pwrite_q,  pwrite_d;
    logic                      psel_q,    psel_d;
    logic                      penable_q, penable_d;
    logic [(DW/8)-1:0]         pstrb_q,   pstrb_d;
    logic [2:0]                pprot_q,   pprot_d;

    assign PADDR   = paddr_q;
    assign PWDATA  = pwdata_q;
    assign PWRITE  = pwrite_q;
    assign PSEL    = psel_q;
    assign PENABLE = penable_q;
    assign PSTRB   = pstrb_q;
    assign PPROT   = pprot_q;

    assign RDATA   = rdata_q;
    assign RRESP   = rresp_q;
    assign BRESP   = bresp_q;

    // Handshake Ready Signals
    wire aw_fire = (state_q == ST_IDLE) && !aw_seen_q && AWVALID;
    wire w_fire  = (state_q == ST_IDLE) && !w_seen_q  && WVALID;

    assign AWREADY = (state_q == ST_IDLE) && !aw_seen_q;
    assign WREADY  = (state_q == ST_IDLE) && !w_seen_q;

    // Give priority to pending write if write address or data already arrived
    wire ar_ready_comb = (state_q == ST_IDLE) && !aw_seen_q && !w_seen_q && !AWVALID && ARVALID;
    assign ARREADY = ar_ready_comb;

    assign BVALID = (state_q == ST_WRESP);
    assign RVALID = (state_q == ST_RRESP);

    wire write_req_ready = (aw_seen_q || aw_fire) && (w_seen_q || w_fire);

    always_comb begin
        state_d   = state_q;
        aw_seen_d = aw_seen_q;
        w_seen_d  = w_seen_q;
        awaddr_d  = awaddr_q;
        awprot_d  = awprot_q;
        wdata_d   = wdata_q;
        wstrb_d   = wstrb_q;
        araddr_d  = araddr_q;
        arprot_d  = arprot_q;
        rdata_d   = rdata_q;
        rresp_d   = rresp_q;
        bresp_d   = bresp_q;

        paddr_d   = paddr_q;
        pwdata_d  = pwdata_q;
        pwrite_d  = pwrite_q;
        psel_d    = psel_q;
        penable_d = penable_q;
        pstrb_d   = pstrb_q;
        pprot_d   = pprot_q;

        // Latch incoming write channel info
        if (aw_fire) begin
            aw_seen_d = 1'b1;
            awaddr_d  = AWADDR;
            awprot_d  = AWPROT;
        end
        if (w_fire) begin
            w_seen_d  = 1'b1;
            wdata_d   = WDATA;
            wstrb_d   = WSTRB;
        end

        case (state_q)
            ST_IDLE: begin
                psel_d    = 1'b0;
                penable_d = 1'b0;

                // Priority 1: Write transfer (both AW and W ready)
                if (write_req_ready) begin
                    logic [AW-1:0]     eff_awaddr;
                    logic [2:0]        eff_awprot;
                    logic [DW-1:0]     eff_wdata;
                    logic [(DW/8)-1:0] eff_wstrb;

                    eff_awaddr = aw_seen_q ? awaddr_q : AWADDR;
                    eff_awprot = aw_seen_q ? awprot_q : AWPROT;
                    eff_wdata  = w_seen_q  ? wdata_q  : WDATA;
                    eff_wstrb  = w_seen_q  ? wstrb_q  : WSTRB;

                    paddr_d    = eff_awaddr[APB_ADDR_WIDTH-1:0];
                    pwdata_d   = eff_wdata;
                    pwrite_d   = 1'b1;
                    psel_d     = 1'b1;
                    penable_d  = 1'b0;
                    pstrb_d    = eff_wstrb;
                    pprot_d    = eff_awprot;

                    state_d    = ST_APB_SETUP;
                end
                // Priority 2: Read transfer
                else if (ar_ready_comb) begin
                    araddr_d   = ARADDR;
                    arprot_d   = ARPROT;

                    paddr_d    = ARADDR[APB_ADDR_WIDTH-1:0];
                    pwdata_d   = '0;
                    pwrite_d   = 1'b0;
                    psel_d     = 1'b1;
                    penable_d  = 1'b0;
                    pstrb_d    = '1;
                    pprot_d    = ARPROT;

                    state_d    = ST_APB_SETUP;
                end
            end

            // APB Phase 1: SETUP (PSEL=1, PENABLE=0)
            ST_APB_SETUP: begin
                psel_d    = 1'b1;
                penable_d = 1'b1; // Enter ACCESS phase in next cycle
                state_d   = ST_APB_ACCESS;
            end

            // APB Phase 2: ACCESS (PSEL=1, PENABLE=1, wait for PREADY)
            ST_APB_ACCESS: begin
                psel_d    = 1'b1;
                penable_d = 1'b1;

                if (PREADY) begin
                    psel_d    = 1'b0;
                    penable_d = 1'b0;

                    if (pwrite_q) begin
                        bresp_d   = PSLVERR ? RESP_SLVERR : RESP_OKAY;
                        state_d   = ST_WRESP;
                    end else begin
                        rdata_d   = PRDATA;
                        rresp_d   = PSLVERR ? RESP_SLVERR : RESP_OKAY;
                        state_d   = ST_RRESP;
                    end
                end
            end

            // AXI Write Response Channel
            ST_WRESP: begin
                psel_d    = 1'b0;
                penable_d = 1'b0;
                if (BREADY) begin
                    aw_seen_d = 1'b0;
                    w_seen_d  = 1'b0;
                    state_d   = ST_IDLE;
                end
            end

            // AXI Read Response Channel
            ST_RRESP: begin
                psel_d    = 1'b0;
                penable_d = 1'b0;
                if (RREADY) begin
                    state_d   = ST_IDLE;
                end
            end

            default: state_d = ST_IDLE;
        endcase
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            state_q   <= ST_IDLE;
            aw_seen_q <= 1'b0;
            w_seen_q  <= 1'b0;
            awaddr_q  <= '0;
            awprot_q  <= '0;
            wdata_q   <= '0;
            wstrb_q   <= '0;
            araddr_q  <= '0;
            arprot_q  <= '0;
            rdata_q   <= '0;
            rresp_q   <= RESP_OKAY;
            bresp_q   <= RESP_OKAY;
            paddr_q   <= '0;
            pwdata_q  <= '0;
            pwrite_q  <= 1'b0;
            psel_q    <= 1'b0;
            penable_q <= 1'b0;
            pstrb_q   <= '0;
            pprot_q   <= '0;
        end else begin
            state_q   <= state_d;
            aw_seen_q <= aw_seen_d;
            w_seen_q  <= w_seen_d;
            awaddr_q  <= awaddr_d;
            awprot_q  <= awprot_d;
            wdata_q   <= wdata_d;
            wstrb_q   <= wstrb_d;
            araddr_q  <= araddr_d;
            arprot_q  <= arprot_d;
            rdata_q   <= rdata_d;
            rresp_q   <= rresp_d;
            bresp_q   <= bresp_d;
            paddr_q   <= paddr_d;
            pwdata_q  <= pwdata_d;
            pwrite_q  <= pwrite_d;
            psel_q    <= psel_d;
            penable_q <= penable_d;
            pstrb_q   <= pstrb_d;
            pprot_q   <= pprot_d;
        end
    end

endmodule

