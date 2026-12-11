`timescale 1ns / 1ps
// ============================================================
// AXI4-Lite Sensor Register File - read-only, one 32-bit register
// per sensor, mirroring whatever value soc_top presents on
// sensor_data_flat. This is what lets firmware actually READ a
// sensor's value after PLIC tells it something's wrong -- PLIC only
// carries a level bit + claimed ID, never the data itself.
//
// Register map (byte offset = ARADDR, word-indexed):
//   0x00 : sensor 0 value      0x04 : sensor 1 value  ... etc.
// Writes are accepted (handshake completes, BRESP=OKAY) but no-op --
// these are hardware-driven inputs, not softwareprogrammable.
// ============================================================

module axi4lite_sensor_regs #(
    parameter AW          = 32,
    parameter DW          = 32,
    parameter NUM_SENSORS = 8
)(
    input  logic             ACLK,
    input  logic             ARESETn,

    input  logic [AW-1:0]    AWADDR,
    input  logic [2:0]       AWPROT,
    input  logic             AWVALID,
    output logic             AWREADY,

    input  logic [DW-1:0]    WDATA,
    input  logic [DW/8-1:0]  WSTRB,
    input  logic             WVALID,
    output logic             WREADY,

    output logic [1:0]       BRESP,
    output logic             BVALID,
    input  logic             BREADY,

    input  logic [AW-1:0]    ARADDR,
    input  logic [2:0]       ARPROT,
    input  logic             ARVALID,
    output logic             ARREADY,

    output logic [DW-1:0]    RDATA,
    output logic [1:0]       RRESP,
    output logic             RVALID,
    input  logic             RREADY,

    // Flattened sensor values, word i = sensor_data_flat[i*DW +: DW]
    input  logic [NUM_SENSORS*DW-1:0] sensor_data_flat
);

    localparam logic [1:0] OKAY = 2'b00;
    localparam int IDX_W = (NUM_SENSORS <= 1) ? 1 : $clog2(NUM_SENSORS);

    // ------------------------------------------------------------
    // Write path: accept and discard (registers are read-only)
    // ------------------------------------------------------------
    logic aw_seen, w_seen, bvalid_reg;

    assign AWREADY = !aw_seen;
    assign WREADY  = !w_seen;
    assign BVALID  = bvalid_reg;
    assign BRESP   = OKAY;

    wire write_fire = (aw_seen || (AWVALID && AWREADY)) &&
                       (w_seen  || (WVALID  && WREADY))  &&
                       !bvalid_reg;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            aw_seen    <= 1'b0;
            w_seen     <= 1'b0;
            bvalid_reg <= 1'b0;
        end else begin
            if (AWVALID && AWREADY) aw_seen <= 1'b1;
            if (WVALID  && WREADY)  w_seen  <= 1'b1;
            if (write_fire)         bvalid_reg <= 1'b1;
            if (BVALID && BREADY) begin
                bvalid_reg <= 1'b0;
                aw_seen    <= 1'b0;
                w_seen     <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Read path: same RD_IDLE/RD_RESP FSM shape as the other slaves
    // ------------------------------------------------------------
    typedef enum logic { RD_IDLE, RD_RESP } rd_state_t;
    rd_state_t rd_state, rd_next;

    logic [DW-1:0]   rdata_reg;
    logic [IDX_W-1:0] rd_idx;

    assign rd_idx = ARADDR[IDX_W+1:2]; // word index into sensor_data_flat

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rd_state  <= RD_IDLE;
            rdata_reg <= '0;
        end else begin
            rd_state <= rd_next;
            if (rd_state == RD_IDLE && ARVALID && ARREADY) begin
                rdata_reg <= sensor_data_flat[rd_idx*DW +: DW];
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

endmodule