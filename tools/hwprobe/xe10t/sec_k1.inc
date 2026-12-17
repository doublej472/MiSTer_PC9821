/* sec_k1.inc - /K1I /K1S /K1C: CPU, string and cache timing (XE10K.COM only).
 *
 * /K1I: the clock (NOP, a dependent ADD, a register MOV: one clock each on the i486, Intel486
 * Processor Family Programmer's Reference Manual, Appendix E; in this .code16 binary `add eax,
 * ebx` and `mov eax, ebx` carry the 0x66 operand-size prefix, one clock more, and read two
 * clocks on the Xe10, docs/probes/XAUTO2-XE10-K1I.TXT K1ADDD K1MOVRR against K1NOP, as does
 * every 32-bit-operand row: only NOP gives the clock) and the instruction groups the
 * /CPU rows do not time. Operand-dependent forms run at a small and a large operand: the
 * operands are reloaded by the shell step, so the control carries the reload.
 * /K1S: REP string instructions at counts 1-256, byte and dword, odd destination and DF=1.
 * /K1C: dependent far-pointer chases over the RAM buffer by working-set size (stride 16),
 * by stride over 64 KiB, and by ways (entries 4 KiB and 8 KiB apart); a store sweep; and the
 * 1 KiB chase with CR0.CD set (uncached reads), CR0 put back after. A chase figure is the time
 * of one `les` hop (the instruction and its ES prefix with the load), not a bare latency, and
 * CR0.CD also makes the unrolled body's code fetches uncached, which the control (the shell
 * without the `les` bytes) does not remove: the uncached figure carries that fetch.
 * Every row touches only the program's own memory and the RAM buffer; no port is written.
 */

/* ------------------------------------------------------------------ /K1I templates */
TPL k1_nop,     "nop"
TPL k1_addd,    "add eax, ebx"
TPL k1_movrr,   "mov eax, ebx"
TPL k1_mul8,    "mul bl"
TPL k1_mul16,   "mul bx"
TPL k1_mul32,   "mul ebx"
TPL k1_o8s,     "mov al, 3; mov bl, 5"
TPL k1_o8l,     "mov al, 0xFF; mov bl, 0xFF"
TPL k1_o16s,    "mov ax, 3; mov bx, 5"
TPL k1_o16l,    "mov ax, 0xFFFF; mov bx, 0xFFFF"
TPL k1_o32s,    "mov eax, 3; mov ebx, 5"
TPL k1_o32l,    "mov eax, 0xFFFFFFFF; mov ebx, 0xFFFFFFFF"
TPL k1_o32m,    "mov eax, 3; mov ebx, 0x7FFFFFFF"
TPL k1_imulrr,  "imul eax, ebx"
TPL k1_imuli,   "imul eax, ebx, 100"
TPL k1_div8,    "div bl"
TPL k1_div16,   "div bx"
TPL k1_div32,   "div ebx"
TPL k1_d8,      "mov ax, 1000; mov bl, 7"
TPL k1_d16,     "xor dx, dx; mov ax, 1000; mov bx, 7"
TPL k1_d32,     "xor edx, edx; mov eax, 100000; mov ebx, 7"
TPL k1_cl5,     "mov cl, 5"
TPL k1_shlcl,   "shl eax, cl"
TPL k1_shli,    "shl eax, 5"
TPL k1_roli,    "rol eax, 5"
TPL k1_shldi,   "shld eax, ebx, 5"
TPL k1_shldcl,  "shld eax, ebx, cl"
TPL k1_shrdi,   "shrd eax, ebx, 5"
TPL k1_b0,      "mov ebx, 1"
TPL k1_b31,     "mov ebx, 0x80000000"
TPL k1_bsf,     "bsf eax, ebx"
TPL k1_bsr,     "bsr eax, ebx"
TPL k1_b5,      "mov ebx, 5"
TPL k1_btrr,    "bt eax, ebx"
TPL k1_sisc,    "mov si, offset scratch; mov ebx, 5"
TPL k1_btsm,    "bts dword ptr [si], ebx"
TPL k1_setz,    "setz al"
TPL k1_movzx,   "movzx eax, bl"
TPL k1_movsx,   "movsx eax, bx"
TPL k1_xchgrr,  "xchg eax, ebx"
TPL k1_xchgrm,  "xchg eax, dword ptr [si]"
TPL k1_xaddrr,  "xadd eax, ebx"
TPL k1_cmpxrr,  "cmpxchg ebx, ecx"
TPL k1_bswap,   "bswap eax"
TPL k1_leas,    "lea eax, [ebx+8]"
TPL k1_leasib,  "lea eax, [ebx+ecx*4+8]"
TPL k1_pusha,   "pusha; popa"
TPL k1_pushad,  "pushad; popad"
TPL k1_enter,   "enter 0, 0; leave"
TPL k1_sibnd,   "mov si, offset k1_bnd; mov ax, 5"
TPL k1_bound,   "bound ax, dword ptr [si]"
TPL k1_cmprr,   "cmp eax, eax"
TPL k1_jet,     "cmp eax, eax; je 2f; 2:"
TPL k1_jnen,    "cmp eax, eax; jne 2f; 2:"
TPL k1_jmps,    "jmp 2f; 2:"
TPL k1_cdq,     "cdq"
TPL k1_neg,     "neg eax"
TPL k1_incm,    "inc dword ptr [si]"
TPL k1_addmr,   "add dword ptr [si], eax"
TPL k1_stdcld,  "std; cld"
TPL k1_lahf,    "lahf"
TPL k1_sixl,    "mov bx, offset k1_zero; xor al, al"
TPL k1_xlat,    "xlatb"
TPL k1_sifp,    "mov si, offset k1_fp"
TPL k1_lds,     "lds bx, dword ptr [si]"
TPL k1_rcr0,    "mov eax, cr0"
TPL k1_wcr0,    "mov eax, cr0; mov cr0, eax"
TPL k1_rdr7,    "mov eax, dr7"
TPL k1_siidt,   "mov si, offset k1_dt; sidt [si]"
TPL k1_lidt,    "lidt [si]"
TPL k1_sigdt,   "mov si, offset k1_dt; sgdt [si]"
TPL k1_lgdt,    "lgdt [si]"
TPL k1_wbinvd,  "wbinvd"

