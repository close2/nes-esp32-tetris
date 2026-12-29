; Copyright 2026 Christian Loitsch
; SPDX-License-Identifier: Apache-2.0
;
; The loader: the program in slots 0 and 1 of the cartridge.
;
; It runs when the console is switched on, and whenever the ESP32 asks the
; mapper to show slot 0 (the take-over).  It then either starts the selected
; game, or takes commands from the ESP32 and writes the flash chips.
; docs/design.md and docs/link-protocol.md describe the whole.
;
; It fills two slots:
;
; Slot 0 is what the CPU sees after a take-over, in the middle of whatever
; the game was doing.  It is NOP instructions from $8000 to $FFE5, so from
; wherever the CPU is, it runs up to the 20 bytes at the end ("tail").  They
; switch to slot 1.  All three vectors point at them too.
;
; Slot 1 has the same 20 bytes at the same place, so the CPU does not notice
; the switch, and continues with a jump to "reset".  "reset" clears the
; console's memory and copies the rest of the loader to it.  From then on
; the loader runs from RAM, because it switches slots and writes the flash,
; and both take the program flash away.
;
; Why two slots: code of the loader that the CPU could see at the moment of a
; take-over might be entered in the middle.  This way that is 20 bytes.

.setcpu "6502"

VERSION = 1

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUADDR   = $2006
PPUDATA   = $2007

; The link register of the mapper, only there while the loader runs.
;   write: bit 0 MOSI, bit 1 /CS, bit 2 run (leaves loader mode), bit 7 SCK
;   read:  bit 7 is READY while /CS is high, MISO while it is low
LINK     = $6000
CS_HIGH  = $02
RUN      = $04
SCK      = $80

; Mapper registers, written one bit at a time like those of the MMC1.
REG_CONTROL = $80
REG_CHR0    = $A0
REG_CHR1    = $C0
REG_SLOT    = $E0       ; bits 0-3 slot, bit 4 flash write enable
WRITE_ENABLE = $10

STATUS_BAD_CRC = 1
STATUS_FLASH   = 2
STATUS_UNKNOWN = 3
STATUS_REFUSED = 4

MAX_PAYLOAD = 56

; The command that was received, and the report that is sent with the next one.
rx = $0140
tx = $0180
; The stack has $01C0-$01FF.

RX_COMMAND = rx
RX_SEQ     = rx + 1
RX_A       = rx + 2
RX_B       = rx + 3
RX_C       = rx + 4
RX_COUNT   = rx + 5
RX_DATA    = rx + 6
TX_SEQ     = tx + 1
TX_STATUS  = tx + 2
TX_DATA    = tx + 4

; The record of the selected slot: pairs of (slot, control value) in the last
; 4 KB of slot 0 of the character flash.  The last pair counts.
RECORD_BANK = 7

.zeropage
ptr:      .res 2
addr:     .res 2        ; address inside the slot, 0 to $7FFF
slot:     .res 1
value:    .res 1
count:    .res 1
tmp:      .res 1
timeout:  .res 2
shift:    .res 1
need:     .res 1
txlen:    .res 1
crc:      .res 2        ; low, high
selected: .res 1        ; 0: no slot
selctl:   .res 1
recptr:   .res 2        ; where the next record goes, 0 to $1000

; ---------------------------------------------------------------- in ROM ---
.segment "INIT"
reset:
    sei
    cld
    ldx #$FF
    txs
    inx
    stx PPUCTRL         ; no NMI
    stx PPUMASK         ; no picture
    stx $4010           ; no sample IRQ
    stx $4015           ; no sound
    lda #$40
    sta $4017           ; no frame IRQ
    txa
@clear:
    sta $00,x
    sta $0100,x
    sta $0200,x
    sta $0300,x
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $0700,x
    inx
    bne @clear

    ldx #<(__STUB_SIZE__)
