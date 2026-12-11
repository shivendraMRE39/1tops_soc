.section .text
.globl _start

# Memory mapped I/O addresses
.equ GPIO_OUT_ADDR, 0x00001100
.equ UART_TX_ADDR,  0x00001300
.equ DMEM_SCRATCH,  0x00000100

_start:
    # -------------------------------------------------------------
    # 0. Initialize Stack and Tracking Registers
    # -------------------------------------------------------------
    li sp, 0x00000800       # Top of 2KB data memory
    li x20, 0               # Total tests passed counter
    li x21, 0               # Current test ID
    li x22, GPIO_OUT_ADDR   # GPIO output register address
    li x23, UART_TX_ADDR    # UART transmit register address
    li x24, DMEM_SCRATCH    # Scratch RAM address

    sw x0, 0(x22)           # Clear GPIO LEDs

    # =============================================================
    # TEST 1: ADDI (Positive and Negative immediate)
    # =============================================================
    li x21, 1
    addi x1, x0, 15
    li x28, 15
    bne x1, x28, test_fail

    addi x3, x1, -5
    li x28, 10
    bne x3, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 2: SLTI & SLTIU (Set Less Than Immediate)
    # =============================================================
    li x21, 2
    addi x1, x0, 10
    slti x4, x1, 20         # 10 < 20 -> 1
    li x28, 1
    bne x4, x28, test_fail

    slti x5, x1, 5          # 10 < 5 -> 0
    bne x5, x0, test_fail

    slti x6, x1, -1         # 10 < -1 (signed) -> 0
    bne x6, x0, test_fail

    sltiu x7, x1, 20        # 10 < 20 (unsigned) -> 1
    bne x7, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 3: ANDI, ORI, XORI
    # =============================================================
    li x21, 3
    addi x1, x0, 15         # 0x0000000F
    andi x4, x1, 10         # 15 & 10 = 10
    li x28, 10
    bne x4, x28, test_fail

    ori x5, x1, 16          # 15 | 16 = 31
    li x28, 31
    bne x5, x28, test_fail

    xori x6, x1, 15         # 15 ^ 15 = 0
    bne x6, x0, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 4: SLLI, SRLI, SRAI (Shift Immediates)
    # =============================================================
    li x21, 4
    addi x1, x0, 15
    slli x4, x1, 4          # 15 << 4 = 240
    li x28, 240
    bne x4, x28, test_fail

    srli x5, x4, 2          # 240 >> 2 = 60
    li x28, 60
    bne x5, x28, test_fail

    addi x6, x0, -16        # 0xFFFFFFF0
    srai x7, x6, 2          # -16 >>> 2 = -4 (0xFFFFFFFC)
    li x28, -4
    bne x7, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 5: LUI (Load Upper Immediate)
    # =============================================================
    li x21, 5
    lui x1, 0x12345
    li x28, 0x12345000
    bne x1, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 6: AUIPC (Add Upper Immediate to PC)
    # =============================================================
    li x21, 6
test6_label:
    auipc x1, 1             # x1 = PC + 0x1000
    la x28, test6_label
    li x3, 0x1000
    add x28, x28, x3
    bne x1, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 7: ADD & SUB (Register-Register)
    # =============================================================
    li x21, 7
    addi x1, x0, 45
    addi x28, x0, 20
    add x3, x1, x28          # 45 + 20 = 65
    li x4, 65
    bne x3, x4, test_fail

    sub x5, x1, x28          # 45 - 20 = 25
    li x4, 25
    bne x5, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 8: SLL, SRL, SRA (Register-Register Shifts)
    # =============================================================
    li x21, 8
    addi x1, x0, 7
    addi x28, x0, 3
    sll x3, x1, x28          # 7 << 3 = 56
    li x4, 56
    bne x3, x4, test_fail

    srl x5, x3, x28          # 56 >> 3 = 7
    bne x5, x1, test_fail

    addi x6, x0, -32
    sra x7, x6, x28          # -32 >>> 3 = -4
    li x4, -4
    bne x7, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 9: SLT & SLTU (Register Comparisons)
    # =============================================================
    li x21, 9
    addi x1, x0, -1         # 0xFFFFFFFF
    addi x28, x0, 1          # 0x00000001
    slt x3, x1, x28          # Signed: -1 < 1 is TRUE (1)
    li x4, 1
    bne x3, x4, test_fail

    sltu x5, x1, x28         # Unsigned: 0xFFFFFFFF < 1 is FALSE (0)
    bne x5, x0, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 10: XOR, OR, AND (Register-Register Logic)
    # =============================================================
    li x21, 10
    addi x1, x0, 0x55
    addi x28, x0, 0x0F
    xor x3, x1, x28          # 0x55 ^ 0x0F = 0x5A
    li x4, 0x5A
    bne x3, x4, test_fail

    or x5, x1, x28           # 0x55 | 0x0F = 0x5F
    li x4, 0x5F
    bne x5, x4, test_fail

    and x6, x1, x28          # 0x55 & 0x0F = 0x05
    li x4, 0x05
    bne x6, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 11: SW & LW (32-bit Word Store & Load)
    # =============================================================
    li x21, 11
    li x1, 0xCAFEBABE
    sw x1, 0(x24)           # Store word to scratch RAM
    lw x28, 0(x24)           # Load word back
    bne x1, x28, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 12: SH, LH, LHU (16-bit Halfword Store & Load)
    # =============================================================
    li x21, 12
    li x1, 0x8ABC           # Bit 15 is 1 (negative if signed)
    sh x1, 4(x24)
    lh x28, 4(x24)           # Signed load -> 0xFFFF8ABC
    li x3, 0xFFFF8ABC
    bne x28, x3, test_fail

    lhu x4, 4(x24)          # Unsigned load -> 0x00008ABC
    li x3, 0x00008ABC
    bne x4, x3, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 13: SB, LB, LBU (8-bit Byte Store & Load)
    # =============================================================
    li x21, 13
    li x1, 0xF5             # Bit 7 is 1 (negative if signed)
    sb x1, 8(x24)
    lb x28, 8(x24)           # Signed load -> 0xFFFFFFF5
    li x3, 0xFFFFFFF5
    bne x28, x3, test_fail

    lbu x4, 8(x24)          # Unsigned load -> 0x000000F5
    li x3, 0x000000F5
    bne x4, x3, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 14: BEQ & BNE (Branch Equal / Not Equal)
    # =============================================================
    li x21, 14
    li x1, 100
    li x28, 100
    li x3, 200
    beq x1, x28, beq_pass    # Must take branch
    j test_fail