tab_k1i:
    CASE "K1NOP",     "ins",  65536, 8192, 8, c_nil,    k1_nop,    c_nil,    c_nil
    CASE "K1ADDD",    "ins",  65536, 8192, 8, c_nil,    k1_addd,   c_nil,    c_nil
    CASE "K1MOVRR",   "ins",  65536, 8192, 8, c_nil,    k1_movrr,  c_nil,    c_nil
    CASE "K1MUL8S",   "ins",  8192,  2048, 4, k1_o8s,   k1_mul8,   k1_o8s,   c_nil
    CASE "K1MUL8L",   "ins",  8192,  2048, 4, k1_o8l,   k1_mul8,   k1_o8l,   c_nil
    CASE "K1MUL16S",  "ins",  8192,  2048, 4, k1_o16s,  k1_mul16,  k1_o16s,  c_nil
    CASE "K1MUL16L",  "ins",  8192,  2048, 4, k1_o16l,  k1_mul16,  k1_o16l,  c_nil
    CASE "K1MUL32S",  "ins",  8192,  2048, 4, k1_o32s,  k1_mul32,  k1_o32s,  c_nil
    CASE "K1MUL32L",  "ins",  8192,  2048, 4, k1_o32l,  k1_mul32,  k1_o32l,  c_nil
    CASE "K1IMULRRS", "ins",  8192,  2048, 4, k1_o32s,  k1_imulrr, k1_o32s,  c_nil
    CASE "K1IMULRRL", "ins",  8192,  2048, 4, k1_o32m,  k1_imulrr, k1_o32m,  c_nil
    CASE "K1IMULI",   "ins",  8192,  2048, 4, k1_o32s,  k1_imuli,  k1_o32s,  c_nil
    CASE "K1DIV8",    "ins",  8192,  2048, 4, k1_d8,    k1_div8,   k1_d8,    c_nil
    CASE "K1DIV16",   "ins",  8192,  2048, 4, k1_d16,   k1_div16,  k1_d16,   c_nil
    CASE "K1DIV32",   "ins",  8192,  2048, 4, k1_d32,   k1_div32,  k1_d32,   c_nil
    CASE "K1SHLCL",   "ins",  32768, 4096, 8, k1_cl5,   k1_shlcl,  c_nil,    c_nil
    CASE "K1SHLI",    "ins",  32768, 4096, 8, c_nil,    k1_shli,   c_nil,    c_nil
    CASE "K1ROLI",    "ins",  32768, 4096, 8, c_nil,    k1_roli,   c_nil,    c_nil
    CASE "K1SHLDI",   "ins",  32768, 4096, 8, c_nil,    k1_shldi,  c_nil,    c_nil
    CASE "K1SHLDCL",  "ins",  32768, 4096, 8, k1_cl5,   k1_shldcl, c_nil,    c_nil
    CASE "K1SHRDI",   "ins",  32768, 4096, 8, c_nil,    k1_shrdi,  c_nil,    c_nil
    CASE "K1BSF0",    "ins",  8192,  2048, 4, k1_b0,    k1_bsf,    k1_b0,    c_nil
    CASE "K1BSF31",   "ins",  8192,  2048, 4, k1_b31,   k1_bsf,    k1_b31,   c_nil
    CASE "K1BSR0",    "ins",  8192,  2048, 4, k1_b0,    k1_bsr,    k1_b0,    c_nil
    CASE "K1BSR31",   "ins",  8192,  2048, 4, k1_b31,   k1_bsr,    k1_b31,   c_nil
    CASE "K1BTRR",    "ins",  32768, 4096, 8, k1_b5,    k1_btrr,   c_nil,    c_nil
    CASE "K1BTSM",    "ins",  16384, 4096, 4, k1_sisc,  k1_btsm,   c_nil,    c_nil
    CASE "K1SETZ",    "ins",  32768, 4096, 8, c_nil,    k1_setz,   c_nil,    c_nil
    CASE "K1MOVZX",   "ins",  32768, 4096, 8, c_nil,    k1_movzx,  c_nil,    c_nil
    CASE "K1MOVSX",   "ins",  32768, 4096, 8, c_nil,    k1_movsx,  c_nil,    c_nil
    CASE "K1XCHGRR",  "ins",  32768, 4096, 8, c_nil,    k1_xchgrr, c_nil,    c_nil
    CASE "K1XCHGRM",  "ins",  16384, 4096, 4, k1_sisc,  k1_xchgrm, c_nil,    c_nil
    CASE "K1XADDRR",  "ins",  32768, 4096, 8, c_nil,    k1_xaddrr, c_nil,    c_nil
    CASE "K1CMPXRR",  "ins",  32768, 4096, 8, c_nil,    k1_cmpxrr, c_nil,    c_nil
    CASE "K1BSWAP",   "ins",  32768, 4096, 8, c_nil,    k1_bswap,  c_nil,    c_nil
    CASE "K1LEAS",    "ins",  32768, 4096, 8, c_nil,    k1_leas,   c_nil,    c_nil
    CASE "K1LEASIB",  "ins",  32768, 4096, 8, c_nil,    k1_leasib, c_nil,    c_nil
    CASE "K1PUSHA",   "pair", 8192,  2048, 4, c_nil,    k1_pusha,  c_nil,    c_nil
    CASE "K1PUSHAD",  "pair", 8192,  2048, 4, c_nil,    k1_pushad, c_nil,    c_nil
    CASE "K1ENTER",   "pair", 8192,  2048, 4, c_nil,    k1_enter,  c_nil,    c_nil
    CASE "K1BOUND",   "ins",  16384, 4096, 4, k1_sibnd, k1_bound,  c_nil,    c_nil
    CASE "K1CMPRR",   "ins",  32768, 4096, 8, c_nil,    k1_cmprr,  c_nil,    c_nil
    CASE "K1JET",     "pair", 32768, 4096, 8, c_nil,    k1_jet,    c_nil,    c_nil
    CASE "K1JNEN",    "pair", 32768, 4096, 8, c_nil,    k1_jnen,   c_nil,    c_nil
    CASE "K1JMPS",    "ins",  32768, 4096, 8, c_nil,    k1_jmps,   c_nil,    c_nil
    CASE "K1CDQ",     "ins",  32768, 4096, 8, c_nil,    k1_cdq,    c_nil,    c_nil
    CASE "K1NEG",     "ins",  32768, 4096, 8, c_nil,    k1_neg,    c_nil,    c_nil
    CASE "K1INCM",    "ins",  16384, 4096, 4, k1_sisc,  k1_incm,   c_nil,    c_nil
    CASE "K1ADDMR",   "ins",  16384, 4096, 4, k1_sisc,  k1_addmr,  c_nil,    c_nil
    CASE "K1STDCLD",  "pair", 32768, 4096, 8, c_nil,    k1_stdcld, c_nil,    c_nil
    CASE "K1LAHF",    "ins",  32768, 4096, 8, c_nil,    k1_lahf,   c_nil,    c_nil
    CASE "K1XLAT",    "ins",  32768, 4096, 8, k1_sixl,  k1_xlat,   c_nil,    c_nil
    CASE "K1LDS",     "ins",  16384, 4096, 4, k1_sifp,  k1_lds,    c_nil,    c_nil
    CASE "K1RCR0",    "ins",  16384, 4096, 4, c_nil,    k1_rcr0,   c_nil,    c_nil
    CASE "K1WCR0",    "pair", 8192,  2048, 4, c_nil,    k1_wcr0,   c_nil,    c_nil
    CASE "K1RDR7",    "ins",  16384, 4096, 4, c_nil,    k1_rdr7,   c_nil,    c_nil
    CASE "K1LIDT",    "ins",  8192,  2048, 4, k1_siidt, k1_lidt,   c_nil,    c_nil
    CASE "K1LGDT",    "ins",  8192,  2048, 4, k1_sigdt, k1_lgdt,   c_nil,    c_nil
    CASE "K1WBINVD",  "ins",  64,    16,   4, c_nil,    k1_wbinvd, c_nil,    c_nil
    ENDTAB