@stub:
    lda __STUB_LOAD__ - 1,x
    sta __STUB_RUN__ - 1,x
    dex
    bne @stub

    lda #<__RAMCODE_LOAD__
    sta ptr
    lda #>__RAMCODE_LOAD__
    sta ptr + 1
    lda #<__RAMCODE_RUN__
    sta addr
    lda #>__RAMCODE_RUN__
    sta addr + 1
    ldx #>(__RAMCODE_SIZE__ + 255)
    ldy #0
@copy:
    lda (ptr),y
    sta (addr),y
    iny
    bne @copy
    inc ptr + 1
    inc addr + 1
    dex
    bne @copy
    jmp main

.import __STUB_LOAD__, __STUB_RUN__, __STUB_SIZE__
.import __RAMCODE_LOAD__, __RAMCODE_RUN__, __RAMCODE_SIZE__

; The same bytes at the end of both slots.
.macro TAIL
    sei
    lda #$80
    sta $8000           ; clears the mapper's shift register
    lda #1              ; slot 1, no flash writes
    ldx #5
:   sta $E000           ; the fifth write switches the slot
    lsr a
    dex
    bne :-
    jmp reset
    .word $FFE6         ; NMI
    .word $FFE6         ; reset
    .word $FFE6         ; IRQ
.endmacro

.segment "TAIL0"
    TAIL
.segment "TAIL1"
    TAIL

; ------------------------------------------------- the last step, in RAM ---
; Starts the game: clears the memory, sets the slot, leaves loader mode and
; jumps where the game's reset vector points.  Y holds the slot.
; These bytes at the bottom of the stack page are all that stays of the loader.
.segment "STUB"
launch:
    lda #0
    tax
@clear:
    sta $00,x
    sta $0200,x
    sta $0300,x
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $0700,x
    inx
    bne @clear
    ldx #<(__STUB_SIZE__)
@page1:
    sta $0100,x
    inx
    bne @page1
    lda #$80
    sta $8000
    tya
    ldx #5
@bit:
    sta $E000
    lsr a
    dex
    bne @bit
    lda #CS_HIGH | RUN
    sta LINK
    jmp ($FFFC)

; ------------------------------------------------------ the rest, in RAM ---
.segment "RAMCODE"
main:
    jsr vblank          ; the PPU ignores writes for the first frame or so
    jsr vblank
    lda #CS_HIGH
    sta LINK
    lda #$10            ; character banks of 4 KB
    ldx #REG_CONTROL
    jsr setreg
    jsr close           ; slot 0: the record is in its character flash
    jsr scan

    lda #$A5            ; a report about no command
    sta tx
    lda #$FF
    sta TX_SEQ
    lda #4
    sta txlen

    ; A command waits: the ESP32 wants the console.  A line that only floats
    ; (no ESP32, or one without program) gives a damaged command instead.
    lda LINK
    bpl @game
    jsr transact
    bcs execute
@game:
    lda selected
    beq idle
    sta RX_A
    lda selctl
    sta RX_B
    jmp start

idle:
    lda #$3F            ; blue screen: the loader waits
    sta PPUADDR
    lda #$00
    sta PPUADDR
    lda #$11
    sta PPUDATA
loop:
@wait:
    lda LINK
    bpl @wait
    jsr transact
    bcs execute
    lda RX_SEQ
    sta TX_SEQ
    lda #STATUS_BAD_CRC
    sta TX_STATUS
    lda #4
    sta txlen
    bne loop

execute:
    lda RX_SEQ
    sta TX_SEQ
    lda #0
    sta TX_STATUS
    sta tx + 3
    lda #4
    sta txlen
    lda RX_A
    and #$0F
    sta slot
    lda RX_B
    sta addr + 1
    lda RX_C
    sta addr
    lda RX_COMMAND
    cmp #8
    bcs @unknown
    asl a
    tax
    lda commands + 1,x
    pha
    lda commands,x
    pha
    rts
@unknown:
    lda #STATUS_UNKNOWN
    sta TX_STATUS
done:
    jmp idle

commands:
    .word done - 1, hello - 1, erase - 1, write - 1
    .word read - 1, sum - 1, select - 1, start - 1

