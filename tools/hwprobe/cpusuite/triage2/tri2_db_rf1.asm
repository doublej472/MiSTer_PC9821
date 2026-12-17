; tri2_db_rf1 - triage probe (not a contract test): the RF bit a DATA-breakpoint #DB pushes when
; it is taken while RF=1. tri_db_rf's two #DB sites both ran with RF already 0, so they cannot tell
; 'pushes RF as found' from 'clears RF to 0' (AMD APM 24593 8.2.2). Here an instruction breakpoint
; (DR0) at bp_insn is taken first (RF=0); the handler sets RF in its frame and IRETDs, so bp_insn
; runs with RF=1 (its own instruction breakpoint suppressed) and its store matches DR1 (write,
; 4 bytes, linear 6000h): that trap #DB is taken at the end of the instruction whose start had RF=1.
; data (E4) = EFLAGS pushed by the data-breakpoint #DB (bit 16 = RF)
; trap EAX[31:24] = #DB count (2: the ibp, then the data trap), EAX[23:16] = DR6[7:0] the data #DB
;   saw (B1 = 02h), EAX[15:8] = EFLAGS[23:16] pushed by the instruction-breakpoint #DB (RF = bit 0)
BITS 32
ORG 0
CODE_BASE equ 0x10000
align 8
gdt:
    dq 0
    dq 0x00cf9b010000ffff
    dq 0x00cf93000000ffff
gdt_end:
gdtr: dw gdt_end-gdt-1
      dd CODE_BASE+gdt
align 8
idt:
    dq 0
    dw db_handler, 8
    db 0, 0x8e
    dw 0
idt_end:
idtr: dw idt_end-idt-1
      dd CODE_BASE+idt
db_handler:
    push eax
    mov eax, [esp + 12]          ; pushed EFLAGS
    mov [0x5000 + ebp*4], eax
    mov eax, dr6
    mov [0x5100 + ebp*4], eax
    xor eax, eax
    mov dr6, eax
    or dword [esp + 12], 0x10000 ; set RF in the frame
    inc ebp
    pop eax
    iretd
times 0x200-($-$$) db 0x90
start:
    cli
    mov esp, 0x8000
    lgdt [cs:gdtr]
    lidt [cs:idtr]
    xor ebp, ebp
    xor eax, eax
    mov dr6, eax
    mov eax, CODE_BASE + bp_insn
    mov dr0, eax
    mov eax, 0x6000
    mov dr1, eax
    mov eax, 0x00D00305          ; L0 execute; L1 write 4 bytes; LE GE
    mov dr7, eax
    nop
bp_insn:
    mov [0x6000], ecx
    xor eax, eax
    mov dr7, eax
    mov edi, ebp                 ; #DB count
    mov eax, [0x5000 + 4*1]      ; the data #DB's pushed EFLAGS
    out 0xe4, eax
    mov eax, edi
    shl eax, 8
    mov al, [0x5100 + 4*1]       ; the data #DB's DR6[7:0]
    shl eax, 8
    mov al, [0x5000 + 2]         ; the ibp #DB's EFLAGS[23:16]
    shl eax, 8
    mov al, 0xff
    out 0xe0, al
    hlt
