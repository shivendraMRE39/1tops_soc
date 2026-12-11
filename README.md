# 1-TOPS RISC-V SoC ASIC Design & Verification Package

![RISC-V](https://img.shields.io/badge/ISA-RISC--V%20RV32I-blue.svg)
![RTL Language](https://img.shields.io/badge/RTL-SystemVerilog%20%7C%20Verilog-green.svg)
![Synthesis](https://img.shields.io/badge/Synthesis-Vivado%20PASSED%20(0%20Errors)-brightgreen.svg)
![Verification](https://img.shields.io/badge/Verification-20%2F20%20Suites%20PASSED%20(100%25)-success.svg)
![Bus Protocols](https://img.shields.io/badge/Bus-AXI4--Lite%20%2B%20APB-orange.svg)

A complete, production-grade, synthesizable SystemVerilog/Verilog implementation of a **32-bit RISC-V Multi-Sensor System-on-Chip (SoC)**. The architecture features a 5-stage pipelined RV32I core, full hazard handling (RAW forwarding, load-use interlocks, branch flushes), an **AMBA AXI4-Lite crossbar interconnect**, a compliant **AXI-to-APB bridge**, APB peripheral controllers (UART, GPIO, SPI Master), and hardware timers/interrupt controllers.

Targeted for physical design ASIC flows (e.g., TSMC / SCL 180nm) and FPGA prototyping in Xilinx Vivado.

---

## Key Architectural Features

### 1. 5-Stage RV32I Pipelined Processor Core
- **Pipeline Stages**: Instruction Fetch (`IF`), Instruction Decode (`ID`), Execute (`EX`), Memory Access (`MEM`), and Write-Back (`WB`).
- **Full Hazard Detection & Forwarding Unit**:
  - **EX-to-EX Forwarding**: Resolves back-to-back ALU RAW dependencies without stalling.
  - **MEM-to-EX Forwarding**: Resolves ALU dependencies from previous memory/ALU instructions.
  - **Load-Use Hardware Interlock**: Dynamically injects a 1-cycle bubble stall when an instruction consumes data directly following a load (`LW`, `LH`, `LB`).
  - **Control Hazard Redirection**: Automated single-cycle pipeline flush on taken branches (`BEQ`, `BNE`, `BLT`, `BGE`, `BLTU`, `BGEU`) and unconditional jumps (`JAL`, `JALR`).

### 2. Dual-Port Memory Architecture
- **Instruction Memory (SRAM)**: 16 KB dual-port RAM macro supporting direct PC fetching and autonomous SPI boot loading.
- **Data Memory (SRAM)**: 16 KB dual-port RAM macro with individual byte-enable lane control (`sw`, `sh`, `sb`, `lw`, `lh`, `lhu`, `lb`, `lbu`).

### 3. AMBA AXI4-Lite & APB Subsystem
- **Master**: RISC-V CPU Memory Interface acts as an AXI4-Lite master for all memory-mapped peripherals.
- **AXI4-Lite Interconnect**: 1-to-3 crossbar router decoding addresses with zero collision:
  - **Slave 0** (`0x1000_0000 – 0x1000_FFFF`): Routed to the high-efficiency **AXI2APB Bridge**.
  - **Slave 1** (`0xE000_0000 – 0xE000_FFFF`): Sensor Registers / Accelerator Interface.
  - **Slave 2** (`0xF000_0000 – 0xF000_FFFF`): Platform-Level Interrupt Controller (PLIC).
- **AXI2APB Bridge**: Converts AXI4-Lite read/write transactions into AMBA APB3 transfers (`PSEL`, `PENABLE`, `PWRITE`, `PADDR`, `PWDATA`, `PRDATA`, `PREADY`).
- **APB Peripherals**:
  - **APB UART**: Configurable baud-rate transmitter/receiver (115200 baud).
  - **APB GPIO**: General-purpose bidirectional I/O with maskable bit writes.
  - **APB SPI Master & Boot FSM**: Autonomous bootloader loading firmware from external SPI Flash into Instruction SRAM upon reset.
  - **Timer & CLINT**: Real-time cycle/timer counter and software interrupt generator.

---

## SoC System Architecture & Data Flow

```
+-----------------------------------------------------------------------------------------+
|                                    RISC-V SoC TOP                                       |
|                                                                                         |
|  +--------------------+        +---------------------+        +----------------------+  |
|  |   RV32I 5-Stage    | <----> |  Memory Interface   | <----> | Instruction / Data   |  |
|  |   Processor Core   |        |  Address Decoder    |        | Dual-Port SRAMs      |  |
|  +--------------------+        +---------------------+        +----------------------+  |
|                                           |                                             |
|                                           | (AXI4-Lite Master)                          |
|                                           v                                             |
|                        +-------------------------------------+                          |
|                        |       AXI4-Lite Interconnect        |                          |
|                        +-------------------------------------+                          |
|                                   |             |          |                            |
|             (0x1000_0000 Range)   |             |          | (0xF000_0000 Range)        |
|                                   v             |          v                            |
|                        +--------------------+   |   +--------------------+              |
|                        |  AXI2APB Bridge    |   |   |     AXI PLIC       |              |
|                        +--------------------+   |   +--------------------+              |
|                                   |             v                                       |
|                                   |     +--------------------+                          |
|                             (APB) |     |  Sensor Registers  |                          |
|                                   |     +--------------------+                          |
|                                   v                                                     |
|                        +-------------------------------------+                          |
|                        |            APB Subsystem            |                          |
|                        |  +---------+ +---------+ +-------+  |                          |
|                        |  |  UART   | |  GPIO   | |  SPI  |  |                          |
|                        |  +---------+ +---------+ +-------+  |                          |
|                        +-------------------------------------+                          |
+-----------------------------------------------------------------------------------------+
```

---

## SoC Memory Map

| Base Address Range         | Size    | Bus / Master Interface | Target Module / Peripheral Functionality |
|:---------------------------|:--------|:-----------------------|:-----------------------------------------|
| `0x0000_0000 – 0x0000_3FFF`| 16 KB   | Direct CPU Tightly-Coupled | Instruction Memory (Dual-Port SRAM)    |
| `0x0000_4000 – 0x0000_7FFF`| 16 KB   | Direct CPU Tightly-Coupled | Data Memory (Dual-Port SRAM)           |
| `0x1000_0000 – 0x1000_0FFF`| 4 KB    | AXI4-Lite -> APB Bridge| APB UART Controller (`THR`, `RBR`, `LSR`)|
| `0x1000_1000 – 0x1000_1FFF`| 4 KB    | AXI4-Lite -> APB Bridge| APB GPIO Controller                     |
| `0x1000_2000 – 0x1000_2FFF`| 4 KB    | AXI4-Lite -> APB Bridge| APB SPI Master Controller               |
| `0x1000_3000 – 0x1000_3FFF`| 4 KB    | AXI4-Lite -> APB Bridge| APB Timer / CLINT Subsystem             |
| `0xE000_0000 – 0xE000_0FFF`| 4 KB    | AXI4-Lite Slave 1      | Multi-Sensor Register File Interface    |
| `0xF000_0000 – 0xF000_0FFF`| 4 KB    | AXI4-Lite Slave 2      | Platform-Level Interrupt Controller (PLIC)|

---

## Verification & Simulation Results

The SoC has been comprehensively tested against an exhaustive bare-metal assembly verification suite (`testbench/firmware_rv32i_exhaustive.s`) covering all RV32I instructions, corner-case hazard interactions, and bus bridge transactions.

### Architectural Verification Scorecard (Vivado XSim / VCS)
```
========================================================================================================
                                   1-TOPS RISC-V SoC VERIFICATION SCORECARD                             
========================================================================================================
| ID | Status | Latency  | Hazard / Architectural Feature Covered | Test Name / Verification Scope        |
+----+--------+----------+----------------------------------------+---------------------------------------+
|  1 |   PASS |    7 cyc |                                   None |             ADDI (Immediate Addition) |
|  2 |   PASS |   11 cyc |                                   None | SLTI & SLTIU (Set Less Than Imm S/U)  |
|  3 |   PASS |   10 cyc |                                   None | ANDI, ORI, XORI (Bitwise Imm Ops)     |
|  4 |   PASS |   12 cyc |                                   None | SLLI, SRLI, SRAI (Shift Operations)   |
|  5 |   PASS |    4 cyc |                                   None |            LUI (Load Upper Immediate) |
|  6 |   PASS |    7 cyc |                                   None |     AUIPC (Add Upper Immediate to PC) |
|  7 |   PASS |    9 cyc |                         RAW Forwarding | ADD & SUB (Reg-Reg Arithmetic)        |
|  8 |   PASS |   12 cyc |                         RAW Forwarding |       SLL, SRL, SRA (Register Shifts) |
|  9 |   PASS |    8 cyc |                         RAW Forwarding | SLT & SLTU (Register Compare Signed/U)|
| 10 |   PASS |   12 cyc |                         RAW Forwarding | XOR, OR, AND (Register Bitwise Logic) |
| 11 |   PASS |    7 cyc |                   Load/Store Alignment | SW & LW (Data SRAM Word Store & Load) |
| 12 |   PASS |   12 cyc |                    Byte Enable Masking |   SH, LH, LHU (Halfword Store & Load) |
| 13 |   PASS |    9 cyc |                    Byte Lane Alignment |       SB, LB, LBU (Byte Store & Load) |
| 14 |   PASS |   10 cyc |                   Control Hazard Flush | BEQ & BNE (Branch Equality Comparison)|
| 15 |   PASS |    9 cyc |                   Control Hazard Flush |  BLT & BGE (Branch Signed Comparison) |
| 16 |   PASS |    9 cyc |                   Control Hazard Flush | BLTU & BGEU (Branch Unsigned Compare) |
| 17 |   PASS |   12 cyc |                 Pipeline Jump Redirect | JAL & JALR (Function Linkage & Return)|
| 18 |   PASS |    6 cyc |                Back-to-Back EX Forward |          EX-to-EX RAW Data Forwarding |
| 19 |   PASS |    6 cyc |                   1-Bubble MEM Forward |         MEM-to-EX RAW Data Forwarding |
| 20 |   PASS |    8 cyc |               Hardware Interlock Stall | Load-Use Hazard & Pipeline Stall      |
+----+--------+----------+----------------------------------------+---------------------------------------+

========================================================================================================
                                   PIPELINE & INTERCONNECT METRICS SUMMARY                               
========================================================================================================
  Total Simulation Cycles Executed   : 227 cycles
  EX-to-EX RAW Forwarding Events     : 65 events
  MEM-to-EX RAW Forwarding Events    : 38 events
  Load-Use Hazard Stall Bubbles      : 2 bubbles inserted
  AXI/APB Bus Bridge Wait-States     : 11 cycles stalled
  Branch/Jump Pipeline Flushes       : 10 flushes taken
  AXI4-Lite & APB Bridge Test Status : PASSED (GPIO Status LEDs = 0x1)
  UART Telemetry Emitted by Core     : "PASS"
--------------------------------------------------------------------------------------------------------
  FINAL RESULT                       : 20 / 20 TEST SUITES PASSED (100.0%)
========================================================================================================
```

### Vivado RTL Synthesis Summary
- **Tool**: AMD Xilinx Vivado `synth_design`
- **Elapsed Time**: 40 seconds (CPU 50s)
- **Status**: **Synthesized with 0 Errors**
- **Architecture**: Pure RTL (Padless core wrapper `soc_chip_wrapper.v` for seamless ASIC/FPGA portability).

---

## Directory Structure

```
├── rtl/                                # Synthesizable RTL source files
│   ├── Adder.sv                        # ALU 32-bit Adder
│   ├── ALU.sv                          # Arithmetic Logic Unit
│   ├── ALU_Decoder.sv                  # ALU operation decoder
│   ├── apb_gpio.sv                     # APB General Purpose I/O controller
│   ├── apb_spi_master.sv               # APB SPI Master peripheral
│   ├── apb_top.v                       # APB Subsystem top wrapper
│   ├── apb_uart.sv                     # APB UART transmitter & receiver
│   ├── axi2apb_bridge.sv               # AMBA AXI4-Lite to APB protocol bridge
│   ├── axi4lite_interconnect.sv        # 1-to-3 AXI4-Lite crossbar router
│   ├── axi4lite_master.sv              # AXI4-Lite master interface adapter
│   ├── axi4lite_plic.sv                # AXI-mapped Platform Level Interrupt Controller
│   ├── axi4lite_sensor_regs.sv         # Sensor register file
│   ├── axi4lite_slave.sv               # Generic AXI4-Lite slave interface
│   ├── axi4lite_top.sv                 # AXI4-Lite subsystem top wrapper
│   ├── branch_unit.sv                  # Branch target calculation & condition evaluation
│   ├── clint.sv                        # Core Local Interruptor (CLINT/Timer)
│   ├── control_unit_top.sv             # Main pipeline decoder and control logic
│   ├── CSR_Register_File.sv            # RISC-V Control and Status Registers
│   ├── data_memory.sv                  # 16 KB Data Dual-Port SRAM
│   ├── data_mem_stage.sv               # Memory access pipeline stage logic
│   ├── decode_stage.sv                 # Instruction decode pipeline stage
│   ├── Execute_stage.sv                # Execution stage ALU and operand muxing
│   ├── hazard_unit.sv                  # Forwarding, stall, and flush control unit
│   ├── IF.sv                           # Instruction fetch stage
│   ├── inst_memory.sv                  # 16 KB Instruction Dual-Port SRAM
│   ├── lsu.sv                          # Load/Store Unit with byte-enable masking
│   ├── main_decoder.sv                 # Instruction opcode decoder
│   ├── memory_interface.sv             # Tightly-coupled memory & AXI bus router
│   ├── pipline_top.sv                  # RV32I 5-stage CPU core pipeline top
│   ├── plic.sv                         # Interrupt priority arbitration engine
│   ├── registerfile.sv                 # 32x32-bit 3-port Register File (x0-x31)
│   ├── reset_sync.sv                   # 2-stage metastability reset synchronizer
│   ├── soc_chip_wrapper.v              # Padless top-level SoC wrapper
│   ├── soc_core.v                      # SoC core integration
│   ├── spi_boot_fsm.sv                 # Autonomous SPI Flash boot FSM
│   └── timmer.sv                       # System real-time timer
├── testbench/                          # Verification environment
│   ├── firmware_rv32i_exhaustive.s     # Bare-metal RV32I verification assembly test
│   ├── firmware.hex                    # Compiled 32-bit hex firmware image
│   ├── tb_soc_scorecard.sv             # Comprehensive self-checking testbench with live scorecard
│   ├── spi_flash_model.v               # External SPI Flash VIP model
│   ├── spi_sensor_model.v              # External SPI Sensor VIP model
│   └── sim_files.f                     # Simulation file manifest
├── .gitignore                          # Clean repository ignore filters
└── README.md                           # Project technical overview
```

---

## How to Simulate & Synthesize

### 1. Vivado GUI / Tcl Batch Simulation
1. Launch Vivado:
   ```bash
   vivado -mode gui
   ```
2. In the Vivado Tcl Console, add design and simulation files:
   ```tcl
   # Read RTL sources
   add_files [glob rtl/*.v rtl/*.sv]
   # Read Testbench sources
   add_files -fileset sim_1 [glob testbench/*.v testbench/*.sv]
   set_property top tb_soc_scorecard [get_filesets sim_1]
   ```
3. Run simulation:
   ```tcl
   launch_simulation
   run all
   ```
4. Observe the self-checking scorecard and UART telemetry printout in the console.

### 2. Vivado RTL Synthesis
```tcl
synth_design -top soc_chip_wrapper -part xc7a100tcsg324-1
```

---

## Author & Contact
- **Author**: Jonu Yadav
- **GitHub**: [@jonuyadav902-gif](https://github.com/jonuyadav902-gif)
- **Target Domain**: VLSI Design, ASIC Physical Design, Computer Architecture, Embedded RISC-V Systems