tl_k1i:     .word tab_k1i, 0
tc_k1i:     .asciz "IDTR,GDTR,CR0(rewritten as read)"
nm_k1i:     .asciz "K1I"

/* ------------------------------------------------------------------ /K1S templates
 * Setup: ES = DS = the buffer (zeroed, so REPE CMPSB runs its full count and REPNE SCASB for
 * 0xFF never stops early); the shell step reloads SI, DI and CX before each unit. */
    .irp n, 1, 2, 4, 8, 16, 64, 256
TPL k1s_s\n,    "mov ax, word ptr [buf_seg]; push ds; mov es, ax; mov ds, ax; xor eax, eax; xor si, si; mov di, 0x8000; mov cx, \n"
    .endr
    .irp n, 16, 256
TPL k1s_so\n,   "mov ax, word ptr [buf_seg]; push ds; mov es, ax; mov ds, ax; xor eax, eax; xor si, si; mov di, 0x8001; mov cx, \n"
TPL k1s_sf\n,   "mov ax, word ptr [buf_seg]; push ds; mov es, ax; mov ds, ax; mov al, 0xFF; xor si, si; mov di, 0x8000; mov cx, \n"
    .endr
TPL k1s_sd256,  "mov ax, word ptr [buf_seg]; push ds; mov es, ax; mov ds, ax; xor eax, eax; std; mov si, 0x7FFC; mov di, 0xFFFC; mov cx, 256"
TPL k1s_post,   "cld; pop ds"
    .irp n, 1, 2, 4, 8, 16, 64, 256
