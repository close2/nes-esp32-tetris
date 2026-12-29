; Copyright 2026 Christian Loitsch
; SPDX-License-Identifier: Apache-2.0
;
; A stand-in for a game in the tests of the loader.  It does what a game does
; that matters for a take-over: it runs with NMI on, uses the stack, writes
; mapper registers, and has code in three areas of the address space.
; The area "HIGH" ends at the vectors, where slot 0 has its 20 bytes of code.
;
;   $10      counts pictures (NMI)
;   $11      counts rounds of the main loop
;   $12      if not 0, the main loop also calls the code in "HIGH"
;   $0300    $C3 once the game has started
;   $0310-3  the first four bytes of its character data

.setcpu "6502"
.segment "LOW"
reset:
    sei
    cld
    ldx #$FF
    txs
    lda #0
    sta $2000
    sta $2001
    bit $2002
@v1:
    bit $2002
    bpl @v1
@v2:
    bit $2002
    bpl @v2
    lda #0
    jsr chr0
    lda #$00
    sta $2006
    sta $2006
    lda $2007
    ldx #0
@chr:
    lda $2007
    sta $0310,x
    inx
    cpx #4
    bne @chr
    lda #$C3
    sta $0300
    lda #$80
    sta $2000
main:
    inc $11
    jsr middle
    lda $12
    beq @low
    jsr high
@low:
    lda $11
    and #$1F
    bne main
    lda $11
    lsr a
    lsr a
    lsr a
    lsr a
    lsr a
    jsr chr0
    jmp main

; Writes A to the mapper's first character bank register.
chr0:
    pha
    lda #$80
    sta $8000
    pla
    ldx #5
@bit:
    sta $A000
    lsr a
    dex
    bne @bit
    rts

.segment "MID"
middle:
    pha
    txa
    pha
    ldx #40
@loop:
    inc $0320,x
    dec $20
    dex
    bne @loop
    pla
    tax
    pla
    rts

nmi:
    pha
    inc $10
    jsr middle
    pla
    rti

.segment "HIGH"
high:
    ldy #60
@loop:
    lda $0320,y
    eor #$5A
    sta $0360,y
    asl a
    adc $0321,y
    sta $0361,y
    lda $0322,y
    and #$3C
    ora $0320,y
    sta $0362,y
    inc $FF00           ; what Tetris does to reset its mapper
    dey
    bne @loop
    lda $20
    eor $21
    sta $22
    rts

.segment "VECTORS"
    .word nmi, reset, reset