hello:
    lda #VERSION
    sta TX_DATA
    lda selected
    sta TX_DATA + 1
    lda #6
    sta txlen
    bne done

refused:
    lda #STATUS_REFUSED
    sta TX_STATUS
    bne done

erase:
    lda slot
    cmp #2              ; slots 0 and 1 are the loader's
    bcc refused
    lda RX_B
    and #$07
    asl a
    asl a
    asl a
    asl a
    sta addr + 1
    lda #0
    sta addr
    bit RX_A
    bmi @chr
    jsr prg_erase
    jmp done
@chr:
    jsr chr_erase
    jmp done

write:
    lda slot
    cmp #2
    bcc refused
    lda RX_COUNT
    sta count
    bit RX_A
    bmi @chr
    jsr prg_write
    jmp done
@chr:
    jsr chr_write
    jmp done

read:
    lda RX_DATA
    cmp #MAX_PAYLOAD + 1
    bcc @fits
    lda #MAX_PAYLOAD
@fits:
    sta count
    clc
    adc #4
    sta txlen
    bit RX_A
    bmi @chr
    jsr prg_read
    jmp done
@chr:
    jsr chr_read
    jmp done

sum:
    lda #$FF
    sta crc
    sta crc + 1
    bit RX_A
    bmi @chr
    jsr prg_sum
    jmp @report
@chr:
    jsr chr_sum
@report:
    lda crc + 1
    sta TX_DATA
    lda crc
    sta TX_DATA + 1
    lda #6
    sta txlen
    jmp done

; Appends (slot, control) to the record.
select:
    lda #0
    sta slot
    lda recptr + 1
    cmp #$10
    bcc @room
    lda #RECORD_BANK << 4
    sta addr + 1
    lda #0
    sta addr
    sta recptr
    sta recptr + 1
    jsr chr_erase
@room:
    lda RX_A
    and #$0F
    sta RX_DATA
    sta selected
    lda RX_B
    and #$1F
    sta RX_DATA + 1
    sta selctl
    lda recptr
    sta addr
    lda recptr + 1
    ora #RECORD_BANK << 4
    sta addr + 1
    lda #2
    sta count
    jsr chr_write
    clc
    lda recptr
    adc #2
    sta recptr
    bcc @done
    inc recptr + 1
@done:
    jmp done

; Starts slot RX_A with the control value RX_B.
start:
    lda RX_B
    ldx #REG_CONTROL
    jsr setreg
    lda #0
    ldx #REG_CHR0
    jsr setreg
    lda #0
    ldx #REG_CHR1
    jsr setreg
    bit PPUSTATUS
    lda RX_A
    and #$0F
    tay
    jmp launch

; ---------------------------------------------------------------- link ---

; One transaction: sends the report in tx, receives a command into rx.
; Carry set: the command is complete and its checksum is right.
transact:
    lda #0              ; /CS low
    sta LINK
    tay
    lda #7
    sta need
@byte:
    lda #0
    cpy txlen
    bcs @send
    lda tx,y
@send:
    jsr exchange
    sta rx,y
    iny
    cpy #6
    bne @more
    lda RX_COUNT        ; now the length of the command is known
    cmp #MAX_PAYLOAD + 1
    bcs @more           ; damaged: the checksum will not fit either
    adc #7
    sta need
@more:
    cpy need
    bcc @byte
    cpy txlen
    bcc @byte
    lda #CS_HIGH
    sta LINK

    ; The ESP32 takes READY back before it offers the next command.
    ldx #0
    ldy #0
@ready:
    lda LINK
    bpl @check
    inx
    bne @ready
    iny
    bne @ready
@check:
    lda RX_COUNT
    cmp #MAX_PAYLOAD + 1
    bcs @bad
    adc #6
    sta tmp             ; where the checksum is
    ldy #0
    lda #$FF            ; so that a line stuck at 0 is no command
@crc:
    eor rx,y
    ldx #8
@crcbit:
    asl a
    bcc @crcnext
    eor #$07
@crcnext:
    dex
    bne @crcbit
    iny
    cpy tmp
    bne @crc
    cmp rx,y
    bne @bad
    sec
    rts