TPL k1s_a\n,    "xor si, si; mov di, 0x8000; mov cx, \n"
    .endr
    .irp n, 16, 256
TPL k1s_o\n,    "xor si, si; mov di, 0x8001; mov cx, \n"
    .endr
TPL k1s_d256,   "mov si, 0x7FFC; mov di, 0xFFFC; mov cx, 256"
TPL k1s_movsb,  "rep movsb"
TPL k1s_movsw,  "rep movsw"
TPL k1s_movsd,  "rep movsd"
TPL k1s_stosb,  "rep stosb"
TPL k1s_stosw,  "rep stosw"
TPL k1s_stosd,  "rep stosd"
TPL k1s_lodsb,  "rep lodsb"
TPL k1s_lodsd,  "rep lodsd"
TPL k1s_cmpsb,  "repe cmpsb"
TPL k1s_scasb,  "repne scasb"

/* SROW op, count, n: one row of `rep op` at a count, n units per window. */
    .macro SROW op, cnt, n
    CASE "K1S_\op\()_\cnt", "rep", \n, \n/4, 4, k1s_s\cnt, k1s_\op, k1s_a\cnt, k1s_post, CF_BUF
    .endm

tab_k1s:
    .irp op, movsb, movsd, stosb, stosd, lodsb, lodsd
    SROW \op, 1, 16384
    SROW \op, 2, 16384
    SROW \op, 4, 16384
    SROW \op, 8, 8192
    SROW \op, 16, 8192
    SROW \op, 64, 2048
    SROW \op, 256, 512
    .endr
    SROW movsw, 16, 8192
    SROW movsw, 256, 512
    SROW stosw, 16, 8192
    SROW stosw, 256, 512
    SROW cmpsb, 16, 8192
    SROW cmpsb, 256, 512
    CASE "K1S_scasb_16",   "rep", 8192, 2048, 4, k1s_sf16,  k1s_scasb, k1s_a16,  k1s_post, CF_BUF
    CASE "K1S_scasb_256",  "rep", 512,  128,  4, k1s_sf256, k1s_scasb, k1s_a256, k1s_post, CF_BUF
    CASE "K1S_movsd_o16",  "rep", 8192, 2048, 4, k1s_so16,  k1s_movsd, k1s_o16,  k1s_post, CF_BUF
    CASE "K1S_movsd_o256", "rep", 512,  128,  4, k1s_so256, k1s_movsd, k1s_o256, k1s_post, CF_BUF
    CASE "K1S_movsb_o256", "rep", 512,  128,  4, k1s_so256, k1s_movsb, k1s_o256, k1s_post, CF_BUF
    CASE "K1S_movsd_d256", "rep", 512,  128,  4, k1s_sd256, k1s_movsd, k1s_d256, k1s_post, CF_BUF
    ENDTAB
