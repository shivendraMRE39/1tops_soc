`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axi4lite_interconnect
// Description: AXI4-Lite Interconnect - 1 Master, N Slaves, Address-Decoded.
//              Slave-side ports are FLATTENED (packed vectors, indexed with +: )
//              for synthesis safety across Synopsys DC, Cadence Genus, and Xcelium.
//
// Default Memory Map (NUM_SLAVES = 3, 4KB windows):
//   Slave 0 : 0x0000_1000 - 0x0000_1FFF   APB Bridge (axi2apb_bridge -> GPIO, Timer, UART, SPI)
//   Slave 1 : 0x0000_E000 - 0x0000_EFFF   Register File (axi4lite_slave)
//   Slave 2 : 0x0000_F000 - 0x0000_FFFF   PLIC (axi4lite_plic)
//
// Unmapped accesses return DECERR (2'b11) via the integrated decode-error responder.
//////////////////////////////////////////////////////////////////////////////////

module axi4lite_interconnect #(
    parameter int AW = 32,
    parameter int DW = 32,
    parameter int NUM_SLAVES = 3,
    parameter logic [31:0] BASE_ADDR [0:NUM_SLAVES-1] = '{32'h0000_1000, 32'h0000_E000, 32'h0000_F000},
    parameter logic [31:0] ADDR_SIZE [0:NUM_SLAVES-1] = '{32'h0000_1000, 32'h0000_1000, 32'h0000_1000}
)(
    input  logic            ACLK,
    input  logic            ARESETn,

    // ---------------- Master-side port ----------------
    input  logic [AW-1:0]   AWADDR_M,
    input  logic [2:0]      AWPROT_M,
    input  logic            AWVALID_M,
    output logic            AWREADY_M,

    input  logic [DW-1:0]   WDATA_M,
    input  logic [DW/8-1:0] WSTRB_M,
    input  logic            WVALID_M,
    output logic            WREADY_M,

    output logic [1:0]      BRESP_M,
    output logic            BVALID_M,
    input  logic            BREADY_M,

    input  logic [AW-1:0]   ARADDR_M,
    input  logic [2:0]      ARPROT_M,
    input  logic            ARVALID_M,
    output logic            ARREADY_M,

    output logic [DW-1:0]   RDATA_M,
    output logic [1:0]      RRESP_M,
    output logic            RVALID_M,
    input  logic            RREADY_M,

    // ---------------- Slave-side ports (flattened) ----------------
    output logic [NUM_SLAVES*AW-1:0]      AWADDR_S,
    output logic [NUM_SLAVES*3-1:0]       AWPROT_S,
    output logic [NUM_SLAVES-1:0]         AWVALID_S,
    input  logic [NUM_SLAVES-1:0]         AWREADY_S,

    output logic [NUM_SLAVES*DW-1:0]      WDATA_S,
    output logic [NUM_SLAVES*(DW/8)-1:0]  WSTRB_S,
    output logic [NUM_SLAVES-1:0]         WVALID_S,
    input  logic [NUM_SLAVES-1:0]         WREADY_S,

    input  logic [NUM_SLAVES*2-1:0]       BRESP_S,
    input  logic [NUM_SLAVES-1:0]         BVALID_S,
    output logic [NUM_SLAVES-1:0]         BREADY_S,

    output logic [NUM_SLAVES*AW-1:0]      ARADDR_S,
    output logic [NUM_SLAVES*3-1:0]       ARPROT_S,
    output logic [NUM_SLAVES-1:0]         ARVALID_S,
    input  logic [NUM_SLAVES-1:0]         ARREADY_S,

    input  logic [NUM_SLAVES*DW-1:0]      RDATA_S,
    input  logic [NUM_SLAVES*2-1:0]       RRESP_S,
    input  logic [NUM_SLAVES-1:0]         RVALID_S,
    output logic [NUM_SLAVES-1:0]         RREADY_S
);

    localparam int SEL_W = (NUM_SLAVES <= 1) ? 1 : $clog2(NUM_SLAVES);
    localparam logic [1:0] OKAY   = 2'b00;
    localparam logic [1:0] DECERR = 2'b11;

    // ------------------------------------------------------------
    // Address decode (combinational, live off AWADDR_M / ARADDR_M)
    // ------------------------------------------------------------
    logic [SEL_W-1:0] aw_sel, ar_sel;
    logic             aw_hit, ar_hit;

    always_comb begin
        aw_hit = 1'b0;
        aw_sel = '0;
        for (int i = 0; i < NUM_SLAVES; i++) begin
            if ((AWADDR_M >= BASE_ADDR[i]) && (AWADDR_M < BASE_ADDR[i] + ADDR_SIZE[i])) begin
                aw_hit = 1'b1;
                aw_sel = i[SEL_W-1:0];
            end
        end
    end

    always_comb begin
        ar_hit = 1'b0;
        ar_sel = '0;
        for (int i = 0; i < NUM_SLAVES; i++) begin
            if ((ARADDR_M >= BASE_ADDR[i]) && (ARADDR_M < BASE_ADDR[i] + ADDR_SIZE[i])) begin
                ar_hit = 1'b1;
                ar_sel = i[SEL_W-1:0];
            end
        end
    end

    // ------------------------------------------------------------
    // Fan requests out to every slave slot's slice; only the decoded
    // slave actually sees VALID asserted.
    // ------------------------------------------------------------
    always_comb begin
        for (int i = 0; i < NUM_SLAVES; i++) begin
            AWADDR_S[i*AW +: AW]         = AWADDR_M;
            AWPROT_S[i*3 +: 3]           = AWPROT_M;
            AWVALID_S[i]                 = (aw_hit && (aw_sel == i[SEL_W-1:0])) ? AWVALID_M : 1'b0;

            WDATA_S[i*DW +: DW]          = WDATA_M;
            WSTRB_S[i*(DW/8) +: (DW/8)]  = WSTRB_M;
            WVALID_S[i]                  = (aw_hit && (aw_sel == i[SEL_W-1:0])) ? WVALID_M : 1'b0;

            BREADY_S[i]                  = BVALID_S[i] ? BREADY_M : 1'b0;

            ARADDR_S[i*AW +: AW]         = ARADDR_M;
            ARPROT_S[i*3 +: 3]           = ARPROT_M;
            ARVALID_S[i]                 = (ar_hit && (ar_sel == i[SEL_W-1:0])) ? ARVALID_M : 1'b0;

            RREADY_S[i]                  = (ar_hit && (ar_sel == i[SEL_W-1:0])) ? RREADY_M : 1'b0;
        end
    end

    // Response path muxed back from the decoded slave's slice.
    logic          awready_sel, wready_sel, bvalid_sel;
    logic [1:0]    bresp_sel;
    logic          arready_sel, rvalid_sel;
    logic [1:0]    rresp_sel;
    logic [DW-1:0] rdata_sel;

    always_comb begin
        awready_sel = aw_hit ? AWREADY_S[aw_sel]                 : 1'b0;
        wready_sel  = aw_hit ? WREADY_S[aw_sel]                  : 1'b0;
        bvalid_sel  = aw_hit ? BVALID_S[aw_sel]                  : 1'b0;
        bresp_sel   = aw_hit ? BRESP_S[aw_sel*2 +: 2]             : OKAY;

        arready_sel = ar_hit ? ARREADY_S[ar_sel]                 : 1'b0;
        rvalid_sel  = ar_hit ? RVALID_S[ar_sel]                  : 1'b0;
        rresp_sel   = ar_hit ? RRESP_S[ar_sel*2 +: 2]             : OKAY;
        rdata_sel   = ar_hit ? RDATA_S[ar_sel*DW +: DW]           : '0;
    end

    // ------------------------------------------------------------
    // Decode-error responder: fabricates a well-formed handshake
    // (sink the request, return DECERR) when an address matches no
    // window. Gated by !aw_hit / !ar_hit so it never runs alongside
    // a real slave's own handshake.
    // ------------------------------------------------------------
    logic decerr_aw_seen, decerr_w_seen, decerr_bvalid_q;
    logic decerr_ar_seen, decerr_rvalid_q;

    wire decerr_awready = !decerr_aw_seen;
    wire decerr_wready  = !decerr_w_seen;
    wire decerr_write_fire = (decerr_aw_seen || (AWVALID_M && decerr_awready)) &&
                             (decerr_w_seen  || (WVALID_M  && decerr_wready))  &&
                             !decerr_bvalid_q;
    wire decerr_arready = 1'b1;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            decerr_aw_seen  <= 1'b0;
            decerr_w_seen   <= 1'b0;
            decerr_bvalid_q <= 1'b0;
            decerr_ar_seen  <= 1'b0;
            decerr_rvalid_q <= 1'b0;
        end else begin
            if (!aw_hit && AWVALID_M && decerr_awready) decerr_aw_seen <= 1'b1;
            if (!aw_hit && WVALID_M  && decerr_wready)  decerr_w_seen  <= 1'b1;
            if (!aw_hit && decerr_write_fire)           decerr_bvalid_q <= 1'b1;
            if (!aw_hit && decerr_bvalid_q && BREADY_M) begin
                decerr_bvalid_q <= 1'b0;
                decerr_aw_seen  <= 1'b0;
                decerr_w_seen   <= 1'b0;
            end

            if (!ar_hit && ARVALID_M && decerr_arready && !decerr_ar_seen) decerr_ar_seen <= 1'b1;
            if (!ar_hit && decerr_ar_seen && !decerr_rvalid_q)             decerr_rvalid_q <= 1'b1;
            if (!ar_hit && decerr_rvalid_q && RREADY_M) begin
                decerr_rvalid_q <= 1'b0;
                decerr_ar_seen  <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Final mux to the master
    // ------------------------------------------------------------
    assign AWREADY_M = aw_hit ? awready_sel : decerr_awready;
    assign WREADY_M  = aw_hit ? wready_sel  : decerr_wready;
    assign BVALID_M  = aw_hit ? bvalid_sel  : decerr_bvalid_q;
    assign BRESP_M   = aw_hit ? bresp_sel   : DECERR;

    assign ARREADY_M = ar_hit ? arready_sel : decerr_arready;
    assign RVALID_M  = ar_hit ? rvalid_sel  : decerr_rvalid_q;
    assign RRESP_M   = ar_hit ? rresp_sel   : DECERR;
    assign RDATA_M   = ar_hit ? rdata_sel   : '0;

endmodule