@bad:
    clc
    rts

; Sends A, returns the byte that came meanwhile.  Keeps Y.
exchange:
    sta shift
    ldx #8
@bit:
    lda #0
    asl shift
    rol a               ; the bit to send, clock low
    sta LINK
    ora #SCK
    sta LINK            ; clock high: the ESP32 reads the bit
    lda LINK            ; and its bit is on the line
    asl a
    bcc @next
    inc shift
@next:
    dex
    bne @bit
    lda #0
    sta LINK            ; clock low
    lda shift
    rts

; -------------------------------------------------------------- mapper ---

; Writes A to the mapper register X ($80, $A0, $C0, $E0).  Keeps Y.
setreg:
    stx @store + 2
    pha
    lda #$80
    sta $8000
    pla
    ldx #5
@store:
    sta $8000
    lsr a
    dex
    bne @store
    rts

; Shows the slot of the command to the CPU and the PPU, until "close".
open_write:
    lda slot
    ora #WRITE_ENABLE
    bne open
open_read:
    lda slot
open:
    ldx #REG_SLOT
    jmp setreg

close:
    lda #0
    ldx #REG_SLOT
    jmp setreg

fail:
    lda #STATUS_FLASH
    sta TX_STATUS
    rts

vblank:
    bit PPUSTATUS
@wait:
    bit PPUSTATUS
    bpl @wait
    rts

; --------------------------------------------------------- program flash ---
; The flash takes commands at $5555 and $2AAA of its low 15 address bits.

prg_unlock:
    lda #$AA
    sta $D555
    lda #$55
    sta $AAAA
    rts

prg_pointer:
    lda addr
    sta ptr
    lda addr + 1
    ora #$80
    sta ptr + 1
    rts

prg_erase:
    jsr open_write
    jsr prg_pointer
    jsr prg_unlock
    lda #$80
    sta $D555
    jsr prg_unlock
    ldy #0
    lda #$30
    sta (ptr),y
    sty timeout
    ldx #0
@poll:
    lda (ptr),y         ; a busy chip does not answer $FF twice
    cmp #$FF
    bne @busy
    lda (ptr),y
    cmp #$FF
    beq @end
@busy:
    inx
    bne @poll
    inc timeout
    bne @poll
    jsr fail
@end:
    jmp close

prg_write:
    jsr open_write
    jsr prg_pointer
    ldy #0
@byte:
    cpy count
    beq @end
    lda RX_DATA,y
    cmp #$FF            ; erased flash holds $FF already
    beq @next
    sta value
    jsr prg_unlock
    lda #$A0
    sta $D555
    lda value
    sta (ptr),y
    ldx #0
@poll:
    lda (ptr),y
    cmp value
    beq @next
    inx
    bne @poll
    jsr fail
    jmp close
@next:
    iny
    bne @byte
@end:
    jmp close

prg_read:
    jsr open_read
    jsr prg_pointer
    ldy #0
@byte:
    cpy count
    beq @end
    lda (ptr),y
    sta TX_DATA,y
    iny
    bne @byte
@end:
    jmp close

prg_sum:
    jsr open_read
    lda #0
    sta ptr
    tay
    lda #$80
    sta ptr + 1
@byte:
    lda (ptr),y
    jsr crc16
    iny
    bne @byte
    inc ptr + 1
    bne @byte
    jmp close

; ------------------------------------------------------- character flash ---
; The CPU reaches it through the PPU: address to $2006, data through $2007.
; The mapper supplies address bits 12 to 14: register CHR0 for PPU addresses
; $0000-$0FFF, CHR1 for $1000-$1FFF.  CHR1 stays 5, so that $1555 is the
; flash's $5555; CHR0 alternates between 2 (for $2AAA) and the bank of the
; byte that is written.

chr_open:
    jsr open_write
    lda #5
    ldx #REG_CHR1
    jmp setreg

; Writes A to $5555 of the flash.
chr_5555:
    ldx #$15
    stx PPUADDR
    ldx #$55
    stx PPUADDR
    sta PPUDATA
    rts