tl_k1s:     .word tab_k1s, 0
tc_k1s:     .asciz "RAM-buffer"
nm_k1s:     .asciz "K1S"

/* ------------------------------------------------------------------ /K1C templates
 * The chase: ES:DI walks a ring of far pointers built in the buffer (k1c_build) before
 * each row; each unit is one dependent LES. */
TPL k1c_set,    "mov es, word ptr [k1c_seg]; mov di, word ptr [k1c_off]"
TPL k1c_les,    "les di, dword ptr es:[di]"
TPL k1c_sts,    "mov ax, word ptr [buf_seg]; mov es, ax; xor di, di; xor eax, eax"
TPL k1c_st,     "mov dword ptr es:[di], eax"
TPL k1c_st4,    "add di, 4"
TPL k1c_stld,   "mov dword ptr [si], eax; mov ebx, dword ptr [si]"

/* k1c_tab: one row per chase: descriptor, ring bytes (KiB, 0 = see stride bytes x entries),
 * stride bytes, entries (when KiB = 0). */
    .macro CROW tag, kib, stride, ent=0
    .word   901f, \kib, \stride, \ent
    .pushsection .text, 1
901:
    CASE "\tag", "hop", 16384, 4096, 4, k1c_set, k1c_les, c_nil, c_nil, CF_BUF
    .word   0
    .popsection
    .endm

k1c_tab:
    .irp k, 1, 2, 4, 8, 12, 16, 24, 32, 64, 128, 256
    CROW "K1C_SZ\k", \k, 16
    .endr
    .irp s, 4, 8, 16, 32, 64
    CROW "K1C_ST\s", 64, \s
    .endr
    .irp w, 1, 2, 3, 4, 5, 6, 8
    CROW "K1C_W4K_\w", 0, 4096, \w
    .endr
    .irp w, 1, 2, 3, 4, 5, 6, 8
    CROW "K1C_W8K_\w", 0, 8192, \w
    .endr
    .word   0

tab_k1cx:
    CASE "K1C_STORE",  "ins", 16384, 4096, 4, k1c_sts, k1c_st,   k1c_st4, c_nil, CF_BUF | CF_SWEEP
    CASE "K1C_STLD",   "pair", 16384, 4096, 4, k1_sisc, k1c_stld, c_nil,   c_nil
    ENDTAB
tab_k1cu:
    CASE "K1C_UNC1K",  "hop", 4096, 1024, 4, k1c_set, k1c_les, c_nil, c_nil, CF_BUF
    ENDTAB
tl_k1c:     .word tab_k1cx, tab_k1cu, 0
tc_k1c:     .asciz "RAM-buffer CR0.CD(set,restored)"
nm_k1c:     .asciz "K1C"
n_k1cr0:    .asciz "K1CR0"
rs_k1big:   .asciz "ring-over-buffer"

k1_bnd:     .word 0, 10
k1_zero:    .byte 0
    VARS
    .p2align 2
k1_fp:      .word 0, 0
k1_dt:      .word 0, 0, 0, 0
k1c_seg:    .word 0
k1c_off:    .word 0
k1c_cr0:    .long 0
k1c_lim:    .long 0
    ENDVARS

