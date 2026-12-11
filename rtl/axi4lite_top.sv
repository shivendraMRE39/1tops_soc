`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axi4lite_top
// Description: Unified AXI4-Lite Subsystem containing Master, Interconnect,
//              and three slaves:
//                Slave 0 (0x0000_1000 - 0x0000_1FFF): AXI-to-APB Bridge (axi2apb_bridge)
//                Slave 1 (0x0000_E000 - 0x0000_EFFF): Register File (axi4lite_slave)
//                Slave 2 (0x0000_F000 - 0x0000_FFFF): PLIC (axi4lite_plic)
//
// Complies strictly with 1-TOPS RISC-V SoC Checklist Item 3.11 & 6.6.
//////////////////////////////////////////////////////////////////////////////////

module axi4lite_top #(
    parameter AW      = 32,
    parameter DW      = 32,
    parameter N_REGS  = 4,
    parameter NUM_SRC = 8,     // PLIC interrupt-source count
    parameter PRIO_W  = 3
)(
    input  logic            ACLK,
    input  logic            ARESETn,

    // =========================================================================
    // Core CPU Memory Interface (Single AXI Master Request Channel)
    // =========================================================================
    input  logic            w_en,
    input  logic            r_en,
    input  logic [AW-1:0]   addr,
    input  logic [DW-1:0]   wdata,
    input  logic [DW/8-1:0] wstrb,
    output logic [DW-1:0]   rdata,
    output logic            done,
    output logic            err,
    output logic            Stall,
    output logic [DW-1:0]   reg_out [0:N_REGS-1],

    // =========================================================================
    // PLIC Interrupt Inputs / Outputs
    // =========================================================================
    input  logic [NUM_SRC-1:0] sensor_irq,
    output logic               meip,

    // =========================================================================
    // Downstream APB Master Interface (Fed from axi2apb_bridge to apb_top)
    // =========================================================================
    output logic [11:0]        apb_paddr,
    output logic [DW-1:0]      apb_pwdata,
    output logic               apb_pwrite,
    output logic               apb_psel,
    output logic               apb_penable,
    output logic [DW/8-1:0]    apb_pstrb,
    input  logic [DW-1:0]      apb_prdata,
    input  logic               apb_pready,
    input  logic               apb_pslverr
);

    localparam int NUM_SLAVES = 3;

    // Master-side AXI4-Lite wires
    logic [AW-1:0]    AWADDR;
    logic [2:0]       AWPROT;
    logic             AWVALID;
    logic             AWREADY;
    logic [DW-1:0]    WDATA;
    logic [DW/8-1:0]  WSTRB;
    logic             WVALID;
    logic             WREADY;
    logic [1:0]       BRESP;
    logic             BVALID;
    logic             BREADY;
    logic [AW-1:0]    ARADDR;
    logic [2:0]       ARPROT;
    logic             ARVALID;
    logic             ARREADY;
    logic [DW-1:0]    RDATA;
    logic [1:0]       RRESP;
    logic             RVALID;
    logic             RREADY;

    // Slave-side flattened AXI4-Lite wires (3 Slaves)
    logic [NUM_SLAVES*AW-1:0]      AWADDR_S;
    logic [NUM_SLAVES*3-1:0]       AWPROT_S;
    logic [NUM_SLAVES-1:0]         AWVALID_S;
    logic [NUM_SLAVES-1:0]         AWREADY_S;
    logic [NUM_SLAVES*DW-1:0]      WDATA_S;
    logic [NUM_SLAVES*(DW/8)-1:0]  WSTRB_S;
    logic [NUM_SLAVES-1:0]         WVALID_S;
    logic [NUM_SLAVES-1:0]         WREADY_S;
    logic [NUM_SLAVES*2-1:0]       BRESP_S;
    logic [NUM_SLAVES-1:0]         BVALID_S;
    logic [NUM_SLAVES-1:0]         BREADY_S;
    logic [NUM_SLAVES*AW-1:0]      ARADDR_S;
    logic [NUM_SLAVES*3-1:0]       ARPROT_S;
    logic [NUM_SLAVES-1:0]         ARVALID_S;
    logic [NUM_SLAVES-1:0]         ARREADY_S;
    logic [NUM_SLAVES*DW-1:0]      RDATA_S;
    logic [NUM_SLAVES*2-1:0]       RRESP_S;
    logic [NUM_SLAVES-1:0]         RVALID_S;
    logic [NUM_SLAVES-1:0]         RREADY_S;

    // ------------------------------------------------------------
    // 1. AXI4-Lite Master Adapter (CPU interface -> AXI4-Lite protocol)
    // ------------------------------------------------------------
    axi4lite_master #(.AW(AW), .DW(DW)) u_master (
        .ACLK    (ACLK),
        .ARESETn (ARESETn),
        .w_en    (w_en),
        .r_en    (r_en),
        .addr    (addr),
        .wdata   (wdata),
        .wstrb   (wstrb),
        .rdata   (rdata),
        .done    (done),
        .Stall   (Stall),
        .err     (err),
        .AWADDR  (AWADDR),
        .AWPROT  (AWPROT),
        .AWVALID (AWVALID),
        .AWREADY (AWREADY),
        .WDATA   (WDATA),
        .WSTRB   (WSTRB),
        .WVALID  (WVALID),
        .WREADY  (WREADY),
        .BRESP   (BRESP),
        .BVALID  (BVALID),
        .BREADY  (BREADY),
        .ARADDR  (ARADDR),
        .ARPROT  (ARPROT),
        .ARVALID (ARVALID),
        .ARREADY (ARREADY),
        .RDATA   (RDATA),
        .RRESP   (RRESP),
        .RVALID  (RVALID),
        .RREADY  (RREADY)
    );

    // ------------------------------------------------------------
    // 2. AXI4-Lite Crossbar Interconnect (1 Master to 3 Slaves)
    // ------------------------------------------------------------
    axi4lite_interconnect #(
        .AW         (AW),
        .DW         (DW),
        .NUM_SLAVES (NUM_SLAVES),
        .BASE_ADDR  ('{32'h0000_1000, 32'h0000_E000, 32'h0000_F000}),
        .ADDR_SIZE  ('{32'h0000_1000, 32'h0000_1000, 32'h0000_1000})
    ) u_interconnect (
        .ACLK      (ACLK),
        .ARESETn   (ARESETn),

        // Master Side
        .AWADDR_M  (AWADDR),
        .AWPROT_M  (AWPROT),
        .AWVALID_M (AWVALID),
        .AWREADY_M (AWREADY),
        .WDATA_M   (WDATA),
        .WSTRB_M   (WSTRB),
        .WVALID_M  (WVALID),
        .WREADY_M  (WREADY),
        .BRESP_M   (BRESP),
        .BVALID_M  (BVALID),
        .BREADY_M  (BREADY),
        .ARADDR_M  (ARADDR),
        .ARPROT_M  (ARPROT),
        .ARVALID_M (ARVALID),
        .ARREADY_M (ARREADY),
        .RDATA_M   (RDATA),
        .RRESP_M   (RRESP),
        .RVALID_M  (RVALID),
        .RREADY_M  (RREADY),

        // Slaves Side
        .AWADDR_S  (AWADDR_S),
        .AWPROT_S  (AWPROT_S),
        .AWVALID_S (AWVALID_S),
        .AWREADY_S (AWREADY_S),
        .WDATA_S   (WDATA_S),
        .WSTRB_S   (WSTRB_S),
        .WVALID_S  (WVALID_S),
        .WREADY_S  (WREADY_S),
        .BRESP_S   (BRESP_S),
        .BVALID_S  (BVALID_S),
        .BREADY_S  (BREADY_S),
        .ARADDR_S  (ARADDR_S),
        .ARPROT_S  (ARPROT_S),
        .ARVALID_S (ARVALID_S),
        .ARREADY_S (ARREADY_S),
        .RDATA_S   (RDATA_S),
        .RRESP_S   (RRESP_S),
        .RVALID_S  (RVALID_S),
        .RREADY_S  (RREADY_S)
    );

    // ------------------------------------------------------------
    // Slave 0: AXI4-Lite to APB Bridge (Base: 0x0000_1000)
    // Bridges to: GPIO (0x1100), Timer (0x1200), UART0 (0x1300), SPI (0x1400)
    // ------------------------------------------------------------
    axi2apb_bridge #(
        .AW             (AW),
        .DW             (DW),
        .APB_ADDR_WIDTH (12)
    ) u_axi2apb_bridge (
        .ACLK    (ACLK),
        .ARESETn (ARESETn),

        // AXI4-Lite Slave Port (Slice 0)
        .AWADDR  (AWADDR_S[0*AW +: AW]),
        .AWPROT  (AWPROT_S[0*3 +: 3]),
        .AWVALID (AWVALID_S[0]),
        .AWREADY (AWREADY_S[0]),

        .WDATA   (WDATA_S[0*DW +: DW]),
        .WSTRB   (WSTRB_S[0*(DW/8) +: (DW/8)]),
        .WVALID  (WVALID_S[0]),
        .WREADY  (WREADY_S[0]),

        .BRESP   (BRESP_S[0*2 +: 2]),
        .BVALID  (BVALID_S[0]),
        .BREADY  (BREADY_S[0]),

        .ARADDR  (ARADDR_S[0*AW +: AW]),
        .ARPROT  (ARPROT_S[0*3 +: 3]),
        .ARVALID (ARVALID_S[0]),
        .ARREADY (ARREADY_S[0]),

        .RDATA   (RDATA_S[0*DW +: DW]),
        .RRESP   (RRESP_S[0*2 +: 2]),
        .RVALID  (RVALID_S[0]),
        .RREADY  (RREADY_S[0]),

        // Downstream APB Master Port
        .PADDR   (apb_paddr),
        .PWDATA  (apb_pwdata),
        .PWRITE  (apb_pwrite),
        .PSEL    (apb_psel),
        .PENABLE (apb_penable),
        .PSTRB   (apb_pstrb),
        .PPROT   (),
        .PRDATA  (apb_prdata),
        .PREADY  (apb_pready),
        .PSLVERR (apb_pslverr)
    );

    // ------------------------------------------------------------
    // Slave 1: Register File (Base: 0x0000_E000)
    // ------------------------------------------------------------
    axi4lite_slave #(
        .AW     (AW),
        .DW     (DW),
        .N_REGS (N_REGS),
        .BASE   (32'h0000_E000)
    ) u_regfile (
        .ACLK    (ACLK),
        .ARESETn (ARESETn),

        .AWADDR  (AWADDR_S[1*AW +: AW]),
        .AWPROT  (AWPROT_S[1*3 +: 3]),
        .AWVALID (AWVALID_S[1]),
        .AWREADY (AWREADY_S[1]),

        .WDATA   (WDATA_S[1*DW +: DW]),
        .WSTRB   (WSTRB_S[1*(DW/8) +: (DW/8)]),
        .WVALID  (WVALID_S[1]),
        .WREADY  (WREADY_S[1]),

        .BRESP   (BRESP_S[1*2 +: 2]),
        .BVALID  (BVALID_S[1]),
        .BREADY  (BREADY_S[1]),

        .ARADDR  (ARADDR_S[1*AW +: AW]),
        .ARPROT  (ARPROT_S[1*3 +: 3]),
        .ARVALID (ARVALID_S[1]),
        .ARREADY (ARREADY_S[1]),

        .RDATA   (RDATA_S[1*DW +: DW]),
        .RRESP   (RRESP_S[1*2 +: 2]),
        .RVALID  (RVALID_S[1]),
        .RREADY  (RREADY_S[1]),
        .reg_out (reg_out)
    );

    // ------------------------------------------------------------
    // Slave 2: PLIC Interrupt Controller (Base: 0x0000_F000)
    // ------------------------------------------------------------
    axi4lite_plic #(
        .AW      (AW),
        .DW      (DW),
        .NUM_SRC (NUM_SRC),
        .PRIO_W  (PRIO_W)
    ) u_plic (
        .ACLK      (ACLK),
        .ARESETn   (ARESETn),

        .AWADDR    (AWADDR_S[2*AW +: AW]),
        .AWPROT    (AWPROT_S[2*3 +: 3]),
        .AWVALID   (AWVALID_S[2]),
        .AWREADY   (AWREADY_S[2]),

        .WDATA     (WDATA_S[2*DW +: DW]),
        .WSTRB     (WSTRB_S[2*(DW/8) +: (DW/8)]),
        .WVALID    (WVALID_S[2]),
        .WREADY    (WREADY_S[2]),

        .BRESP     (BRESP_S[2*2 +: 2]),
        .BVALID    (BVALID_S[2]),
        .BREADY    (BREADY_S[2]),

        .ARADDR    (ARADDR_S[2*AW +: AW]),
        .ARPROT    (ARPROT_S[2*3 +: 3]),
        .ARVALID   (ARVALID_S[2]),
        .ARREADY   (ARREADY_S[2]),

        .RDATA     (RDATA_S[2*DW +: DW]),
        .RRESP     (RRESP_S[2*2 +: 2]),
        .RVALID    (RVALID_S[2]),
        .RREADY    (RREADY_S[2]),

        .irq_src_i (sensor_irq),
        .eip_o     (meip)
    );

endmodule

