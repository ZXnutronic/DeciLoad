; DeciLoad 12.8kbaud Loader v1.5
; (c) 2026 Jonah Nuttgens
; Unit Interval = 272 T-states
; Baud rate = 12868baud at 3.5MHz

; Assembled length = 288 bytes

; Note use of undocumented Z80 opcode ED 70 at "detedge".
; This is coded as either "in (c)" or "in f,(c)" depending on the assembler.

	org 65248

prep	ld hl,16384
	di
	ld bc,6912

; Enter with HL = load start address, BC = byte count (excluding checksum), interrupts disabled.
decld12	push iy		;Save IY if intending to return to BASIC after loading.
	ld iy,lutbase	;Base address of the 3b/4b decode LUT. 5b/6b LUT is offset by -32 bytes, with the first and last 5 entries unused.
	xor a		;Initialise checksum to zero
	ld ixh,a	;IXH = polarity (00 or FF), IXL = status / pilot counter, starting from $FF
	ex af,af'
	exx
	ld bc,$FFFE	;IN port address = $FFFE
	push hl		;Save HL' if intending to return to BASIC.
	ld hl,retpepo	;Address of self-modifying opcode
	exx
	ld a,process-jrfrom
	ld (jrfrom-1),a	;Initialise jump address to "process" routine. This will be modified to point to "decode" when sync byte is found
	inc bc
	call nopilot	;Jump in to the "nopilot" routine, saving the "return" address as the "edgedet" routine.

;This section is reached if we detect an edge (change of EAR signal state) during the tape input polling loop, which triggers the condition RET instruction, either RET PE or RET PO.
edgedet	dec sp		;Edge detected
	dec sp		;Decrement Stack Pointer so the return address can be reused next time
	xor e		;Flip A between $E0 and $E8, opcodes for ret po and ret pe respectively
	ld (hl),a	;Update opcode at address HL
	nop
	nop
runout	inc e		;This instruction initialised at "nop" - modified at runtime to "inc e" to start modifying the border colour.
	dec d
	jr nz,runout	;20T loop to count down the remaining value of D

;This section is reached at the end of each UI. If reached directly from the polling loop (D = 0), then we need an extra 5T padding to round up the loop time to a multiple of 8T.
noedge	ret nz		;5T padding
endui	exx
	cp $E8		;Test whether A (holding the conditional RET opcode) is $E0 or $E8, setting the Carry flag accordingly
	rl e		;Shift the received bit into DE'
	rl d		;If a 1 pops out the other end of the shift register, then we have captured a complete data word. Go and process it.
	jr c,decode	;Displacement byte is modified at runtime to jump to either "process" or "decode"
jrfrom	exx
	out (c),e	;Update border colour. This will be black (E=$08) if no edge was detected, else the colour indicates the relative timing of the edge.
	ld de,$0608	;Reset polling loop counter D and default OUT data value E
	jp detedge	;Start next Unit Interval.

;Main tape input polling loop, with repetition rate of 32T
retpepo	ret po		;This will be modified at runtime, alternating between ret po and ret pe
	dec d
	jr z,noedge	;If D reaches zero during this loop, then it means no data edge was detected in this Unit Interval.
detedge	in (c)		;Loop entry point.
	jp (hl)		;Loop back to retpepo


;TIMINGS:
;Define n = initial value of polling loop counter; m = value of polling loop counter when an edge was detected...
;
;From "endui" to first "detedge" = 70T
;
;If no edge is detected:
;From first execution of "detedge" to "endui" (including the 5T RET NZ padding) = (32n+10)T
;Total loop time = 1UI = (32n+80)T
;
;If an edge is detected:
;From first execution of "detedge" to "edgedet" = (32(n-m)+27)T
;From "edgedet" to "endui" = (20m+31)T
;Total from first execution of "detedge" to "endui" = (32n-12m+58)T
;Total loop time = (32n-12m+128)T, which equals 1UI when m=4.

;Theoretical "perfect" edge timing is midway between IN samples for D=5 and D=4. Time from first "detedge" to this point is 32(n-4.5) = 48T
;Centre of eye is 0.5UI either side of this = 136T away = -88T from first "detedge".

;Time from "endui" to either "process" or "decode" = 39T


;Next section deals with interpreting / decoding a string of bits captured from tape
; Modifed to replace B/C with IXL/IXH and remove test for decode
process	inc bc		;Compensate for dec bc in "bit1" routine if we have not yet started decoding data.
	ld a,e
	xor ixh		;Apply polarity inversion to received byte
	ret c		;5T padding
	dec ixl		;Test for IXL=1, indicating waiting for sync byte
	jr nz, pilot
sync	cp $35		;Test for sync byte
	jr z,datago	;Found sync byte - now start reading data
	inc ixl		;Otherwise set IXL back to 1
testpil	cp $CA		;Test for pilot byte
	jr nz,nopilot	;Neither sync nor pilot byte received. Reset pilot counter.
nextpil	ld de,$0206	;Pilot byte matches - capture next 8 bits
	ld a,$1C	;Change "eborder" instruction to "inc e", to start showing border colours
	jr sborder
pilot	ret z		;5T padding (condition is always false)
	jr testpil
nopilot	ld a,$FF
	ld ixl,a	;Reset pilot counter
	xor ixh		;Invert polarity for next pilot byte search
	ld ixh,a
	add a,2
	ld d,a		;Next word captured is either 8 bits or 9 bits long, depending on polarity setting
	ld e,4
	ld a,$00	;Reset "eborder" opcode to "nop"