chr_unlock:
    lda #$AA
    jsr chr_5555
    lda #2
    ldx #REG_CHR0
    jsr setreg
    lda #$0A
    sta PPUADDR
    lda #$AA
    sta PPUADDR
    lda #$55
    sta PPUDATA
    rts

; Points the PPU at the byte "addr" of the slot.  Keeps Y.
chr_target:
    lda addr + 1
    lsr a
    lsr a
    lsr a
    lsr a
    ldx #REG_CHR0
    jsr setreg
    lda addr + 1
    and #$0F
    sta PPUADDR
    lda addr
    sta PPUADDR
    rts

chr_erase:
    jsr chr_open
    jsr chr_unlock
    lda #$80
    jsr chr_5555
    jsr chr_unlock
    jsr chr_target
    lda #$30
    sta PPUDATA
    lda #0
    sta timeout
    sta timeout + 1
@poll:
    jsr chr_target
    lda PPUDATA         ; the first read returns an older byte
    lda PPUDATA
    cmp #$FF
    bne @busy
    lda PPUDATA
    cmp #$FF
    beq @end
@busy:
    inc timeout
    bne @poll
    inc timeout + 1
    lda timeout + 1
    cmp #8
    bne @poll
    jsr fail
@end:
    jmp close

chr_write:
    jsr chr_open
    ldy #0
@byte:
    cpy count
    beq @end
    lda RX_DATA,y
    cmp #$FF
    beq @next
    sta value
    jsr chr_unlock
    lda #$A0
    jsr chr_5555
    jsr chr_target
    lda value
    sta PPUDATA
    lda #8
    sta tmp
@poll:
    jsr chr_target
    lda PPUDATA
    lda PPUDATA
    cmp value
    beq @next
    dec tmp
    bne @poll
    jsr fail
    jmp close
@next:
    inc addr
    bne @same
    inc addr + 1
@same:
    iny
    bne @byte
@end:
    jmp close

chr_read:
    jsr open_read
    lda addr + 1        ; the bytes may run into the next 4 KB
    lsr a
    lsr a
    lsr a
    lsr a
    clc
    adc #1
    and #$07
    ldx #REG_CHR1
    jsr setreg
    jsr chr_target
    lda PPUDATA
    ldy #0
@byte:
    cpy count
    beq @end
    lda PPUDATA
    sta TX_DATA,y
    iny
    bne @byte
@end:
    jmp close

chr_sum:
    jsr open_read
    lda #0
    sta addr
    sta addr + 1
@bank:
    jsr chr_target
    lda PPUDATA
    lda #16
    sta count
    ldy #0
@byte:
    lda PPUDATA
    jsr crc16
    iny
    bne @byte
    dec count
    bne @byte
    clc
    lda addr + 1
    adc #$10
    sta addr + 1
    bpl @bank
    jmp close

; Reads the record: the selected slot, its control value, and where the
; record ends.
scan:
    lda #RECORD_BANK << 4
    sta addr + 1
    jsr chr_target
    lda PPUDATA
@pair:
    lda PPUDATA
    cmp #$FF
    beq @end
    sta selected
    lda PPUDATA
    sta selctl
    clc
    lda recptr
    adc #2
    sta recptr
    bcc @pair
    inc recptr + 1
    lda recptr + 1
    cmp #$10
    bne @pair
@end:
    rts

; CRC-16/CCITT-FALSE: adds A to "crc".  Keeps Y.
; Byte-wise, after Greg Cook's routine: about 70 cycles instead of 230 for
; the bit-by-bit loop.
crc16:
    eor crc + 1
    sta crc + 1
    lsr a
    lsr a
    lsr a
    lsr a
    tax
    asl a
    eor crc
    sta crc
    txa
    eor crc + 1
    sta crc + 1
    asl a
    asl a
    asl a
    tax
    asl a
    asl a
    eor crc + 1
    sta tmp
    txa
    rol a
    eor crc
    sta crc + 1
    lda tmp
    sta crc
    rts
