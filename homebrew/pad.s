# Original PS1 pad, CD-DA, GPU and memory-card exercise.
# Both builds boot at the same address and use the same addresses for state.
.set noreorder
.set noat
.text
.macro bios function
    ori $t0,$zero,0xb0
    jalr $ra,$t0
    ori $t1,$zero,\function
.endm
.macro rect color, xy, size
    li $t2,\color
    sw $t2,0x1810($s0)
    li $t2,\xy
    sw $t2,0x1810($s0)
    li $t2,\size
    sw $t2,0x1810($s0)
.endm
    lui $s0,0x1f80
    lui $s1,0x8003              # pad buffers, then card sector at +0x100
    addiu $sp,$sp,-32
    move $a0,$s1
    li $a1,34
    addiu $a2,$s1,64
    li $a3,34
    bios 0x12
    bios 0x13
    li $a0,1
    bios 0x4a
    bios 0x4b
    bios 0x50
    move $a0,$zero
    li $a1,64                   # each homebrew title has a dedicated scratch card
    addiu $a2,$s1,256
    bios 0x4f
    move $a0,$zero
    bios 0x5d
    li $s2,144
    li $s3,0
    lw $t2,256($s1)
    li $t3,0x5275
    bne $t2,$t3,setup
    nop
    lw $s2,260($s1)
    lw $s3,264($s1)
    nop
    andi $s2,$s2,0xff
    andi $s3,$s3,0x7f
setup:
    li $t2,0x03000000
    sw $t2,0x1814($s0)
    li $t2,0x08000001           # 320 pixel NTSC display
    sw $t2,0x1814($s0)
    li $t2,0x06c60260
    sw $t2,0x1814($s0)
    li $t2,0x07042018
    sw $t2,0x1814($s0)
    sb $zero,0x1800($s0)
    li $t2,2                    # CD-DA Play, BCD track 02
    sb $t2,0x1802($s0)
    li $t2,3
    sb $t2,0x1801($s0)
    li $s4,0xffff
frame:
    lhu $s5,2($s1)
    ori $t3,$zero,0x80          # PS1 active-low left
    and $t2,$s5,$t3
    bne $t2,$zero,right
    nop
    addiu $s2,$s2,-4
right:
    andi $t2,$s5,0x20
    bne $t2,$zero,gas
    nop
    addiu $s2,$s2,4
gas:
    andi $t2,$s5,0x4000         # Cross advances the marker
    bne $t2,$zero,brake
    nop
    addiu $s3,$s3,STEP_SIZE
brake:
    andi $t2,$s5,0x8000
    bne $t2,$zero,render
    nop
    addiu $s3,$s3,-1
render:
    andi $s2,$s2,0xff
    andi $s3,$s3,0x7f
    rect BACKGROUND,0,0x00f00140
    rect 0x025b514a,0x00200020,0x000100100 # horizon
    rect 0x025b514a,0x00ce0020,0x000100100
    .if STYLE == 1
    rect 0x02423730,0x00200050,0x00b00010
    rect 0x02423730,0x002000e0,0x00b00010
    .else
    rect 0x02423730,0x00500020,0x00010100
    rect 0x02423730,0x00800020,0x00010100
    rect 0x02423730,0x00b00020,0x00010100
    .endif
    li $t2,MARKER
    sw $t2,0x1810($s0)
    addiu $t2,$s3,48
    sll $t2,$t2,16
    or $t2,$t2,$s2
    sw $t2,0x1810($s0)
    li $t2,0x000c0010
    sw $t2,0x1810($s0)
    andi $t2,$s5,8              # Start down edge writes one actual card sector
    bne $t2,$zero,present
    nop
    andi $t2,$s4,8
    beq $t2,$zero,present
    nop
    ori $t2,$zero,0x5275
    sw $t2,256($s1)
    sw $s2,260($s1)
    sw $s3,264($s1)
    move $a0,$zero
    li $a1,64
    addiu $a2,$s1,256
    bios 0x4e
    move $a0,$zero
    bios 0x5d
present:
    move $s4,$s5
    li $t2,0x05000000
    sw $t2,0x1814($s0)
    li $t2,32000
delay:
    addiu $t2,$t2,-1
    bne $t2,$zero,delay
    nop
    b frame
    nop