sborder	ld (runout),a	;Write border control instruction
procpad	dec e
	jr nz,procpad	;16T delay loop. Delay = (16a-5)T
	jr bit1
datago	ld a,decode-jrfrom
	ld (jrfrom-1),a	;Change displacement in jump instruction to point to "decode" routine
	ld e,7
gopad	dec e
	jr nz,gopad	;16T delay loop. Delay = (16a-5)T
	inc de		;6T padding
	jr datago2

;Time from "process" to "sample1":
; Via "nextpil" = 116+16e-5+16 = 223T (e=6)
; Via "nopilot" = 148+16e-5+16 = 223T (e=4)
; Via "datago": 84+16e-5+32 = 223T (e=7)


;Time from "endui" to "decode" = 39T

;Now the 8b/10b decoding routine
decode	ld a,e		;Invert contents of E first. D will be dealt with later
	xor ixh
	and $0F		;Decode the 3b/4b section first
	ld (fetch3b+2),a	;Set the LUT address for the 3b decode
	ld a,e
	sra d		;Shift the LSB of D into carry
	rra		;and onwards into the MSB of A
	sra d		;D should now contain $E0
	rra		;A now contains the 6b code in the upper 6 bits
	xor ixh		;Apply polarity inversion. This instruction also clears the carry flag,
	rra		;so RRA will put a zero in bit7
	srl a		;but for the final shift we need to use the (slower) SRL instruction to fill bit 7 with a zero
	ld (fetch5b+2),a	;Set the LUT address for the 5b decode
fetch5b	add a,(iy+0)	;Fetch 5b/6b LUT decode result by adding the LUT address offset
	jr c,k28dec	;Divert to special decode procedure for K28 codes
	or d		;D=$E0. Set the upper 3 bits to one, keeping only the 5b decode result in the lower 5 bits
	ld e,a		;Store intermediate result
fetch3b	ld a,(iy+0)	;Fetch 3b/4b LUT decode result
	inc a		;Test for error, indicated by LUT byte value = $FF
	jr z,error
	and d		;D=$E0. Set the lower 5 bits to zero, keeping only the 3b decode result in the 3 top bits
	xor e		;Combine 3b and 5b results. The 3b value will end up inverted from the LUT contents.
enddec	ld d,a		;Final decode result
	ex af,af'
	add a,d		;Update checksum
	ex af,af'
	ld a,c
	or b		;Test whether BC=0, and if so, then this was the final checksum byte
	jr z,exit	;dec bc instruction relocated into "bit1" routine
	ld (hl),d	;Finally, write the decoded byte to memory
	inc hl		;and increment write address ready for next byte.
datago2	ld de,$0060	;Prepare to capture 10 bits

;Timing:
;Time from "decode" to "datago2" = 209T
;Time from "datago2" to "sample1" = 14T
;Time from "decode" to "sample1" = 223T
;Total time from "endui" to "detedge" via decode = 39+223+80 = 342T
;Compared to "endui" to "detedge" directly, which takes 70T, route via decode is 272T longer, which equals 1UI

;Capture first bit of next data word. Note that E is shifted left in this process, but D is not.
bit1	exx
sample1	in a,(c)	;80T from here to "detedge"
	ld de,$0608
	add a,e		;A is expected to be either $FF or $BF. This is a quick method of setting or clearing the Carry flag accordingly.
	sbc a,a		;Set A to either $FF or $00, preserving Carry flag
	exx
	rl e		;Shift received bit into E. No need to shift D, since there is not yet any useful data to shift into it.
	dec bc		;Decrement byte counter BC
	exx
	and e
	xor $E8		;Construct RET PE / RET PO opcode
	ld (hl),a	;Place at "retpepo" address
	jp detedge


;Now the LUT, starting from 0 for both tables
;Bits 7:5 are the 3b/4b decode values, inverted; bits 4:0 are the 5b/6b decode values, with the offset address subtracted.
;Special values: $FF = error (all 0's or all 1's in the 4b data), and the two K28 decode values.
;These are the only LUT values that will generate a carry when added to their address.
lutbase	defb $FF,$00,$60,$80,$E0,$B2,$22,$00
	defb $00,$D2,$5A,$E9,$8C,$5F,$0E,$FF
	defb $00,$0C,$10,$1F,$0B,$15,$04,$18
	defb $08,$0D,$1C,$15,$12,$04,$00,$00
	defb $00,$1D,$1F,$0E,$0C,$04,$13,$19
	defb $07,$1C,$0B,$14,$01,$15,$0F,$00
	defb $FF,$12,$01,$05,$17,$0F,$05,$00
	defb $0F,$0F,$1D


k28dec	ret nc		;5T padding (carry is always set)
	ld a,(fetch3b+2)	;Retrieve the 4b data
	cpl		;Invert
	add a,$F8	;Shift result into the range $EB - $F4
	jr enddec	;Resume decode routine

;Exit and return
error	defb $3E	;Opcode "ld a,n". This will set a=8 to indicate load terminated prematurely.
exit	ex af,af'	;$08; operand for above instruction, or actual instruction if reached from exit jump.
	pop hl		;Dummy pop to clear the call return address from the stack
	pop hl		;Restore HL' before returning to BASIC
	exx
	out (c),d	;Clear port FE, setting border black
	ld b,d		;D=0
	ld c,a		;Output checksum
	pop iy		;Restore IY before returning to BASIC
	ei
	ret