beq_pass:
    bne x1, x3, bne_pass    # Must take branch
    j test_fail
bne_pass:
    addi x20, x20, 1

    # =============================================================
    # TEST 15: BLT & BGE (Signed Comparisons)
    # =============================================================
    li x21, 15
    li x1, -50
    li x28, 50
    blt x1, x28, blt_pass    # -50 < 50 is TRUE -> branch taken
    j test_fail
blt_pass:
    bge x28, x1, bge_pass    # 50 >= -50 is TRUE -> branch taken
    j test_fail
bge_pass:
    addi x20, x20, 1

    # =============================================================
    # TEST 16: BLTU & BGEU (Unsigned Comparisons)
    # =============================================================
    li x21, 16
    li x1, 10
    li x28, 0xFFFFFFFF
    bltu x1, x28, bltu_pass  # 10 < 0xFFFFFFFF is TRUE -> branch taken
    j test_fail
bltu_pass:
    bgeu x28, x1, bgeu_pass  # 0xFFFFFFFF >= 10 is TRUE -> branch taken
    j test_fail
bgeu_pass:
    addi x20, x20, 1

    # =============================================================
    # TEST 17: JAL & JALR (Unconditional Jumps and Linkage)
    # =============================================================
    li x21, 17
    jal ra, test_subroutine
jal_ret_point:
    # Subroutine returned here, check return register
    li x1, 0x55AA
    bne a0, x1, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 18: EX-to-EX Data Forwarding
    # =============================================================
    li x21, 18
    addi x1, x0, 10
    addi x28, x1, 20         # Back-to-back dependency (x1 forwarded from EX)
    addi x3, x28, 30         # Back-to-back dependency (x28 forwarded from EX)
    li x4, 60
    bne x3, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 19: MEM-to-EX Data Forwarding
    # =============================================================
    li x21, 19
    addi x1, x0, 100
    nop                     # 1 bubble
    addi x28, x1, 50         # x1 forwarded from MEM stage
    li x4, 150
    bne x28, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # TEST 20: Load-Use Hazard & Pipeline Stall
    # =============================================================
    li x21, 20
    li x1, 77
    sw x1, 12(x24)
    lw x28, 12(x24)          # Load into x28
    addi x3, x28, 33         # Immediate use of x28 (requires hardware stall bubble!)
    li x4, 110
    bne x3, x4, test_fail
    addi x20, x20, 1

    # =============================================================
    # ALL 20 TESTS PASSED! EMIT PASS FLAG & TRANSMIT OVER UART
    # =============================================================
    li x1, 1
    sw x1, 0(x22)           # Write 0x00000001 to GPIO_OUT (PASS FLAG)

    # Transmit "[PASS]" string over UART
    li x1, '[';  sw x1, 0(x23)
    li x1, 'P';  sw x1, 0(x23)
    li x1, 'A';  sw x1, 0(x23)
    li x1, 'S';  sw x1, 0(x23)
    li x1, 'S';  sw x1, 0(x23)
    li x1, ']';  sw x1, 0(x23)
    li x1, '\r'; sw x1, 0(x23)
    li x1, '\n'; sw x1, 0(x23)

pass_loop:
    j pass_loop

test_subroutine:
    li a0, 0x55AA
    jalr x0, 0(ra)          # Jump back to caller via ra

test_fail:
    # On failure, write 0xDEADBEEF to GPIO LEDs and loop forever
    li x1, 0xDEADBEEF
    sw x1, 0(x22)
    # Output 'F' to UART
    li x1, 'F'
    sw x1, 0(x23)
fail_loop:
    j fail_loop