/* k1c_build: EBX = ring bytes, ECX = stride bytes. Writes at every stride step of the
 * buffer's first EBX bytes the far pointer to the next step (the last to the first) and
 * sets k1c_seg:k1c_off to the first. Clobbers EAX, EDX, ESI, EDI. */
k1c_build:
    push    es
    xor     esi, esi
1:  mov     eax, esi
    add     eax, ecx
    cmp     eax, ebx
    jb      2f
    xor     eax, eax
2:  mov     edx, eax                    /* next linear offset -> far pointer */
    shr     edx, 4
    add     dx, word ptr [buf_seg]
    and     ax, 15
    mov     edi, esi
    shr     edi, 4
    add     di, word ptr [buf_seg]
    mov     es, di
    mov     di, si
    and     di, 15
    mov     word ptr es:[di], ax
    mov     word ptr es:[di+2], dx
    add     esi, ecx
    cmp     esi, ebx
    jb      1b
    mov     ax, word ptr [buf_seg]
    mov     word ptr [k1c_seg], ax
    mov     word ptr [k1c_off], 0
    pop     es
    ret

sec_k1i:
    mov     si, offset nm_k1i
    mov     eax, WD_20S * 3
    mov     bx, offset k1i_exit
    call    sec_begin
    mov     word ptr [k1_fp], 0
    mov     word ptr [k1_fp+2], ds
    mov     si, offset tab_k1i
    call    run_list
k1i_exit:
    call    sec_disarm
    call    sec_end
    ret

sec_k1s:
    mov     si, offset nm_k1s
    mov     eax, WD_20S * 3
    mov     bx, offset k1s_exit
    call    sec_begin
    cmp     word ptr [buf_seg], 0       /* zero the buffer's first 64 KiB (run_case skips */
    je      1f                          /* every CF_BUF row without a buffer) */
    push    es
    mov     es, word ptr [buf_seg]
    xor     di, di
    xor     eax, eax
    mov     cx, 0x4000
    rep     stosd
    pop     es
1:  mov     si, offset tab_k1s
    call    run_list
k1s_exit:
    call    sec_disarm
    call    sec_end
    ret

sec_k1c:
    mov     si, offset nm_k1c
    mov     eax, WD_20S * 3
    mov     bx, offset k1c_exit
    call    sec_begin
    mov     dword ptr [k1c_cr0], 0
    movzx   eax, word ptr [buf_paras]   /* the ring limit: the buffer's bytes */
    shl     eax, 4
    mov     dword ptr [k1c_lim], eax
    mov     si, offset k1c_tab
1:  mov     bx, word ptr [si]
    test    bx, bx
    jz      4f
    cmp     word ptr [buf_seg], 0
    je      3f                          /* run_case reports the missing buffer */
    movzx   ebx, word ptr [si+2]        /* KiB */
    shl     ebx, 10
    movzx   ecx, word ptr [si+4]        /* stride */
    test    ebx, ebx
    jnz     2f
    movzx   eax, word ptr [si+6]        /* entries x stride */
    mov     ebx, ecx
    imul    ebx, eax
2:  cmp     ebx, dword ptr [k1c_lim]
    jbe     7f
    push    si
    mov     si, offset rs_k1big
    call    skip_line
    pop     si
    jmp     5f
7:
    push    si
    call    k1c_build
    pop     si
3:  push    si
    mov     si, word ptr [si]
    call    run_case
    pop     si
5:  add     si, 8
    jmp     1b
4:  mov     si, offset tab_k1cx
    call    run_list
    /* uncached reads: the 1 KiB ring with CR0.CD set and the cache flushed, CR0 put back */
    cmp     word ptr [buf_seg], 0
    je      6f
    mov     ebx, 1024
    mov     ecx, 16
    call    k1c_build
    cli
    mov     eax, cr0
    mov     dword ptr [k1c_cr0], eax
    or      eax, 0x40000000
    mov     cr0, eax
    wbinvd
    sti
6:  mov     si, offset tab_k1cu
    call    run_list
k1c_exit:
    call    sec_disarm
    mov     eax, dword ptr [k1c_cr0]    /* CR0 back, also after a watchdog abort */
    test    eax, eax
    jz      8f
    cli
    mov     cr0, eax
    wbinvd
    sti
    mov     dword ptr [k1c_cr0], 0
    mov     si, offset n_k1cr0
    mov     edx, cr0
    mov     cx, 0x0208
    mov     bl, 3
    call    rs_line
8:  call    sec_end
    ret
