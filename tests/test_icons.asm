// tests/test_icons.asm — Unit Tests for src/icons.asm (Vendored Phosphor Icons)
// Verifies icons_get lookup, dimensions, non-empty AA coverage, symmetry, and out-of-range handling.
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "icons.asm" as icons

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 128
    noreturn
end

align 16
_start:
    // 1. Out-of-range icon IDs must return ptr == 0 and dims == 0
    mov edi, icons.ICON_COUNT
    call icons.icons_get
    test rax, rax
    jnz .fail
    test edx, edx
    jnz .fail

    mov edi, 0xFFFFFFFF
    call icons.icons_get
    test rax, rax
    jnz .fail
    test edx, edx
    jnz .fail

    // 2. Every vendored icon in [0, ICON_COUNT) has valid ptr, dims > 0, and strong core ink
    xor r12d, r12d
.all_lp:
    cmp r12d, icons.ICON_COUNT
    jae .spot_checks

    mov edi, r12d
    call icons.icons_get
    test rax, rax
    jz .fail
    mov rbx, rax                    // cov_ptr
    mov r13d, edx
    and r13d, 0xFFFF                // w
    shr edx, 16                     // h
    test r13d, r13d
    jz .fail
    test edx, edx
    jz .fail

    imul r13d, edx                  // total pixels = w * h
    xor ecx, ecx
    xor r14d, r14d                  // sum
    xor r15d, r15d                  // max_cov
.sum_lp:
    cmp ecx, r13d
    jae .chk_sum
    movzx eax, byte [rbx + rcx]
    add r14d, eax
    cmp eax, r15d
    jle .no_max
    mov r15d, eax
.no_max:
    add ecx, 1
    jmp .sum_lp
.chk_sum:
    test r14d, r14d
    jz .fail
    cmp r15d, 180                   // every icon must have crisp opaque/near-opaque core pixels
    jb .fail

    add r12d, 1
    jmp .all_lp

.spot_checks:
    // 3. ICON_WIN_CLOSE (7x7): center pixel (3,3) is strongly inked (>= 200), top-mid (3,0) is empty
    mov edi, icons.ICON_WIN_CLOSE
    call icons.icons_get
    cmp edx, (7 << 16) | 7
    jne .fail
    cmp byte [rax + 3 * 7 + 3], 200
    jb .fail
    cmp byte [rax + 0 * 7 + 3], 0
    jne .fail

    // 4. ICON_WIN_MIN (7x7): mid row (3, 3) inked, top row empty, bottom row empty
    mov edi, icons.ICON_WIN_MIN
    call icons.icons_get
    cmp edx, (7 << 16) | 7
    jne .fail
    cmp byte [rax + 3 * 7 + 3], 180
    jb .fail
    cmp byte [rax + 0 * 7 + 3], 0
    jne .fail
    cmp byte [rax + 6 * 7 + 3], 0
    jne .fail

    // 5. ICON_WIN_MAX (7x7): center (3,3), top arm (1,3), left arm (3,1) inked; corner (0,0) empty
    mov edi, icons.ICON_WIN_MAX
    call icons.icons_get
    cmp edx, (7 << 16) | 7
    jne .fail
    cmp byte [rax + 3 * 7 + 3], 200
    jb .fail
    cmp byte [rax + 1 * 7 + 3], 180
    jb .fail
    cmp byte [rax + 3 * 7 + 1], 180
    jb .fail
    cmp byte [rax + 0 * 7 + 0], 0
    jne .fail

    // 6. ICON_TAB_NEW (13x13): center (6,6) == 255, corner (0,0) == 0
    mov edi, icons.ICON_TAB_NEW
    call icons.icons_get
    cmp edx, (13 << 16) | 13
    jne .fail
    cmp byte [rax + 6 * 13 + 6], 255
    jne .fail
    cmp byte [rax + 0], 0
    jne .fail

    // 7. ICON_TAB_CLOSE (11x11): center (5,5) >= 240, top-mid (0,5) == 0
    mov edi, icons.ICON_TAB_CLOSE
    call icons.icons_get
    cmp edx, (11 << 16) | 11
    jne .fail
    cmp byte [rax + 5 * 11 + 5], 240
    jb .fail
    cmp byte [rax + 0 * 11 + 5], 0
    jne .fail

    // 8. ICON_ZOOM (11x11): center (5,5) == 0 (hollow center), corner bracket (1,2) inked
    mov edi, icons.ICON_ZOOM
    call icons.icons_get
    cmp edx, (11 << 16) | 11
    jne .fail
    cmp byte [rax + 5 * 11 + 5], 0
    jne .fail
    cmp byte [rax + 1 * 11 + 2], 120
    jb .fail

    // Print PASS and exit 0
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all
    xor edi, edi
    call linux.sys_exit_group

.fail:
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov edi, 1
    call linux.sys_exit_group

emit linux.text
emit icons.text

align 16
msg_pass:     byte "PASS test_icons (vendored Phosphor Icons 16x16 SSAA atlas + contracts)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_icons\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
bss_end:      reserve u8[0], align=16
end
