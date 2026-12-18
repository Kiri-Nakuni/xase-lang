/*
 * SPDX-License-Identifier: MIT OR Apache-2.0 OR Zlib
 * Copyright (c) 2026 The Xase contributors
 * https://github.com/Kiri-Nakuni/xase-lang
 *
 * LICENSE NOTICE
 * [English] Free to use, including in commercial games. Choose any one of the MIT,
 *   Apache-2.0, or zlib licenses and follow its terms. If unsure, choose zlib: no
 *   credit is required in your game. Do not remove this notice from the source.
 * [日本語] 商用のゲームでも無料で使えます。MIT、Apache-2.0、zlib のどれか1つを選び、
 *   その条件に従ってください。迷ったら zlib を選べば、ゲーム内のクレジット表記は不要です。
 *   ソースコードからこの告知を消さないでください。
 * [简体中文] 可免费使用，包括用于商业游戏。请从 MIT、Apache-2.0、zlib 中任选一个许可证，
 *   并遵守其条款。如果不确定，可选择 zlib：无需在游戏中署名。请勿从源代码中删除本声明。
 * [한국어] 상업용 게임에서도 무료로 사용할 수 있습니다. MIT, Apache-2.0, zlib 중 하나를 골라
 *   그 조건을 따라 주세요. 잘 모르겠다면 zlib을 고르세요. 게임 안에 크레딧을 표시하지 않아도
 *   됩니다. 소스 코드에서 이 고지를 삭제하지 마세요.
 *
 * The full license texts prevail over this summary: LICENSE-MIT, LICENSE-APACHE, LICENSE-ZLIB.
 */
/*
 * Xase 参照実装の中核を、x86-64 のアセンブリで手書きしたもの。
 * c/xase.h の関数をそのまま実装し、c/xase.c の代わりにリンクして使う。
 *
 * - Linux などの System V 呼び出し規約に従う。Windows では使えない。
 * - c/xase.c と同じ手順で処理する。関数の名前と分け方も c/xase.c に合わせてあり、
 *   各関数の前に、対応する C の処理と、引数と戻り値のレジスターを書いてある。
 * - メモリーを確保しない。書き込むのは、スタックと、呼び出し側が渡した領域だけ。
 *
 * 内部の関数の約束:
 * - 引数と戻り値は System V と同じレジスターで受け渡す。2つ以上を返すときは、関数ごとに書く。
 * - rax、rcx、rdx、rsi、rdi、r8〜r11 は、呼ぶと壊れる。
 * - 本文の解析中は、rbx が常に解析の状態(parser)を指す。
 * - 外部の関数(値の問い合わせと要素の通知)は get_value と send からだけ呼び、
 *   そこでスタックを16バイトにそろえる。ほかの内部の関数は、そろえなくてよい。
 */
	.intel_syntax noprefix

// ---- c/xase.h の値 ----

#define XASE_MAX_RANGES 16

#define XASE_OK 0
#define XASE_END 1
#define XASE_STOPPED 2
#define XASE_E_FENCE_UNCLOSED 4
#define XASE_E_FENCE_FORM 5
#define XASE_E_KEY 6
#define XASE_E_ESCAPE 7
#define XASE_E_BRACE 8
#define XASE_E_RUBY_EMPTY 9
#define XASE_E_PLAIN 10
#define XASE_E_TCY 11
#define XASE_E_EM_EMPTY 12
#define XASE_E_EM_UNCLOSED 13
#define XASE_E_EM_CROSSED 14
#define XASE_E_EM_NESTED 15
#define XASE_E_RANGE_FORM 16
#define XASE_E_RANGE_UNCLOSED 17
#define XASE_E_RANGE_UNOPENED 18
#define XASE_E_RANGE_NESTED 19
#define XASE_E_RESERVED 20
#define XASE_E_PAGE 21
#define XASE_E_RANGE_LIMIT 22

#define XASE_UNDEFINED 0
#define XASE_MARKUP 1
#define XASE_LITERAL 2

#define XASE_TEXT 0
#define XASE_BREAK 1
#define XASE_VAR 2
#define XASE_EM_BEGIN 3
#define XASE_EM_END 4
#define XASE_STRONG_BEGIN 5
#define XASE_STRONG_END 6
#define XASE_TCY_BEGIN 7
#define XASE_TCY_END 8
#define XASE_RANGE_BEGIN 9
#define XASE_RANGE_END 10
#define XASE_RUBY_BEGIN 11
#define XASE_RUBY_READING 12
#define XASE_RUBY_NEXT 13
#define XASE_RUBY_END 14
#define XASE_WARN_RUBY_COUNT 15
#define XASE_WARN_VALUE 16

// xase_block
#define B_KEY_P 0
#define B_KEY_N 8
#define B_BODY_P 16
#define B_BODY_N 24
#define B_HEAD_P 32
#define B_HEAD_N 40
#define B_SECTION 48
#define B_BEGIN 56
#define B_END 64
#define B_LINE 72

// xase_scanner
#define SC_P 0
#define SC_N 8
#define SC_POS 16
#define SC_LINE 24
#define SC_ERR 32
#define SC_ST 40
#define SC_SIZE 48

// xase_pages
#define PG_P 0
#define PG_N 8
#define PG_POS 16
#define PG_STARTED 24

// xase_event
#define EV_TYPE 0
#define EV_TEXT_P 8
#define EV_TEXT_N 16
#define EV_OFFSET 24
#define EV_SIZE 32

// ---- 内部の構造 ----

// コードブロックの区切り(c/xase.c の fence)
#define FN_INDENT 0
#define FN_CH 8
#define FN_COUNT 16
#define FN_INFO 24
#define FN_END 32
#define FN_SIZE 40

// 文中の予約記法の状態(inline_state)
#define Q_DONE 0
#define Q_DEPTH 8
#define Q_LABEL 16
#define Q_NOGT 17
#define Q_SIZE 24

// 原稿の1ページ、または値ひとつ(frag)
#define F_S 0
#define F_N 8
#define F_UP 16
#define F_UPPOS 24
#define F_LS 32
#define F_EM 33
#define F_STRONG 34
#define F_Q 40
#define F_SIZE 64

// 解析の状態(parser)。本文の解析中は rbx が指す
#define P_LOOKUP 0
#define P_LUSER 8
#define P_SINK 16
#define P_SUSER 24
#define P_STOPPED 32
#define P_PEND_P 40
#define P_PEND_N 48
#define P_PEND_OFF 56
#define P_RANGE 64
#define P_RANGES 192
#define P_SIZE 208

// ルビと縦中横の中を1文字ずつ読む状態(plain_iter)と、取り出したもの
#define IT_S 0
#define IT_I 8
#define IT_END 16
#define IT_CTX 24
#define IT_INV 28
#define IT_LIT 29
#define IT_ANY 30
#define IT_JOIN 31
#define IT_VP 32
#define IT_VN 40
#define IT_VI 48
#define IT_OUTP 56
#define IT_OUTN 64
#define IT_START 72
#define IT_SIZE 80

#define IT_END_KIND 0
#define IT_CHAR 1
#define IT_VAR 2

#define CTX_RUBY 0
#define CTX_TCY 1

// 文字の種類(ctype の各ビット)
#define CT_WS 1
#define CT_DIGIT 2
#define CT_ALPHA 4
#define CT_IDENT 8
#define CT_PUNCT 16
#define CT_SPECIAL 32		// 本文の解析で、普通の文字として読めないもの

// "xase" の4バイトを、リトルエンディアンの dword として比べる
#define XASE_DWORD 0x65736178

// 文字の種類を調べ、フラグに結果を入れる。idx は 0〜255 の値を入れた64ビットレジスター。r11 を壊す
	.macro ISCLASS idx, mask
	lea r11, [rip + ctype]
	test byte ptr [r11 + \idx], \mask
	.endm

	.section .rodata

ctype:
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 32, 0, 0, 32, 0, 0	// 0x00
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0x10
	.byte 1, 16, 16, 16, 16, 16, 16, 16, 16, 16, 48, 16, 16, 24, 24, 16	// 0x20
	.byte 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 16, 16, 48, 16, 16, 16	// 0x30
	.byte 16, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12	// 0x40
	.byte 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 48, 48, 48, 48, 24	// 0x50
	.byte 48, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12	// 0x60
	.byte 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 48, 16, 48, 16, 0	// 0x70
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0x80
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0x90
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xA0
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xB0
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xC0
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xD0
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xE0
	.byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0	// 0xF0

// 直前の文字に付き、ルビの文字数に数えないもの(is_extender)。下限と上限の組で、0, 0 で終わる
extenders:
	.long 0x0300, 0x036F
	.long 0x1AB0, 0x1AFF
	.long 0x1DC0, 0x1DFF
	.long 0x200D, 0x200D
	.long 0x20D0, 0x20FF
	.long 0x3099, 0x309A
	.long 0xFE00, 0xFE0F
	.long 0xFE20, 0xFE2F
	.long 0x1F3FB, 0x1F3FF
	.long 0xE0020, 0xE007F
	.long 0xE0100, 0xE01EF
	.long 0, 0

space:
	.byte ' '

// 本文の解析で、普通の文字として読めないもの(CT_SPECIAL)。SSE2 で16バイトずつ比べるため、
// 1種類を16個ずつ並べてある
	.balign 16
specials:
	.fill 16, 1, 10		// LF
	.fill 16, 1, 13		// CR
	.fill 16, 1, '\\'
	.fill 16, 1, '*'
	.fill 16, 1, '^'
	.fill 16, 1, '{'
	.fill 16, 1, '}'
	.fill 16, 1, '`'
	.fill 16, 1, '<'
	.fill 16, 1, '['
	.fill 16, 1, ']'

	.text

// ======== 文字 ========

// decode: s[i] から1文字を読む。不正なら1バイトを1文字とみなす。
// rdi = s, rsi = n, rdx = i → rax = バイト数, rdx = コードポイント, rcx = 正しければ 1
decode:
	lea r11, [rdi + rdx]		// r11 = &s[i]
	movzx eax, byte ptr [r11]	// eax = 先頭のバイト
	mov r8d, eax			// 不正なときは、先頭のバイトをコードポイントとして返す
	cmp eax, 0x80
	jb .Ldecode_ascii
	cmp eax, 0xC2
	jb .Ldecode_bad
	cmp eax, 0xDF
	jbe .Ldecode_2
	cmp eax, 0xEF
	jbe .Ldecode_3
	cmp eax, 0xF4
	jbe .Ldecode_4
	jmp .Ldecode_bad
.Ldecode_2:
	mov r9d, 2			// r9 = バイト数
	and eax, 0x1F
	mov r10d, 0x80			// r10 = この長さで表せる最小の値
	jmp .Ldecode_tail
.Ldecode_3:
	mov r9d, 3
	and eax, 0x0F
	mov r10d, 0x800
	jmp .Ldecode_tail
.Ldecode_4:
	mov r9d, 4
	and eax, 0x07
	mov r10d, 0x10000
.Ldecode_tail:
	sub rsi, rdx			// rsi = 残りのバイト数
	cmp rsi, r9
	jb .Ldecode_bad
	mov ecx, 1			// rcx = 何バイト目か
.Ldecode_next:
	cmp rcx, r9
	jae .Ldecode_check
	movzx esi, byte ptr [r11 + rcx]
	mov edx, esi
	and edx, 0xC0
	cmp edx, 0x80			// 続きのバイトは 10xxxxxx
	jne .Ldecode_bad
	shl eax, 6
	and esi, 0x3F
	or eax, esi
	inc rcx
	jmp .Ldecode_next
.Ldecode_check:
	cmp eax, r10d			// 必要以上に長い表し方
	jb .Ldecode_bad
	cmp eax, 0x10FFFF
	ja .Ldecode_bad
	mov edx, eax
	sub edx, 0xD800			// サロゲート(U+D800〜DFFF)
	cmp edx, 0x7FF
	jbe .Ldecode_bad
	mov edx, eax
	mov rax, r9
	mov ecx, 1
	ret
.Ldecode_ascii:
	mov edx, eax
	mov eax, 1
	mov ecx, 1
	ret
.Ldecode_bad:
	mov edx, r8d
	mov eax, 1
	xor ecx, ecx
	ret

// is_extender: 直前の文字に付き、ルビの文字数に数えないもの。
// edi = コードポイント → eax
is_extender:
	cmp edi, 0x0300			// ASCII とラテン文字
	jb .Lext_no
	cmp edi, 0x3099			// かなの大半と漢字(U+309B〜FDFF)
	jb .Lext_table
	cmp edi, 0x309A
	jbe .Lext_yes
	cmp edi, 0xFE00
	jb .Lext_no
.Lext_table:
	lea rcx, [rip + extenders]
.Lext_next:
	mov eax, dword ptr [rcx]	// 下限
	mov edx, dword ptr [rcx + 4]	// 上限
	test edx, edx
	jz .Lext_no
	cmp edi, eax
	jb .Lext_skip
	cmp edi, edx
	jbe .Lext_yes
.Lext_skip:
	add rcx, 8
	jmp .Lext_next
.Lext_yes:
	mov eax, 1
	ret
.Lext_no:
	xor eax, eax
	ret

// xase_str xase_skip_bom(xase_str s)
// rdi = p, rsi = n → rax = p, rdx = n
	.globl xase_skip_bom
	.type xase_skip_bom, @function
xase_skip_bom:
	mov rax, rdi
	mov rdx, rsi
	cmp rsi, 3
	jb .Lbom_done
	cmp byte ptr [rdi], 0xEF
	jne .Lbom_done
	cmp byte ptr [rdi + 1], 0xBB
	jne .Lbom_done
	cmp byte ptr [rdi + 2], 0xBF
	jne .Lbom_done
	add rax, 3
	sub rdx, 3
.Lbom_done:
	ret

// bool xase_utf8_valid(xase_str s, size_t *off)
// rdi = p, rsi = n, rdx = off → eax
	.globl xase_utf8_valid
	.type xase_utf8_valid, @function
xase_utf8_valid:
	push rbx
	push r12
	push r13
	push r14
	mov rbx, rdi			// s
	mov r12, rsi			// n
	mov r13, rdx			// off
	xor r14d, r14d			// i
.Lvalid_next:
	cmp r14, r12
	jae .Lvalid_yes
	mov rdi, rbx
	mov rsi, r12
	mov rdx, r14
	call decode
	test ecx, ecx			// 不正な並び
	jz .Lvalid_no
	test edx, edx			// NUL
	jz .Lvalid_no
	add r14, rax
	jmp .Lvalid_next
.Lvalid_no:
	test r13, r13
	jz .Lvalid_no_off
	mov [r13], r14
.Lvalid_no_off:
	xor eax, eax
	jmp .Lvalid_ret
.Lvalid_yes:
	mov eax, 1
.Lvalid_ret:
	pop r14
	pop r13
	pop r12
	pop rbx
	ret

// ======== 原稿 ========

// line_end: pos から始まる行の、改行を除いた終わりと、次の行の位置。
// rdi = s, rsi = n, rdx = pos → rax = 終わり, rdx = 次の行
line_end:
	mov rax, rdx
.Lle_scan:
	cmp rax, rsi
	jae .Lle_eof
	cmp byte ptr [rdi + rax], 10
	je .Lle_lf
	inc rax
	jmp .Lle_scan
.Lle_eof:
	mov rcx, rax			// 最後の行。次の行も終わりを指す
	mov rdx, rcx
	ret
.Lle_lf:
	lea rcx, [rax + 1]
	cmp rax, rdx			// 行が空でなく、LF の前が CR なら、CR も除く
	jbe .Lle_done
	cmp byte ptr [rdi + rax - 1], 13
	jne .Lle_done
	dec rax
.Lle_done:
	mov rdx, rcx
	ret

// is_blank: [b, e) が空白だけなら真。
// rdi = s, rsi = b, rdx = e → eax
is_blank:
	cmp rsi, rdx
	jae .Lblank_yes
	movzx eax, byte ptr [rdi + rsi]
	cmp al, ' '
	je .Lblank_next
	cmp al, 9
	jne .Lblank_no
.Lblank_next:
	inc rsi
	jmp is_blank
.Lblank_yes:
	mov eax, 1
	ret
.Lblank_no:
	xor eax, eax
	ret

// info_is_xase: 区切りの後ろが "xase" で始まり、その後が終わりか空白なら真。
// rdi = s, rsi = fence → eax。rax、r10、r11 だけを壊す
info_is_xase:
	mov r10, [rsi + FN_INFO]
	mov r11, [rsi + FN_END]
	sub r11, r10			// r11 = 後ろの文字数
	cmp r11, 4
	jb .Linfo_no
	cmp dword ptr [rdi + r10], XASE_DWORD
	jne .Linfo_no
	cmp r11, 4
	je .Linfo_yes
	movzx eax, byte ptr [rdi + r10 + 4]
	cmp al, ' '
	je .Linfo_yes
	cmp al, 9
	je .Linfo_yes
.Linfo_no:
	xor eax, eax
	ret
.Linfo_yes:
	mov eax, 1
	ret

// read_fence: [b, e) がコードブロックの区切りなら真にし、fence に内容を入れる。
// rdi = s, rsi = b, rdx = e, rcx = fence → eax
read_fence:
	xor r8d, r8d			// r8 = 字下げの幅。タブは4と数える
.Lrf_indent:
	cmp rsi, rdx
	jae .Lrf_no
	movzx eax, byte ptr [rdi + rsi]
	cmp al, ' '
	je .Lrf_space
	cmp al, 9
	jne .Lrf_mark
	add r8, 4
	inc rsi
	jmp .Lrf_indent
.Lrf_space:
	inc r8
	inc rsi
	jmp .Lrf_indent
.Lrf_mark:
	cmp al, '`'
	je .Lrf_fence
	cmp al, '~'
	jne .Lrf_no
.Lrf_fence:
	mov [rcx + FN_INDENT], r8
	mov byte ptr [rcx + FN_CH], al
	mov r9, rsi			// r9 = k
.Lrf_run:
	cmp r9, rdx
	jae .Lrf_run_end
	cmp byte ptr [rdi + r9], al
	jne .Lrf_run_end
	inc r9
	jmp .Lrf_run
.Lrf_run_end:
	mov r10, r9
	sub r10, rsi
	mov [rcx + FN_COUNT], r10
	cmp r10, 3
	jb .Lrf_no
.Lrf_skip_ws:				// 後ろの空白を飛ばす
	cmp r9, rdx
	jae .Lrf_trim
	movzx r10d, byte ptr [rdi + r9]
	cmp r10b, ' '
	je .Lrf_skip_ws_next
	cmp r10b, 9
	jne .Lrf_trim
.Lrf_skip_ws_next:
	inc r9
	jmp .Lrf_skip_ws
.Lrf_trim:				// 行末の空白を除く
	cmp rdx, r9
	jbe .Lrf_info
	movzx r10d, byte ptr [rdi + rdx - 1]
	cmp r10b, ' '
	je .Lrf_trim_next
	cmp r10b, 9
	jne .Lrf_info
.Lrf_trim_next:
	dec rdx
	jmp .Lrf_trim
.Lrf_info:
	mov [rcx + FN_INFO], r9
	mov [rcx + FN_END], rdx
	// CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
	// 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
	cmp al, '`'
	jne .Lrf_yes
	mov rsi, rcx
	call info_is_xase		// r9 と rdx は壊さない
	test eax, eax
	jnz .Lrf_yes
.Lrf_backquote:
	cmp r9, rdx
	jae .Lrf_yes
	cmp byte ptr [rdi + r9], '`'
	je .Lrf_no
	inc r9
	jmp .Lrf_backquote
.Lrf_yes:
	mov eax, 1
	ret
.Lrf_no:
	xor eax, eax
	ret

// closes: fence が open を閉じる行なら真。strict なら字下げを認めない。
// rdi = fence, rsi = open, edx = strict → eax
closes:
	mov al, [rdi + FN_CH]
	cmp al, [rsi + FN_CH]
	jne .Lcloses_no
	mov rax, [rdi + FN_COUNT]
	cmp rax, [rsi + FN_COUNT]
	jb .Lcloses_no
	mov rax, [rdi + FN_INFO]
	cmp rax, [rdi + FN_END]
	jne .Lcloses_no
	mov ecx, 3
	test edx, edx
	jz .Lcloses_indent
	xor ecx, ecx
.Lcloses_indent:
	cmp [rdi + FN_INDENT], rcx
	ja .Lcloses_no
	mov eax, 1
	ret
.Lcloses_no:
	xor eax, eax
	ret

// is_heading: 見出しの行なら真。
// rdi = s, rsi = b, rdx = e → eax。rax、rcx、r8 だけを壊す
is_heading:
	mov rcx, rsi
.Lhead_space:
	cmp rcx, rdx
	jae .Lhead_hash
	cmp byte ptr [rdi + rcx], ' '
	jne .Lhead_hash
	inc rcx
	jmp .Lhead_space
.Lhead_hash:
	mov rax, rcx
	sub rax, rsi
	cmp rax, 3
	ja .Lhead_no
	mov r8, rcx
.Lhead_hash_next:
	cmp r8, rdx
	jae .Lhead_count
	cmp byte ptr [rdi + r8], '#'
	jne .Lhead_count
	inc r8
	jmp .Lhead_hash_next
.Lhead_count:
	mov rax, r8
	sub rax, rcx
	cmp rax, 1
	jb .Lhead_no
	cmp rax, 6
	ja .Lhead_no
	cmp r8, rdx
	je .Lhead_yes
	movzx eax, byte ptr [rdi + r8]
	cmp al, ' '
	je .Lhead_yes
	cmp al, 9
	je .Lhead_yes
.Lhead_no:
	xor eax, eax
	ret
.Lhead_yes:
	mov eax, 1
	ret

// void xase_scan_init(xase_scanner *sc, xase_str src)
// rdi = sc, rsi = p, rdx = n
	.globl xase_scan_init
	.type xase_scan_init, @function
xase_scan_init:
	mov [rdi + SC_P], rsi
	mov [rdi + SC_N], rdx
	mov qword ptr [rdi + SC_POS], 0
	mov qword ptr [rdi + SC_LINE], 1
	mov qword ptr [rdi + SC_ERR], 0
	mov dword ptr [rdi + SC_ST], XASE_OK
	ret

// xase_status xase_scan_next(xase_scanner *sc, xase_block *out)
// rdi = sc, rsi = out → eax
#define SN_OUT 0
#define SN_HP 8			// 区間内の最後の見出し
#define SN_HN 16
#define SN_NEXT 24		// 今の行の次の行
#define SN_E 32			// 今の行の終わり
#define SN_XASE 40		// 開始行が xase か
#define SN_Q 48			// 終了行を探している行
#define SN_QLINE 56
#define SN_QNEXT 64
#define SN_F 72			// 開始行の区切り
#define SN_C 112		// 終了行の候補の区切り
#define SN_SIZE 152
	.globl xase_scan_next
	.type xase_scan_next, @function
xase_scan_next:
	push rbp
	mov rbp, rsp
	push rbx
	push r12
	push r13
	push r14
	push r15
	sub rsp, SN_SIZE
	mov rbx, rdi			// rbx = sc
	mov [rsp + SN_OUT], rsi
	mov eax, [rbx + SC_ST]		// 誤りの後は進まず、同じ誤りを返す
	test eax, eax
	jnz .Lsn_ret
	mov r12, [rbx + SC_P]		// r12 = s
	mov r13, [rbx + SC_N]		// r13 = n
	mov r14, [rbx + SC_POS]		// r14 = pos
	mov r15, [rbx + SC_LINE]	// r15 = line
	mov qword ptr [rsp + SN_HP], 0
	mov qword ptr [rsp + SN_HN], 0

.Lsn_line:
	cmp r14, r13
	jae .Lsn_end
	mov rdi, r12
	mov rsi, r13
	mov rdx, r14
	call line_end
	mov [rsp + SN_E], rax
	mov [rsp + SN_NEXT], rdx
	mov rdi, r12
	mov rsi, r14
	mov rdx, rax
	lea rcx, [rsp + SN_F]
	call read_fence
	test eax, eax
	jnz .Lsn_fence
	mov rdi, r12			// 区切りでない行。見出しなら控える
	mov rsi, r14
	mov rdx, [rsp + SN_E]
	call is_heading
	test eax, eax
	jz .Lsn_skip
	lea rax, [r12 + r14]
	mov [rsp + SN_HP], rax
	mov rax, [rsp + SN_NEXT]
	sub rax, r14
	mov [rsp + SN_HN], rax
.Lsn_skip:
	mov r14, [rsp + SN_NEXT]
	inc r15
	jmp .Lsn_line

.Lsn_fence:
	mov rdi, r12
	lea rsi, [rsp + SN_F]
	call info_is_xase
	mov [rsp + SN_XASE], rax
	test eax, eax			// xase ブロックは、字下げも ~~~ も誤り
	jz .Lsn_indent
	cmp qword ptr [rsp + SN_F + FN_INDENT], 0
	jne .Lsn_e_form
	cmp byte ptr [rsp + SN_F + FN_CH], '`'
	jne .Lsn_e_form
.Lsn_indent:
	cmp qword ptr [rsp + SN_F + FN_INDENT], 3	// 字下げによるコードの一部
	ja .Lsn_skip
	mov rax, [rsp + SN_NEXT]
	mov [rsp + SN_Q], rax
	lea rax, [r15 + 1]
	mov [rsp + SN_QLINE], rax

.Lsn_close:				// 終了行を探す
	mov rdx, [rsp + SN_Q]
	cmp rdx, r13
	jae .Lsn_e_unclosed
	mov rdi, r12
	mov rsi, r13
	call line_end
	mov [rsp + SN_QNEXT], rdx
	mov rdi, r12
	mov rsi, [rsp + SN_Q]
	mov rdx, rax
	lea rcx, [rsp + SN_C]
	call read_fence
	test eax, eax
	jz .Lsn_close_next
	lea rdi, [rsp + SN_C]
	lea rsi, [rsp + SN_F]
	mov rdx, [rsp + SN_XASE]
	call closes
	test eax, eax
	jz .Lsn_close_next
	cmp qword ptr [rsp + SN_XASE], 0
	jne .Lsn_block
	mov r14, [rsp + SN_QNEXT]	// メモのコードブロックを飛ばした
	mov r15, [rsp + SN_QLINE]
	inc r15
	jmp .Lsn_line
.Lsn_close_next:
	mov rax, [rsp + SN_QNEXT]
	mov [rsp + SN_Q], rax
	inc qword ptr [rsp + SN_QLINE]
	jmp .Lsn_close

.Lsn_block:				// xase ブロック。キーを調べる
	mov rcx, [rsp + SN_F + FN_INFO]
	add rcx, 4			// rcx = キーの始まり
	mov r8, [rsp + SN_F + FN_END]	// r8 = キーの終わり
.Lsn_key_ws:
	cmp rcx, r8
	jae .Lsn_key_check
	movzx eax, byte ptr [r12 + rcx]
	ISCLASS rax, CT_WS
	jz .Lsn_key_check
	inc rcx
	jmp .Lsn_key_ws
.Lsn_key_check:
	cmp rcx, r8			// キーがない
	je .Lsn_e_key
	mov r9, rcx
.Lsn_key_char:
	cmp r9, r8
	jae .Lsn_key_ok
	movzx eax, byte ptr [r12 + r9]
	ISCLASS rax, CT_WS | CT_IDENT
	jz .Lsn_e_key
	inc r9
	jmp .Lsn_key_char
.Lsn_key_ok:
	mov rdi, [rsp + SN_OUT]
	lea rax, [r12 + rcx]
	mov [rdi + B_KEY_P], rax
	mov rax, r8
	sub rax, rcx
	mov [rdi + B_KEY_N], rax
	mov rax, [rsp + SN_Q]		// 本文の終わり。最後の改行は含めない
	mov rdx, [rsp + SN_NEXT]	// 本文の始まり
	cmp rax, rdx
	jbe .Lsn_body
	dec rax
	cmp rax, rdx
	jbe .Lsn_body
	cmp byte ptr [r12 + rax - 1], 13
	jne .Lsn_body
	dec rax
.Lsn_body:
	lea rcx, [r12 + rdx]
	mov [rdi + B_BODY_P], rcx
	sub rax, rdx
	mov [rdi + B_BODY_N], rax
	mov rax, [rsp + SN_HP]
	mov [rdi + B_HEAD_P], rax
	mov rax, [rsp + SN_HN]
	mov [rdi + B_HEAD_N], rax
	mov rax, [rbx + SC_POS]
	mov [rdi + B_SECTION], rax
	mov [rdi + B_BEGIN], r14
	mov rax, [rsp + SN_QNEXT]
	mov [rdi + B_END], rax
	mov [rbx + SC_POS], rax
	mov [rdi + B_LINE], r15
	mov rax, [rsp + SN_QLINE]
	inc rax
	mov [rbx + SC_LINE], rax
	mov eax, XASE_OK
	jmp .Lsn_ret

.Lsn_e_form:
	mov eax, XASE_E_FENCE_FORM
	jmp .Lsn_fail
.Lsn_e_unclosed:
	mov eax, XASE_E_FENCE_UNCLOSED
	jmp .Lsn_fail
.Lsn_e_key:
	mov eax, XASE_E_KEY
.Lsn_fail:
	mov [rbx + SC_ST], eax
	mov [rbx + SC_ERR], r15
	jmp .Lsn_ret
.Lsn_end:
	mov eax, XASE_END
.Lsn_ret:
	add rsp, SN_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbx
	pop rbp
	ret

// bool xase_key_next(xase_str key, size_t *pos, xase_str *word)
// rdi = p, rsi = n, rdx = pos, rcx = word → eax
	.globl xase_key_next
	.type xase_key_next, @function
xase_key_next:
	mov rax, [rdx]			// rax = i
.Lkn_ws:
	cmp rax, rsi
	jae .Lkn_begin
	movzx r8d, byte ptr [rdi + rax]
	cmp r8b, ' '
	je .Lkn_ws_next
	cmp r8b, 9
	jne .Lkn_begin
.Lkn_ws_next:
	inc rax
	jmp .Lkn_ws
.Lkn_begin:
	mov r9, rax			// r9 = 語の始まり
.Lkn_word:
	cmp rax, rsi
	jae .Lkn_end
	movzx r8d, byte ptr [rdi + rax]
	cmp r8b, ' '
	je .Lkn_end
	cmp r8b, 9
	je .Lkn_end
	inc rax
	jmp .Lkn_word
.Lkn_end:
	mov [rdx], rax
	cmp rax, r9
	je .Lkn_none
	lea r8, [rdi + r9]
	mov [rcx], r8
	sub rax, r9
	mov [rcx + 8], rax
	mov eax, 1
	ret
.Lkn_none:
	xor eax, eax
	ret

// bool xase_key_eq(xase_str a, xase_str b)
// rdi = a.p, rsi = a.n, rdx = b.p, rcx = b.n → eax
#define KE_I 0
#define KE_J 8
#define KE_X 16
#define KE_Y 32
#define KE_P 48
#define KE_SIZE 64
	.globl xase_key_eq
	.type xase_key_eq, @function
xase_key_eq:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, KE_SIZE
	mov r12, rdi
	mov r13, rsi
	mov r14, rdx
	mov r15, rcx
	mov qword ptr [rsp + KE_I], 0
	mov qword ptr [rsp + KE_J], 0
.Lke_next:
	mov rdi, r12
	mov rsi, r13
	lea rdx, [rsp + KE_I]
	lea rcx, [rsp + KE_X]
	call xase_key_next
	mov [rsp + KE_P], rax
	mov rdi, r14
	mov rsi, r15
	lea rdx, [rsp + KE_J]
	lea rcx, [rsp + KE_Y]
	call xase_key_next
	mov rcx, [rsp + KE_P]
	test cl, cl			// どちらかの語が尽きたら、両方尽きたかを返す
	jz .Lke_end
	test al, al
	jz .Lke_end
	mov rcx, [rsp + KE_X + 8]	// 語の長さ
	cmp rcx, [rsp + KE_Y + 8]
	jne .Lke_no
	mov rsi, [rsp + KE_X]
	mov rdi, [rsp + KE_Y]
.Lke_byte:
	test rcx, rcx
	jz .Lke_next
	mov al, [rsi]
	cmp al, [rdi]
	jne .Lke_no
	inc rsi
	inc rdi
	dec rcx
	jmp .Lke_byte
.Lke_end:
	cmp al, cl
	sete al
	movzx eax, al
	jmp .Lke_ret
.Lke_no:
	xor eax, eax
.Lke_ret:
	add rsp, KE_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// xase_status xase_find(xase_str src, xase_str key, xase_block *out)
// rdi = src.p, rsi = src.n, rdx = key.p, rcx = key.n, r8 = out → eax
	.globl xase_find
	.type xase_find, @function
xase_find:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, SC_SIZE
	mov r12, rdx			// key.p
	mov r13, rcx			// key.n
	mov r14, r8			// out
	call xase_skip_bom
	lea rdi, [rsp]
	mov rsi, rax
	call xase_scan_init		// rdx = n のまま
.Lfind_next:
	lea rdi, [rsp]
	mov rsi, r14
	call xase_scan_next
	test eax, eax
	jnz .Lfind_ret
	mov rdi, [r14 + B_KEY_P]
	mov rsi, [r14 + B_KEY_N]
	mov rdx, r12
	mov rcx, r13
	call xase_key_eq
	test al, al
	jz .Lfind_next
	xor eax, eax
.Lfind_ret:
	add rsp, SC_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// ======== ページ ========

// void xase_pages_init(xase_pages *pg, xase_str body)
// rdi = pg, rsi = p, rdx = n
	.globl xase_pages_init
	.type xase_pages_init, @function
xase_pages_init:
	mov [rdi + PG_P], rsi
	mov [rdi + PG_N], rdx
	mov qword ptr [rdi + PG_POS], 0
	mov byte ptr [rdi + PG_STARTED], 0
	ret

// bool xase_page_next(xase_pages *pg, xase_str *page)
// rdi = pg, rsi = page → eax
	.globl xase_page_next
	.type xase_page_next, @function
xase_page_next:
	push rbx
	push r12
	push r13
	push r14
	push r15
	sub rsp, 8			// [rsp] = 今の行の終わり
	mov r12, rdi			// pg
	mov r13, rsi			// page
	mov r14, [r12 + PG_POS]		// pos
.Lpn_blank:				// 先頭の空行を飛ばす
	cmp r14, [r12 + PG_N]
	jae .Lpn_empty
	mov rdi, [r12 + PG_P]
	mov rsi, [r12 + PG_N]
	mov rdx, r14
	call line_end
	mov r15, rdx			// 次の行
	mov rdi, [r12 + PG_P]
	mov rsi, r14
	mov rdx, rax
	call is_blank
	test eax, eax
	jz .Lpn_page
	mov r14, r15
	jmp .Lpn_blank
.Lpn_empty:				// 残りがない。空の本文なら、空の1ページを1回だけ返す
	movzx eax, byte ptr [r12 + PG_STARTED]
	xor eax, 1
	mov byte ptr [r12 + PG_STARTED], 1
	mov rcx, [r12 + PG_N]
	mov [r12 + PG_POS], rcx
	mov rcx, [r12 + PG_P]
	mov [r13], rcx
	mov qword ptr [r13 + 8], 0
	jmp .Lpn_ret
.Lpn_page:
	mov rbx, r14			// rbx = ページの始まり
	mov [r13 + 8], r14		// ページの終わりは page->n に一時的に控える
.Lpn_line:
	cmp r14, [r12 + PG_N]
	jae .Lpn_done
	mov rdi, [r12 + PG_P]
	mov rsi, [r12 + PG_N]
	mov rdx, r14
	call line_end
	mov r15, rdx
	mov [rsp], rax
	mov rdi, [r12 + PG_P]
	mov rsi, r14
	mov rdx, rax
	call is_blank
	test eax, eax
	jnz .Lpn_done
	mov rax, [rsp]
	mov [r13 + 8], rax
	mov r14, r15
	jmp .Lpn_line
.Lpn_done:
	mov [r12 + PG_POS], r14
	mov byte ptr [r12 + PG_STARTED], 1
	mov rax, [r12 + PG_P]
	add rax, rbx
	mov [r13], rax
	sub [r13 + 8], rbx
	mov eax, 1
.Lpn_ret:
	add rsp, 8
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbx
	ret

// ======== 本文 ========

// ---- 要素の通知 ----

// send: 要素を1つ通知する。sink がないか、中断済みなら何もしない。
// edi = 種類, rsi = text.p, rdx = text.n, rcx = 位置
send:
	mov rax, [rbx + P_SINK]
	test rax, rax
	jz .Lsend_ret
	cmp byte ptr [rbx + P_STOPPED], 0
	jne .Lsend_ret
	push rbp
	mov rbp, rsp
	and rsp, -16			// 外部の関数を呼ぶので、スタックをそろえる
	sub rsp, EV_SIZE
	mov dword ptr [rsp + EV_TYPE], edi
	mov [rsp + EV_TEXT_P], rsi
	mov [rsp + EV_TEXT_N], rdx
	mov [rsp + EV_OFFSET], rcx
	mov rdi, [rbx + P_SUSER]
	mov rsi, rsp
	call rax
	test al, al			// 偽なら中断する
	jnz .Lsend_leave
	mov byte ptr [rbx + P_STOPPED], 1
.Lsend_leave:
	leave
.Lsend_ret:
	ret

// flush: 溜めた文字を通知する。
flush:
	mov rdx, [rbx + P_PEND_N]
	test rdx, rdx
	jz .Lflush_ret
	mov edi, XASE_TEXT
	mov rsi, [rbx + P_PEND_P]
	mov rcx, [rbx + P_PEND_OFF]
	call send
	mov qword ptr [rbx + P_PEND_P], 0
	mov qword ptr [rbx + P_PEND_N], 0
.Lflush_ret:
	ret

// emit: 溜めた文字を通知してから、要素を通知する。検査だけのときは何もしない。
// edi = 種類, rsi = text.p, rdx = text.n, rcx = 位置
emit:
	cmp qword ptr [rbx + P_SINK], 0
	je .Lemit_ret
	push rdi
	push rsi
	push rdx
	push rcx
	call flush
	pop rcx
	pop rdx
	pop rsi
	pop rdi
	jmp send
.Lemit_ret:
	ret

// emit_mark: 文字を持たない要素を通知する。
// edi = 種類, rsi = 位置
emit_mark:
	mov rcx, rsi
	xor esi, esi
	xor edx, edx
	jmp emit

// emit_text: 文字を溜める。直前に溜めた文字と続いていれば、つなげる。
// rdi = p, rsi = n, rdx = 位置
emit_text:
	cmp qword ptr [rbx + P_SINK], 0
	je .Let_ret
	test rsi, rsi
	jz .Let_ret
	mov rax, [rbx + P_PEND_N]
	test rax, rax
	jz .Let_new
	add rax, [rbx + P_PEND_P]
	cmp rax, rdi
	jne .Let_new
	add [rbx + P_PEND_N], rsi
	ret
.Let_new:
	push rdi
	push rsi
	push rdx
	call flush
	pop rdx
	pop rsi
	pop rdi
	mov [rbx + P_PEND_P], rdi
	mov [rbx + P_PEND_N], rsi
	mov [rbx + P_PEND_OFF], rdx
.Let_ret:
	ret

// get_value: 変数の値を問い合わせる。
// rdi = name.p, rsi = name.n, rdx = 値を入れる xase_str → eax = 値の種類
get_value:
	push rbp
	mov rbp, rsp
	push r12
	mov r12, rdx
	mov qword ptr [rdx], 0
	mov qword ptr [rdx + 8], 0
	xor eax, eax			// lookup がなければ、値なし
	mov r8, [rbx + P_LOOKUP]
	test r8, r8
	jz .Lgv_done
	mov rcx, rdx			// lookup(user, name, value)
	mov rdx, rsi
	mov rsi, rdi
	mov rdi, [rbx + P_LUSER]
	and rsp, -16
	call r8
.Lgv_done:
	cmp qword ptr [r12], 0		// p が NULL なら、空の値として扱う
	jne .Lgv_ret
	mov qword ptr [r12 + 8], 0
.Lgv_ret:
	mov r12, [rbp - 8]
	leave
	ret

// ---- 記法の判定 ----

// read_name: s[i] から識別子と } が続けば真。
// rdi = s, rsi = n, rdx = i → eax、真なら rcx = 名前の始まり, rdx = 名前の長さ, r8 = } の次
read_name:
	mov rcx, rdx
.Lrn_char:
	cmp rdx, rsi
	jae .Lrn_no
	movzx eax, byte ptr [rdi + rdx]
	ISCLASS rax, CT_IDENT
	jz .Lrn_stop
	inc rdx
	jmp .Lrn_char
.Lrn_stop:
	cmp rdx, rcx			// 名前が空
	je .Lrn_no
	cmp byte ptr [rdi + rdx], '}'
	jne .Lrn_no
	lea r8, [rdx + 1]
	sub rdx, rcx
	mov eax, 1
	ret
.Lrn_no:
	xor eax, eax
	ret

// newline: 改行のバイト数。改行でなければ 0。
// rdi = s, rsi = n, rdx = i → rax
newline:
	movzx eax, byte ptr [rdi + rdx]
	cmp al, 10
	je .Lnl_lf
	cmp al, 13
	jne .Lnl_no
	lea rax, [rdx + 1]
	cmp rax, rsi
	jae .Lnl_no
	cmp byte ptr [rdi + rdx + 1], 10
	jne .Lnl_no
	mov eax, 2
	ret
.Lnl_lf:
	mov eax, 1
	ret
.Lnl_no:
	xor eax, eax
	ret

// reserved_line: b から始まる行が、行頭の予約記法なら真。
// 行末を先に探さず、前から読みながら判定する。行の残りを読む必要がないと分かれば打ち切る。
// rdi = s, rsi = n, rdx = b → eax
//
// 行の終わり(EOL)は、入力の終わり、LF、または LF が続く CR。line_end と同じ区切り方になる。
	.macro JEOL pos, label		// s[pos] が行の終わりなら label へ。rax と r11 を壊す
	cmp \pos, rsi
	jae \label
	movzx eax, byte ptr [rdi + \pos]
	cmp al, 10
	je \label
	cmp al, 13
	jne 1f
	lea r11, [\pos + 1]
	cmp r11, rsi
	jae 1f
	cmp byte ptr [rdi + \pos + 1], 10
	je \label
1:
	.endm
reserved_line:
	mov r8, rdx			// r8 = 空白とタブを飛ばした位置
.Lrl_blank:
	JEOL r8, .Lrl_no		// 空白だけの行
	movzx eax, byte ptr [rdi + r8]
	cmp al, ' '
	je .Lrl_blank_next
	cmp al, 9
	jne .Lrl_indent
.Lrl_blank_next:
	inc r8
	jmp .Lrl_blank
.Lrl_indent:
	mov r9, rdx			// r9 = i。先頭の半角空白を飛ばす
.Lrl_space:
	cmp byte ptr [rdi + r9], ' '	// r9 <= r8 なので、読める
	jne .Lrl_spaced
	inc r9
	jmp .Lrl_space
.Lrl_spaced:
	mov rax, r9
	sub rax, rdx
	cmp rax, 3			// 4個以上の空白による字下げ
	ja .Lrl_yes
	movzx ecx, byte ptr [rdi + r9]	// c
	cmp cl, 9			// タブによる字下げ
	je .Lrl_yes
	cmp cl, '>'			// 引用
	je .Lrl_yes
	cmp cl, '|'			// 表
	je .Lrl_yes
	cmp cl, '#'			// 見出し: # 1〜6個と空白か行の終わり
	jne .Lrl_bullet_mark
	mov r10, r9
.Lrl_hash:
	inc r10
	cmp r10, rsi
	jae .Lrl_hash_end
	cmp byte ptr [rdi + r10], '#'
	je .Lrl_hash
.Lrl_hash_end:
	mov rax, r10
	sub rax, r9
	cmp rax, 6
	ja .Lrl_rule
	JEOL r10, .Lrl_yes
	ISCLASS rax, CT_WS
	jnz .Lrl_yes
	jmp .Lrl_rule
.Lrl_bullet_mark:			// 箇条書き: - + * と空白か行の終わり
	cmp cl, '-'
	je .Lrl_bullet
	cmp cl, '+'
	je .Lrl_bullet
	cmp cl, '*'
	jne .Lrl_digit
.Lrl_bullet:
	lea r10, [r9 + 1]
	JEOL r10, .Lrl_yes
	ISCLASS rax, CT_WS
	jnz .Lrl_yes
	jmp .Lrl_rule
.Lrl_digit:				// 番号付きの箇条書き: 数字9桁以内と . か ) と空白か行の終わり
	mov eax, ecx
	ISCLASS rax, CT_DIGIT
	jz .Lrl_tilde
	mov r10, r9
.Lrl_digits:
	inc r10
	cmp r10, rsi
	jae .Lrl_no			// 数字だけで終わった
	movzx eax, byte ptr [rdi + r10]
	ISCLASS rax, CT_DIGIT
	jnz .Lrl_digits
	mov rdx, r10
	sub rdx, r9
	cmp rdx, 9
	ja .Lrl_no			// 数字で始まる行は、水平線にも表にもならない
	cmp al, '.'
	je .Lrl_number
	cmp al, ')'
	jne .Lrl_no
.Lrl_number:
	inc r10
	JEOL r10, .Lrl_yes
	ISCLASS rax, CT_WS
	jnz .Lrl_yes
	jmp .Lrl_no
.Lrl_tilde:				// ~~~
	cmp cl, '~'
	jne .Lrl_rule
	lea rax, [r9 + 2]
	cmp rax, rsi
	jae .Lrl_rule
	cmp byte ptr [rdi + r9 + 1], '~'
	jne .Lrl_rule
	cmp byte ptr [rdi + r9 + 2], '~'
	je .Lrl_yes
.Lrl_rule:				// 水平線、下線式の見出し、表の区切り行
	xor r8d, r8d			// r8 = c の数
	mov r10d, 3			// r10 の bit0 = c と空白だけか、bit1 = | - : 空白だけか
	xor edx, edx			// dl の bit0 = | があるか、bit1 = - があるか
	mov rcx, r9			// rcx = 読む位置
	mov r9, rcx			// r9 = 最後の空白でない文字の次
	push r12
	mov r12, rcx			// r12 = i
.Lrl_count:
	JEOL rcx, .Lrl_judge
	movzx eax, byte ptr [rdi + r12]	// c
	cmp al, [rdi + rcx]
	jne .Lrl_count_other
	inc r8
	lea r9, [rcx + 1]
	jmp .Lrl_count_table
.Lrl_count_other:
	movzx eax, byte ptr [rdi + rcx]
	cmp al, ' '
	je .Lrl_count_step
	cmp al, 9
	je .Lrl_count_step
	and r10d, ~1			// c でも空白でもない
	lea r9, [rcx + 1]
.Lrl_count_table:
	movzx eax, byte ptr [rdi + rcx]
	cmp al, '|'
	jne .Lrl_count_dash
	or dl, 1
	jmp .Lrl_count_step
.Lrl_count_dash:
	cmp al, '-'
	jne .Lrl_count_colon
	or dl, 2
	jmp .Lrl_count_step
.Lrl_count_colon:
	cmp al, ':'
	je .Lrl_count_step
	and r10d, ~2			// 表の区切り行でもない
.Lrl_count_step:
	test r10d, r10d			// どれにもならないと分かった
	jz .Lrl_judge_no
	inc rcx
	jmp .Lrl_count
.Lrl_judge:
	movzx ecx, byte ptr [rdi + r12]
	test r10d, 1
	jz .Lrl_table
	mov rax, r9			// = - だけの行(下線式の見出し、水平線)
	sub rax, r12
	cmp r8, rax
	jne .Lrl_three
	cmp cl, '='
	je .Lrl_judge_yes
	cmp cl, '-'
	je .Lrl_judge_yes
.Lrl_three:				// - * が3個以上(水平線)
	cmp r8, 3
	jb .Lrl_table
	cmp cl, '*'
	je .Lrl_judge_yes
	cmp cl, '-'
	je .Lrl_judge_yes
.Lrl_table:				// 表の区切り行
	test r10d, 2
	jz .Lrl_judge_no
	cmp dl, 3
	je .Lrl_judge_yes
.Lrl_judge_no:
	pop r12
.Lrl_no:
	xor eax, eax
	ret
.Lrl_judge_yes:
	pop r12
.Lrl_yes:
	mov eax, 1
	ret

// skip_plain: p から、普通の文字(CT_SPECIAL でないもの)を飛ばす。
// 16バイト以上残っていれば、SSE2 で16バイトずつ、11種類の記号と一度に比べる。
// 入力の終わりを越えて読まないよう、残りが16バイト未満なら1バイトずつ調べる。
// rdi = p, rsi = 終わり → rax = 最初の記号か、終わり
skip_plain:
	lea rax, [rip + specials]
	movdqa xmm1, [rax]
	movdqa xmm2, [rax + 16]
	movdqa xmm3, [rax + 32]
	movdqa xmm4, [rax + 48]
	movdqa xmm5, [rax + 64]
	movdqa xmm6, [rax + 80]
	movdqa xmm7, [rax + 96]
	movdqa xmm8, [rax + 112]
	movdqa xmm9, [rax + 128]
	movdqa xmm10, [rax + 144]
	movdqa xmm11, [rax + 160]
	.p2align 5			// 地の文ではここがほぼすべてなので、ループの先頭をそろえる
.Lskp_block:
	lea rax, [rdi + 16]
	cmp rax, rsi
	ja .Lskp_tail
	movdqu xmm0, [rdi]		// 16バイト
	movdqa xmm12, xmm0
	pcmpeqb xmm12, xmm1		// 各バイトが LF なら 0xFF
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm2
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm3
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm4
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm5
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm6
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm7
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm8
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm9
	por xmm12, xmm13
	movdqa xmm13, xmm0
	pcmpeqb xmm13, xmm10
	por xmm12, xmm13
	pcmpeqb xmm0, xmm11
	por xmm12, xmm0
	pmovmskb eax, xmm12		// 記号のあるバイトのビットが立つ
	test eax, eax
	jnz .Lskp_found
	add rdi, 16
	jmp .Lskp_block
.Lskp_found:
	bsf eax, eax			// 最初の記号
	add rax, rdi
	ret
.Lskp_tail:
	lea r11, [rip + ctype]
.Lskp_byte:
	cmp rdi, rsi
	jae .Lskp_end
	movzx eax, byte ptr [rdi]
	test byte ptr [r11 + rax], CT_SPECIAL
	jnz .Lskp_end
	inc rdi
	jmp .Lskp_byte
.Lskp_end:
	mov rax, rdi
	ret

// reserved_inline: s[i] で文中の予約記法だと分かれば真。リンクは ] で分かる。
// i は前から順に渡す。同じ場所を渡し直してもよい。
// rdi = s, rsi = n, rdx = i, rcx = inline_state → eax
reserved_inline:
	movzx eax, byte ptr [rdi + rdx]
	cmp al, '`'
	je .Lri_mark
	cmp al, '<'
	je .Lri_mark
	cmp al, '['
	je .Lri_mark
	cmp al, ']'
	jne .Lri_no
.Lri_mark:
	cmp rdx, [rcx + Q_DONE]		// 調べ終えた場所
	jb .Lri_no
	lea r8, [rdx + 1]
	mov [rcx + Q_DONE], r8
	xor r9d, r9d			// r9 = 次の文字。なければ 0
	cmp r8, rsi
	jae .Lri_next_char
	movzx r9d, byte ptr [rdi + r8]
.Lri_next_char:
	cmp al, '`'			// コード
	je .Lri_yes
	cmp al, '<'
	je .Lri_angle
	cmp al, '['
	je .Lri_open
	cmp qword ptr [rcx + Q_DEPTH], 0	// ] で、対応する [ がない
	je .Lri_no
	cmp r9b, '('			// [...]( と [...][
	je .Lri_yes
	cmp r9b, '['
	je .Lri_yes
	cmp r9b, ':'			// 行頭の [...]:
	jne .Lri_close
	cmp byte ptr [rcx + Q_LABEL], 0
	jne .Lri_yes
.Lri_close:
	dec qword ptr [rcx + Q_DEPTH]
	mov byte ptr [rcx + Q_LABEL], 0
	jmp .Lri_no
.Lri_angle:				// < に英字か / ! ? @ が続き、後ろに > がある
	mov eax, r9d
	ISCLASS rax, CT_ALPHA
	jnz .Lri_angle_close
	cmp r9b, '/'
	je .Lri_angle_close
	cmp r9b, '!'
	je .Lri_angle_close
	cmp r9b, '?'
	je .Lri_angle_close
	cmp r9b, '@'
	jne .Lri_no
.Lri_angle_close:
	cmp byte ptr [rcx + Q_NOGT], 0	// 後ろに > がないことは、一度調べれば分かる
	jne .Lri_no
.Lri_gt:
	cmp r8, rsi
	jae .Lri_no_gt
	cmp byte ptr [rdi + r8], '>'
	je .Lri_yes
	inc r8
	jmp .Lri_gt
.Lri_no_gt:
	mov byte ptr [rcx + Q_NOGT], 1
	jmp .Lri_no
.Lri_open:
	cmp r9b, '^'			// 脚注
	je .Lri_yes
	mov r8, rdx			// [ の前の半角空白を飛ばし、行頭かを見る
.Lri_open_space:
	test r8, r8
	jz .Lri_label
	cmp byte ptr [rdi + r8 - 1], ' '
	jne .Lri_open_line
	dec r8
	jmp .Lri_open_space
.Lri_open_line:
	xor r10d, r10d
	cmp byte ptr [rdi + r8 - 1], 10
	sete r10b
	jmp .Lri_open_set
.Lri_label:
	mov r10d, 1
.Lri_open_set:
	mov byte ptr [rcx + Q_LABEL], r10b
	inc qword ptr [rcx + Q_DEPTH]
.Lri_no:
	xor eax, eax
	ret
.Lri_yes:
	mov eax, 1
	ret

// find_range: 開いている範囲のうち name の番号。なければ開いている数。
// rdi = name.p, rsi = name.n → rax
find_range:
	xor eax, eax
.Lfr_range:
	cmp rax, [rbx + P_RANGES]
	jae .Lfr_ret
	mov r8, [rbx + P_RANGE + rax * 8]	// \s{ の直後を指し、} で終わる
	xor ecx, ecx
.Lfr_char:
	cmp rcx, rsi
	jae .Lfr_tail
	movzx edx, byte ptr [rdi + rcx]
	cmp dl, [r8 + rcx]
	jne .Lfr_skip
	inc rcx
	jmp .Lfr_char
.Lfr_tail:
	cmp byte ptr [r8 + rsi], '}'
	je .Lfr_ret
.Lfr_skip:
	inc rax
	jmp .Lfr_range
.Lfr_ret:
	ret

// ---- ルビと縦中横の中 ----

// scan_plain: 文字、エスケープ、変数だけを i から読み、区切りの位置を *end に入れる。
// 区切りがなければ *end は n。誤りなら *end はその位置。
// rdi = s, rsi = n, rdx = i, ecx = ルビか縦中横か, r8 = inline_state, r9 = end → eax = 状態
// rbx は parser を指しているが、ここでは使わないので、退避して文字の表の番地に使う
#define SP_END 0
scan_plain:
	push rbx
	push rbp
	push r12
	push r13
	push r14
	push r15
	sub rsp, 8
	mov r12, rdi			// s
	mov r13, rsi			// n
	mov r14, rdx			// i
	mov r15, r8			// inline_state
	mov ebp, ecx			// ルビか縦中横か
	mov [rsp + SP_END], r9
	lea rbx, [rip + ctype]
.Lsp_char:
	cmp r14, r13
	jae .Lsp_done
	movzx eax, byte ptr [r12 + r14]
	cmp ebp, CTX_RUBY
	jne .Lsp_tcy
	cmp al, '|'			// ルビの区切り
	je .Lsp_done
	cmp al, '}'
	je .Lsp_done
	jmp .Lsp_inner
.Lsp_tcy:
	cmp al, '^'			// 縦中横の終わり
	je .Lsp_done
.Lsp_inner:
	test byte ptr [rbx + rax], CT_SPECIAL	// 記号でなければ、ほかの判定は要らない
	jz .Lsp_next
	cmp al, '\\'
	je .Lsp_escape
	cmp al, '{'
	je .Lsp_brace
	cmp al, '}'
	je .Lsp_e_brace
	cmp al, '*'
	je .Lsp_e_plain
	cmp al, '^'
	je .Lsp_e_plain
	mov rdi, r12
	mov rsi, r13
	mov rdx, r14
	call newline
	test eax, eax
	jnz .Lsp_e_plain
	mov rdi, r12
	mov rsi, r13
	mov rdx, r14
	mov rcx, r15
	call reserved_inline
	test eax, eax
	jnz .Lsp_e_reserved
.Lsp_next:
	inc r14
	jmp .Lsp_char
.Lsp_escape:
	lea rax, [r14 + 1]
	cmp rax, r13
	jae .Lsp_escape_range
	movzx eax, byte ptr [r12 + r14 + 1]
	test byte ptr [rbx + rax], CT_PUNCT
	jz .Lsp_escape_range
	add r14, 2
	jmp .Lsp_char
.Lsp_escape_range:			// \s{ \e{ は、ここでは書けない
	lea rax, [r14 + 2]
	cmp rax, r13
	jae .Lsp_e_escape
	mov al, [r12 + r14 + 1]
	cmp al, 's'
	je .Lsp_escape_brace
	cmp al, 'e'
	jne .Lsp_e_escape
.Lsp_escape_brace:
	cmp byte ptr [r12 + r14 + 2], '{'
	jne .Lsp_e_escape
	jmp .Lsp_e_plain
.Lsp_brace:				// 変数
	mov rdi, r12
	mov rsi, r13
	lea rdx, [r14 + 1]
	call read_name
	test eax, eax
	jz .Lsp_e_brace
	mov r14, r8
	jmp .Lsp_char
.Lsp_done:
	mov rcx, [rsp + SP_END]
	mov [rcx], r14
	mov eax, XASE_OK
	jmp .Lsp_ret
.Lsp_e_brace:				// 誤りは、*end にその位置を入れて返す
	mov eax, XASE_E_BRACE
	jmp .Lsp_fail
.Lsp_e_plain:
	mov eax, XASE_E_PLAIN
	jmp .Lsp_fail
.Lsp_e_escape:
	mov eax, XASE_E_ESCAPE
	jmp .Lsp_fail
.Lsp_e_reserved:
	mov eax, XASE_E_RESERVED
.Lsp_fail:
	mov rcx, [rsp + SP_END]
	mov [rcx], r14
.Lsp_ret:
	add rsp, 8
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	pop rbx
	ret

// plain_value_ok: 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。
// rdi = v.p, rsi = v.n, edx = ルビか縦中横か → eax
#define PV_Q 0
#define PV_END 24
#define PV_SIZE 32
plain_value_ok:
	push rbp
	mov rbp, rsp
	push r12
	sub rsp, PV_SIZE + 8
	mov r12, rsi
	mov qword ptr [rsp + PV_Q + Q_DONE], 0
	mov qword ptr [rsp + PV_Q + Q_DEPTH], 0
	mov qword ptr [rsp + PV_Q + Q_LABEL], 0
	mov ecx, edx
	xor edx, edx
	lea r8, [rsp + PV_Q]
	lea r9, [rsp + PV_END]
	call scan_plain
	test eax, eax
	jnz .Lpv_no
	cmp [rsp + PV_END], r12
	jne .Lpv_no
	mov eax, 1
	jmp .Lpv_ret
.Lpv_no:
	xor eax, eax
.Lpv_ret:
	mov r12, [rbp - 8]
	leave
	ret

// iter_init: [b, e) を1文字ずつ読む準備をする。
// rdi = it, rsi = s, rdx = b, rcx = e, r8d = ルビか縦中横か
iter_init:
	mov [rdi + IT_S], rsi
	mov [rdi + IT_I], rdx
	mov [rdi + IT_END], rcx
	mov [rdi + IT_CTX], r8d
	mov dword ptr [rdi + IT_INV], 0	// 値の中か、文字どおりか、読んだか、直前が ZWJ か
	mov qword ptr [rdi + IT_VP], 0
	mov qword ptr [rdi + IT_VN], 0
	mov qword ptr [rdi + IT_VI], 0
	ret

// iter_next: 変数の値に入りながら、1文字ずつ取り出す。
// 取り出したもの(文字か変数名)は it の OUTP と OUTN に、ルビの文字数に数えるかは START に入る。
// rdi = it → eax = 終わり、文字、変数のどれか
iter_next:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, 16
	mov r12, rdi			// r12 = it
.Lin_top:
	cmp byte ptr [r12 + IT_INV], 0
	je .Lin_source
	mov r15, [r12 + IT_VI]
	cmp r15, [r12 + IT_VN]
	jb .Lin_value
	mov byte ptr [r12 + IT_INV], 0	// 値を読み終えた
.Lin_source:
	mov r15, [r12 + IT_I]		// r15 = 読む位置
	cmp r15, [r12 + IT_END]
	jae .Lin_end
	mov r13, [r12 + IT_S]		// r13 = 読む文字列
	mov r14, [r12 + IT_END]		// r14 = その終わり
	cmp byte ptr [r13 + r15], '{'
	jne .Lin_char
	mov rdi, r13			// 変数
	mov rsi, r14
	lea rdx, [r15 + 1]
	call read_name
	test eax, eax
	jz .Lin_end			// 検査済みなので、ここには来ない
	mov [r12 + IT_I], r8
	mov [rsp], rcx			// 名前の位置と長さ
	mov [rsp + 8], rdx
	lea rdi, [r13 + rcx]
	mov rsi, rdx
	lea rdx, [r12 + IT_VP]
	call get_value
	test eax, eax
	jnz .Lin_has_value
	mov byte ptr [r12 + IT_ANY], 1	// 値のない変数
	mov byte ptr [r12 + IT_JOIN], 0
	mov rcx, [rsp]
	lea rax, [r13 + rcx]
	mov [r12 + IT_OUTP], rax
	mov rax, [rsp + 8]
	mov [r12 + IT_OUTN], rax
	mov byte ptr [r12 + IT_START], 1
	mov eax, IT_VAR
	jmp .Lin_ret
.Lin_has_value:				// 文字どおりの値と、ここで使えない値は、記号を読まない
	mov byte ptr [r12 + IT_LIT], 1
	cmp eax, XASE_LITERAL
	je .Lin_enter
	mov rdi, [r12 + IT_VP]
	mov rsi, [r12 + IT_VN]
	mov edx, [r12 + IT_CTX]
	call plain_value_ok
	test eax, eax
	setz byte ptr [r12 + IT_LIT]
.Lin_enter:
	mov qword ptr [r12 + IT_VI], 0
	mov byte ptr [r12 + IT_INV], 1
	jmp .Lin_top
.Lin_value:
	mov r13, [r12 + IT_VP]
	mov r14, [r12 + IT_VN]
.Lin_char:				// r13 = 文字列, r14 = 終わり, r15 = 位置
	cmp byte ptr [r13 + r15], '\\'	// エスケープなら、次の文字を読む
	jne .Lin_newline
	cmp byte ptr [r12 + IT_INV], 0
	je .Lin_escape
	cmp byte ptr [r12 + IT_LIT], 0
	jne .Lin_newline
.Lin_escape:
	lea rax, [r15 + 1]
	cmp rax, r14
	jae .Lin_newline
	mov r15, rax
.Lin_newline:				// 改行は半角空白1個にする
	mov rdi, r13
	mov rsi, r14
	mov rdx, r15
	call newline
	test eax, eax
	jz .Lin_decode
	add r15, rax
	lea rax, [rip + space]
	mov [r12 + IT_OUTP], rax
	mov qword ptr [r12 + IT_OUTN], 1
	mov byte ptr [r12 + IT_START], 1
	mov byte ptr [r12 + IT_ANY], 1
	mov byte ptr [r12 + IT_JOIN], 0
	jmp .Lin_store
.Lin_decode:
	mov rdi, r13
	mov rsi, r14
	mov rdx, r15
	call decode
	lea rcx, [r13 + r15]
	mov [r12 + IT_OUTP], rcx
	mov [r12 + IT_OUTN], rax
	add r15, rax
	mov [rsp], rdx			// コードポイント
	mov byte ptr [r12 + IT_START], 1	// 最初の文字は必ず数える
	cmp byte ptr [r12 + IT_ANY], 0
	je .Lin_counted
	mov byte ptr [r12 + IT_START], 0	// ZWJ の直後と、直前に付く文字は数えない
	cmp byte ptr [r12 + IT_JOIN], 0
	jne .Lin_counted
	mov edi, edx
	call is_extender
	test eax, eax
	jnz .Lin_counted
	mov byte ptr [r12 + IT_START], 1
.Lin_counted:
	mov byte ptr [r12 + IT_ANY], 1
	cmp qword ptr [rsp], 0x200D
	sete byte ptr [r12 + IT_JOIN]
.Lin_store:				// 読んだ位置を書き戻す
	cmp byte ptr [r12 + IT_INV], 0
	je .Lin_store_source
	mov [r12 + IT_VI], r15
	jmp .Lin_got
.Lin_store_source:
	mov [r12 + IT_I], r15
.Lin_got:
	mov eax, IT_CHAR
	jmp .Lin_ret
.Lin_end:
	mov eax, IT_END_KIND
.Lin_ret:
	add rsp, 16
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// plain_empty: [b, e) から1文字も取り出せなければ真。
// rdi = s, rsi = b, rdx = e, ecx = ルビか縦中横か → eax
plain_empty:
	sub rsp, IT_SIZE + 8
	mov r8d, ecx
	mov rcx, rdx
	mov rdx, rsi
	mov rsi, rdi
	lea rdi, [rsp]
	call iter_init
	lea rdi, [rsp]
	call iter_next
	test eax, eax
	sete al
	movzx eax, al
	add rsp, IT_SIZE + 8
	ret

// emit_item: 取り出したものを通知する。
// edi = 文字か変数か, rsi = p, rdx = n, rcx = 位置
emit_item:
	cmp edi, IT_VAR
	jne .Lei_text
	mov edi, XASE_VAR
	jmp emit
.Lei_text:
	mov rdi, rsi
	mov rsi, rdx
	mov rdx, rcx
	jmp emit_text

// emit_plain: [b, e) を1文字ずつ通知する。
// rdi = s, rsi = b, rdx = e, ecx = ルビか縦中横か, r8 = 位置
emit_plain:
	push rbp
	mov rbp, rsp
	push r12
	sub rsp, IT_SIZE + 8
	mov r12, r8
	mov r8d, ecx
	mov rcx, rdx
	mov rdx, rsi
	mov rsi, rdi
	lea rdi, [rsp]
	call iter_init
.Lep_next:
	lea rdi, [rsp]
	call iter_next
	test eax, eax
	jz .Lep_ret
	mov edi, eax
	mov rsi, [rsp + IT_OUTP]
	mov rdx, [rsp + IT_OUTN]
	mov rcx, r12
	call emit_item
	jmp .Lep_next
.Lep_ret:
	mov r12, [rbp - 8]
	leave
	ret

// warn_values: [b, e) にある変数のうち、閉じていない値を警告する。
// rdi = s, rsi = b, rdx = e, ecx = ルビか縦中横か, r8 = 位置
#define WV_CTX 0
#define WV_NP 8
#define WV_NN 16
#define WV_VP 24
#define WV_VN 32
#define WV_SIZE 48
warn_values:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, WV_SIZE
	mov r12, rdi			// s
	mov r13, rsi			// b
	mov r14, rdx			// e
	mov r15, r8			// 位置
	mov [rsp + WV_CTX], ecx
.Lwv_char:
	cmp r13, r14
	jae .Lwv_ret
	movzx eax, byte ptr [r12 + r13]
	cmp al, '\\'
	jne .Lwv_brace
	add r13, 2
	jmp .Lwv_char
.Lwv_brace:
	cmp al, '{'
	jne .Lwv_skip
	mov rdi, r12
	mov rsi, r14
	lea rdx, [r13 + 1]
	call read_name
	test eax, eax
	jz .Lwv_skip
	mov r13, r8
	lea rdi, [r12 + rcx]
	mov [rsp + WV_NP], rdi
	mov [rsp + WV_NN], rdx
	mov rsi, rdx
	lea rdx, [rsp + WV_VP]
	call get_value
	cmp eax, XASE_MARKUP
	jne .Lwv_char
	mov rdi, [rsp + WV_VP]
	mov rsi, [rsp + WV_VN]
	mov edx, [rsp + WV_CTX]
	call plain_value_ok
	test eax, eax
	jnz .Lwv_char
	mov edi, XASE_WARN_VALUE
	mov rsi, [rsp + WV_NP]
	mov rdx, [rsp + WV_NN]
	mov rcx, r15
	call emit
	jmp .Lwv_char
.Lwv_skip:
	inc r13
	jmp .Lwv_char
.Lwv_ret:
	add rsp, WV_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// parse_ruby: at の { から始まるルビ。値の中でも使えるが、その中の変数は展開しない。
// rdi = frag, rsi = at, rdx = next, rcx = 位置, r8 = err → eax = 状態
#define RB_AT 0
#define RB_NEXT 8
#define RB_ERR 16
#define RB_BASE 24		// 親文字の始まり
#define RB_BEND 32		// 親文字の終わり
#define RB_END 40		// 最後の読みの終わり
#define RB_READ 48		// 読みの数
#define RB_COUNT 56		// 親文字の文字数
#define RB_KNOWN 64		// 親文字に値のない変数がないか
#define RB_EMPTY 72		// 読みがすべて空か
#define RB_SAVED 80		// 元の lookup
#define RB_I 88
#define RB_R 96			// 1文字ごとのルビで、次の読みの前の |
#define RB_RE 104
#define RB_FIRST 112
#define RB_KIND 120
#define RB_IT 128
#define RB_SIZE 208
parse_ruby:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, RB_SIZE
	mov r12, rdi			// r12 = frag
	mov r13, [rdi + F_S]		// r13 = s
	mov r14, [rdi + F_N]		// r14 = n
	mov r15, rcx			// r15 = 位置
	mov [rsp + RB_AT], rsi
	mov [rsp + RB_NEXT], rdx
	mov [rsp + RB_ERR], r8
	lea rax, [rsi + 1]
	mov [rsp + RB_BASE], rax
	mov qword ptr [rsp + RB_END], 0
	mov qword ptr [rsp + RB_READ], 0
	mov qword ptr [rsp + RB_COUNT], 0
	mov qword ptr [rsp + RB_KNOWN], 1
	mov qword ptr [rsp + RB_EMPTY], 1
	mov rax, [rbx + P_LOOKUP]
	mov [rsp + RB_SAVED], rax

	mov rdi, r13			// 親文字
	mov rsi, r14
	mov rdx, [rsp + RB_BASE]
	mov ecx, CTX_RUBY
	lea r8, [r12 + F_Q]
	lea r9, [rsp + RB_BEND]
	call scan_plain
	test eax, eax
	jz .Lrb_base_ok
	mov rdx, [rsp + RB_BEND]
	jmp .Lrb_fail_at_rdx
.Lrb_base_ok:
	mov rax, [rsp + RB_BEND]
	cmp rax, r14			// 閉じていないか、| がない
	jae .Lrb_e_brace
	cmp byte ptr [r13 + rax], '}'
	je .Lrb_e_brace
	cmp rax, [rsp + RB_BASE]
	je .Lrb_e_empty
	cmp qword ptr [r12 + F_UP], 0	// 値の中のルビでは、変数を展開しない
	je .Lrb_readings
	mov qword ptr [rbx + P_LOOKUP], 0
.Lrb_readings:
	mov [rsp + RB_I], rax
.Lrb_reading:				// 読みを数える
	mov rax, [rsp + RB_I]
	cmp rax, r14
	jae .Lrb_e_brace
	cmp byte ptr [r13 + rax], '|'
	jne .Lrb_readings_end
	mov rdi, r13
	mov rsi, r14
	lea rdx, [rax + 1]
	mov ecx, CTX_RUBY
	lea r8, [r12 + F_Q]
	lea r9, [rsp + RB_END]
	call scan_plain
	test eax, eax
	jz .Lrb_reading_ok
	mov rdx, [rsp + RB_END]
	jmp .Lrb_fail_at_rdx
.Lrb_reading_ok:
	inc qword ptr [rsp + RB_READ]
	cmp qword ptr [rbx + P_SINK], 0
	je .Lrb_reading_next
	mov rdi, r13
	mov rsi, [rsp + RB_I]
	inc rsi
	mov rdx, [rsp + RB_END]
	mov ecx, CTX_RUBY
	call plain_empty
	test eax, eax
	jnz .Lrb_reading_next
	mov qword ptr [rsp + RB_EMPTY], 0
.Lrb_reading_next:
	mov rax, [rsp + RB_END]
	mov [rsp + RB_I], rax
	jmp .Lrb_reading
.Lrb_readings_end:
	mov rax, [rsp + RB_END]
	inc rax
	mov rcx, [rsp + RB_NEXT]
	mov [rcx], rax
	cmp qword ptr [rbx + P_SINK], 0
	je .Lrb_ok

	mov rdi, r13
	mov rsi, [rsp + RB_BASE]
	mov rdx, [rsp + RB_END]
	mov ecx, CTX_RUBY
	mov r8, r15
	call warn_values
	lea rdi, [rsp + RB_IT]		// 親文字の文字数を数える
	mov rsi, r13
	mov rdx, [rsp + RB_BASE]
	mov rcx, [rsp + RB_BEND]
	mov r8d, CTX_RUBY
	call iter_init
.Lrb_count:
	lea rdi, [rsp + RB_IT]
	call iter_next
	test eax, eax
	jz .Lrb_counted
	cmp eax, IT_VAR
	jne .Lrb_count_char
	mov qword ptr [rsp + RB_KNOWN], 0
	jmp .Lrb_count
.Lrb_count_char:
	cmp byte ptr [rsp + RB_IT + IT_START], 0
	je .Lrb_count
	inc qword ptr [rsp + RB_COUNT]
	jmp .Lrb_count
.Lrb_counted:
	cmp qword ptr [rsp + RB_KNOWN], 0	// 値が空で親文字がなくなった
	je .Lrb_warn
	cmp qword ptr [rsp + RB_COUNT], 0
	je .Lrb_ok
.Lrb_warn:				// 読みが2つ以上で、数が合わない
	cmp qword ptr [rsp + RB_READ], 1
	jbe .Lrb_all_empty
	cmp qword ptr [rsp + RB_KNOWN], 0
	je .Lrb_all_empty
	mov rax, [rsp + RB_COUNT]
	cmp rax, [rsp + RB_READ]
	je .Lrb_all_empty
	mov edi, XASE_WARN_RUBY_COUNT
	mov rsi, r15
	call emit_mark
.Lrb_all_empty:				// 読みがすべて空なら、親文字だけを表示する
	cmp qword ptr [rsp + RB_EMPTY], 0
	je .Lrb_begin
	mov rdi, r13
	mov rsi, [rsp + RB_BASE]
	mov rdx, [rsp + RB_BEND]
	mov ecx, CTX_RUBY
	mov r8, r15
	call emit_plain
	jmp .Lrb_ok
.Lrb_begin:
	mov edi, XASE_RUBY_BEGIN
	mov rsi, r15
	call emit_mark
	cmp qword ptr [rsp + RB_READ], 1	// 1文字ごとのルビか
	jbe .Lrb_group
	cmp qword ptr [rsp + RB_KNOWN], 0
	je .Lrb_group
	mov rax, [rsp + RB_COUNT]
	cmp rax, [rsp + RB_READ]
	jne .Lrb_group

	mov rax, [rsp + RB_BEND]		// 1文字ごとのルビ
	mov [rsp + RB_R], rax
	mov qword ptr [rsp + RB_FIRST], 1
	lea rdi, [rsp + RB_IT]
	mov rsi, r13
	mov rdx, [rsp + RB_BASE]
	mov rcx, [rsp + RB_BEND]
	mov r8d, CTX_RUBY
	call iter_init
.Lrb_mono:
	lea rdi, [rsp + RB_IT]
	call iter_next
	test eax, eax
	jz .Lrb_mono_end
	mov [rsp + RB_KIND], rax
	cmp byte ptr [rsp + RB_IT + IT_START], 0	// 次の文字の前に、前の文字の読みを置く
	je .Lrb_mono_item
	cmp qword ptr [rsp + RB_FIRST], 0
	jne .Lrb_mono_item
	call ruby_reading
	mov edi, XASE_RUBY_NEXT
	mov rsi, r15
	call emit_mark
.Lrb_mono_item:
	mov qword ptr [rsp + RB_FIRST], 0
	mov edi, [rsp + RB_KIND]
	mov rsi, [rsp + RB_IT + IT_OUTP]
	mov rdx, [rsp + RB_IT + IT_OUTN]
	mov rcx, r15
	call emit_item
	jmp .Lrb_mono
.Lrb_mono_end:
	call ruby_reading
	jmp .Lrb_close

.Lrb_group:				// グループルビ。読みをつなげる
	mov rdi, r13
	mov rsi, [rsp + RB_BASE]
	mov rdx, [rsp + RB_BEND]
	mov ecx, CTX_RUBY
	mov r8, r15
	call emit_plain
	mov edi, XASE_RUBY_READING
	mov rsi, r15
	call emit_mark
	mov rax, [rsp + RB_BEND]
	mov [rsp + RB_I], rax
.Lrb_group_next:
	mov rax, [rsp + RB_I]
	cmp byte ptr [r13 + rax], '|'
	jne .Lrb_close
	mov rdi, r13
	mov rsi, r14
	lea rdx, [rax + 1]
	mov ecx, CTX_RUBY
	lea r8, [r12 + F_Q]
	lea r9, [rsp + RB_RE]
	call scan_plain
	mov rdi, r13
	mov rsi, [rsp + RB_I]
	inc rsi
	mov rdx, [rsp + RB_RE]
	mov ecx, CTX_RUBY
	mov r8, r15
	call emit_plain
	mov rax, [rsp + RB_RE]
	mov [rsp + RB_I], rax
	jmp .Lrb_group_next

.Lrb_close:
	mov edi, XASE_RUBY_END
	mov rsi, r15
	call emit_mark
.Lrb_ok:
	mov rax, [rsp + RB_SAVED]
	mov [rbx + P_LOOKUP], rax
	mov eax, XASE_OK
	jmp .Lrb_ret
.Lrb_e_brace:
	mov eax, XASE_E_BRACE
	mov rdx, [rsp + RB_AT]
	jmp .Lrb_fail_at_rdx
.Lrb_e_empty:
	mov eax, XASE_E_RUBY_EMPTY
	mov rdx, [rsp + RB_AT]
.Lrb_fail_at_rdx:			// eax = 状態, rdx = 誤りの位置
	mov rcx, [rsp + RB_ERR]
	mov [rcx], rdx
	mov rcx, [rsp + RB_SAVED]
	mov [rbx + P_LOOKUP], rcx
.Lrb_ret:
	add rsp, RB_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// ruby_reading: parse_ruby の中から呼ぶ。RB_R の | に続く読みを1つ通知し、RB_R を次の | に進める。
// parse_ruby のレジスターとスタックをそのまま使う(rsp は戻り先の分だけずれる)
ruby_reading:
	mov rdi, r13
	mov rsi, r14
	mov rdx, [rsp + 8 + RB_R]
	inc rdx
	mov ecx, CTX_RUBY
	lea r8, [r12 + F_Q]
	lea r9, [rsp + 8 + RB_RE]
	call scan_plain
	mov edi, XASE_RUBY_READING
	mov rsi, r15
	call emit_mark
	mov rdi, r13
	mov rsi, [rsp + 8 + RB_R]
	inc rsi
	mov rdx, [rsp + 8 + RB_RE]
	mov ecx, CTX_RUBY
	mov r8, r15
	call emit_plain
	mov rax, [rsp + 8 + RB_RE]
	mov [rsp + 8 + RB_R], rax
	ret

// parse_tcy: at の ^ から始まる縦中横。
// rdi = frag, rsi = at, rdx = next, rcx = 位置, r8 = err → eax = 状態
#define TC_NEXT 0
#define TC_ERR 8
#define TC_END 16
#define TC_SAVED 24
#define TC_SIZE 32
parse_tcy:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, TC_SIZE
	mov r12, rdi			// frag
	mov r13, rsi			// at
	mov r14, rcx			// 位置
	mov [rsp + TC_NEXT], rdx
	mov [rsp + TC_ERR], r8
	mov rax, [rbx + P_LOOKUP]
	mov [rsp + TC_SAVED], rax
	mov rdi, [r12 + F_S]
	mov rsi, [r12 + F_N]
	lea rdx, [r13 + 1]
	mov ecx, CTX_TCY
	lea r8, [r12 + F_Q]
	lea r9, [rsp + TC_END]
	call scan_plain
	test eax, eax
	jz .Ltc_scanned
	mov rcx, [rsp + TC_ERR]
	mov rdx, [rsp + TC_END]
	mov [rcx], rdx
	jmp .Ltc_ret
.Ltc_scanned:
	mov rax, [rsp + TC_END]
	cmp rax, [r12 + F_N]		// 閉じていない
	jae .Ltc_e_tcy
	lea rcx, [r13 + 1]		// 中身が空
	cmp rax, rcx
	je .Ltc_e_tcy
	inc rax
	mov rcx, [rsp + TC_NEXT]
	mov [rcx], rax
	cmp qword ptr [rbx + P_SINK], 0
	je .Ltc_ok
	cmp qword ptr [r12 + F_UP], 0	// 値の中の縦中横では、変数を展開しない
	je .Ltc_emit
	mov qword ptr [rbx + P_LOOKUP], 0
.Ltc_emit:
	mov rdi, [r12 + F_S]
	lea rsi, [r13 + 1]
	mov rdx, [rsp + TC_END]
	mov ecx, CTX_TCY
	mov r8, r14
	call warn_values
	mov rdi, [r12 + F_S]		// 値が空で中身がなくなったら、何も表示しない
	lea rsi, [r13 + 1]
	mov rdx, [rsp + TC_END]
	mov ecx, CTX_TCY
	call plain_empty
	test eax, eax
	jnz .Ltc_restore
	mov edi, XASE_TCY_BEGIN
	mov rsi, r14
	call emit_mark
	mov rdi, [r12 + F_S]
	lea rsi, [r13 + 1]
	mov rdx, [rsp + TC_END]
	mov ecx, CTX_TCY
	mov r8, r14
	call emit_plain
	mov edi, XASE_TCY_END
	mov rsi, r14
	call emit_mark
.Ltc_restore:
	mov rax, [rsp + TC_SAVED]
	mov [rbx + P_LOOKUP], rax
.Ltc_ok:
	mov eax, XASE_OK
	jmp .Ltc_ret
.Ltc_e_tcy:
	mov rcx, [rsp + TC_ERR]
	mov [rcx], r13
	mov eax, XASE_E_TCY
.Ltc_ret:
	add rsp, TC_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// ---- 全体 ----

// emit_literal: 文字どおりの値を通知する。改行は改行として通知する。
// rdi = v.p, rsi = v.n, rdx = 位置
emit_literal:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, 16
	mov r12, rdi			// v.p
	mov r13, rsi			// v.n
	mov r14, rdx			// 位置
	xor r15d, r15d			// i
	mov qword ptr [rsp], 0		// 行の始まり
.Lel_char:
	cmp r15, r13
	jae .Lel_last
	mov rdi, r12
	mov rsi, r13
	mov rdx, r15
	call newline
	test eax, eax
	jnz .Lel_newline
	inc r15
	jmp .Lel_char
.Lel_newline:
	mov [rsp + 8], rax
	mov rax, [rsp]
	lea rdi, [r12 + rax]
	mov rsi, r15
	sub rsi, rax
	mov rdx, r14
	call emit_text
	mov edi, XASE_BREAK
	mov rsi, r14
	call emit_mark
	add r15, [rsp + 8]
	mov [rsp], r15
	jmp .Lel_char
.Lel_last:
	test r13, r13
	jz .Lel_ret
	mov rax, [rsp]
	lea rdi, [r12 + rax]
	mov rsi, r13
	sub rsi, rax
	mov rdx, r14
	call emit_text
.Lel_ret:
	add rsp, 16
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// parse_frag: ページ、または記法として読む値ひとつを解析する。
// 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。
// rdi = frag, rsi = err → eax = 状態
#define PF_ERR 0
#define PF_NEXT 8
#define PF_OFF 16		// 要素の位置。値の中なら変数の位置
#define PF_DEPTH 24		// 開いている強調の数
#define PF_OPEN 32		// 開いている強調の種類('e' か 's')。外側が先
#define PF_AT0 40		// 開いている強調の位置
#define PF_AT1 48
#define PF_BASE 56		// これより前は、値の外側で開いた範囲
#define PF_NAMEP 64
#define PF_NAMEN 72
#define PF_VP 80		// 変数の値
#define PF_VN 88
#define PF_SINK 96
#define PF_RANGES 104
#define PF_IGN 112
#define PF_K 120
#define PF_E 128
#define PF_W 136
#define PF_G 144		// 値の frag
#define PF_SIZE 208
parse_frag:
	push rbp
	mov rbp, rsp
	push r12
	push r13
	push r14
	push r15
	sub rsp, PF_SIZE
	mov r15, rdi			// r15 = frag
	mov [rsp + PF_ERR], rsi
	mov r12, [r15 + F_S]		// r12 = s
	mov r13, [r15 + F_N]		// r13 = n
	xor r14d, r14d			// r14 = i
	mov qword ptr [rsp + PF_DEPTH], 0
	mov qword ptr [rsp + PF_OPEN], 0
	mov qword ptr [rsp + PF_AT0], 0
	mov qword ptr [rsp + PF_AT1], 0
	mov rax, [rbx + P_RANGES]
	mov [rsp + PF_BASE], rax
	test r13, r13			// 先頭の行が予約記法
	jz .Lpf_loop
	cmp byte ptr [r15 + F_LS], 0
	je .Lpf_loop
	mov rdi, r12
	mov rsi, r13
	xor edx, edx
	call reserved_line
	test eax, eax
	jz .Lpf_loop
	xor edx, edx
	jmp .Lpf_e_reserved_at_rdx

.Lpf_loop:
	cmp r14, r13
	jae .Lpf_after
	cmp byte ptr [rbx + P_STOPPED], 0
	jne .Lpf_after
	mov rax, r14
	cmp qword ptr [r15 + F_UP], 0
	je .Lpf_offset
	mov rax, [r15 + F_UPPOS]
.Lpf_offset:
	mov [rsp + PF_OFF], rax
	mov rax, [rsp + PF_ERR]		// 誤りなら、ふつうはこの位置
	mov [rax], r14
	mov rdi, r12
	mov rsi, r13
	mov rdx, r14
	call newline
	test eax, eax
	jnz .Lpf_newline
	movzx eax, byte ptr [r12 + r14]
	cmp al, '\\'
	je .Lpf_backslash
	cmp al, '*'
	je .Lpf_star
	cmp al, '^'
	je .Lpf_caret
	cmp al, '{'
	je .Lpf_brace
	cmp al, '}'
	je .Lpf_e_brace
	mov rdi, r12			// 普通の文字
	mov rsi, r13
	mov rdx, r14
	lea rcx, [r15 + F_Q]
	call reserved_inline
	test eax, eax
	jnz .Lpf_e_reserved
	lea rdi, [r12 + r14 + 1]	// 続く普通の文字は、まとめて溜める
	lea rsi, [r12 + r13]
	call skip_plain
	mov rdx, rax
	sub rdx, r12
	lea rdi, [r12 + r14]
	mov rsi, rdx
	sub rsi, r14
	mov r14, rdx
	mov rdx, [rsp + PF_OFF]
	call emit_text
	jmp .Lpf_loop

.Lpf_newline:				// 改行。次の行が空白だけならページの中の空行
	add rax, r14
	mov [rsp + PF_K], rax		// k = 次の行の始まり
	mov rcx, rax			// 空白とタブを飛ばす。行末までは読まない
.Lpf_nl_ws:
	cmp rcx, r13
	jae .Lpf_nl_eof
	movzx edx, byte ptr [r12 + rcx]
	cmp dl, ' '
	je .Lpf_nl_ws_next
	cmp dl, 9
	jne .Lpf_nl_char
.Lpf_nl_ws_next:
	inc rcx
	jmp .Lpf_nl_ws
.Lpf_nl_char:				// 空白だけの行の後に、さらに改行がある
	cmp dl, 10
	je .Lpf_e_page
	cmp dl, 13
	jne .Lpf_break
	lea rdx, [rcx + 1]
	cmp rdx, r13
	jae .Lpf_break
	cmp byte ptr [r12 + rcx + 1], 10
	je .Lpf_e_page
	jmp .Lpf_break
.Lpf_nl_eof:				// ページなら、最後の空白だけの行も認めない
	cmp qword ptr [r15 + F_UP], 0
	jne .Lpf_break
	cmp rax, r13
	jb .Lpf_e_page
.Lpf_break:
	mov edi, XASE_BREAK
	mov rsi, [rsp + PF_OFF]
	call emit_mark
	mov r14, [rsp + PF_K]
	cmp r14, r13
	jae .Lpf_loop
	mov rdi, r12
	mov rsi, r13
	mov rdx, r14
	call reserved_line
	test eax, eax
	jz .Lpf_loop
	mov rdx, r14
	jmp .Lpf_e_reserved_at_rdx

.Lpf_backslash:
	lea rax, [r14 + 1]		// \ と ASCII の記号
	cmp rax, r13
	jae .Lpf_range
	movzx eax, byte ptr [r12 + r14 + 1]
	ISCLASS rax, CT_PUNCT
	jz .Lpf_range
	lea rdi, [r12 + r14 + 1]
	mov esi, 1
	mov rdx, [rsp + PF_OFF]
	call emit_text
	add r14, 2
	jmp .Lpf_loop
.Lpf_range:				// \s{name} と \e{name}
	lea rax, [r14 + 2]
	cmp rax, r13
	jae .Lpf_e_escape
	mov al, [r12 + r14 + 1]
	cmp al, 's'
	je .Lpf_range_brace
	cmp al, 'e'
	jne .Lpf_e_escape
.Lpf_range_brace:
	cmp byte ptr [r12 + r14 + 2], '{'
	jne .Lpf_e_escape
	mov rdi, r12
	mov rsi, r13
	lea rdx, [r14 + 3]
	call read_name
	test eax, eax
	jz .Lpf_e_range_form
	mov [rsp + PF_NEXT], r8
	lea rdi, [r12 + rcx]
	mov [rsp + PF_NAMEP], rdi
	mov [rsp + PF_NAMEN], rdx
	mov rsi, rdx
	call find_range			// rax = 同じ名前の範囲の番号
	cmp byte ptr [r12 + r14 + 1], 's'
	jne .Lpf_range_end
	cmp rax, [rbx + P_RANGES]	// 開始
	jae .Lpf_range_open
	cmp rax, [rsp + PF_BASE]	// 同じ名前が開いている。この断片で開いたなら、その位置を返す
	jb .Lpf_e_range_nested
	mov rdx, [rbx + P_RANGE + rax * 8]
	sub rdx, r12
	sub rdx, 3
	mov rcx, [rsp + PF_ERR]
	mov [rcx], rdx
	jmp .Lpf_e_range_nested
.Lpf_range_open:
	cmp rax, XASE_MAX_RANGES
	je .Lpf_e_range_limit
	mov rcx, [rsp + PF_NAMEP]
	mov [rbx + P_RANGE + rax * 8], rcx
	inc qword ptr [rbx + P_RANGES]
	mov edi, XASE_RANGE_BEGIN
	jmp .Lpf_range_emit
.Lpf_range_end:				// 終了。値の外側で開いた範囲は閉じられない
	cmp rax, [rsp + PF_BASE]
	jb .Lpf_e_range_unopened
	mov rcx, [rbx + P_RANGES]
	cmp rax, rcx
	je .Lpf_e_range_unopened
	dec rcx
	mov [rbx + P_RANGES], rcx
.Lpf_range_shift:			// 後ろの範囲を詰める
	cmp rax, rcx
	jae .Lpf_range_closed
	mov rdx, [rbx + P_RANGE + rax * 8 + 8]
	mov [rbx + P_RANGE + rax * 8], rdx
	inc rax
	jmp .Lpf_range_shift
.Lpf_range_closed:
	mov edi, XASE_RANGE_END
.Lpf_range_emit:
	mov rsi, [rsp + PF_NAMEP]
	mov rdx, [rsp + PF_NAMEN]
	mov rcx, [rsp + PF_OFF]
	call emit
	mov r14, [rsp + PF_NEXT]
	jmp .Lpf_loop

.Lpf_star:				// 強調
	mov rcx, r14			// * の数
.Lpf_star_run:
	cmp rcx, r13
	jae .Lpf_star_counted
	cmp byte ptr [r12 + rcx], '*'
	jne .Lpf_star_counted
	inc rcx
	jmp .Lpf_star_run
.Lpf_star_counted:
	sub rcx, r14
	xor edx, edx			// dl = 最も内側の強調
	mov rax, [rsp + PF_DEPTH]
	test rax, rax
	jz .Lpf_star_kind
	movzx edx, byte ptr [rsp + PF_OPEN + rax - 1]
.Lpf_star_kind:				// 1個か、3個以上で内側が * なら *、ほかは ** と読む
	mov r8d, 'e'
	cmp rcx, 1
	je .Lpf_star_width
	cmp rcx, 2
	jbe .Lpf_star_strong
	cmp dl, 'e'
	je .Lpf_star_width
.Lpf_star_strong:
	mov r8d, 's'
.Lpf_star_width:
	mov qword ptr [rsp + PF_W], 1
	cmp r8b, 'e'
	je .Lpf_star_which
	mov qword ptr [rsp + PF_W], 2
.Lpf_star_which:
	cmp dl, r8b
	jne .Lpf_star_open
	mov rax, [rsp + PF_DEPTH]	// 閉じる
	mov rcx, [rsp + PF_AT0 + rax * 8 - 8]
	add rcx, [rsp + PF_W]
	cmp rcx, r14
	je .Lpf_e_em_empty
	dec qword ptr [rsp + PF_DEPTH]
	mov edi, XASE_EM_END
	cmp r8b, 'e'
	je .Lpf_star_emit
	mov edi, XASE_STRONG_END
	jmp .Lpf_star_emit
.Lpf_star_open:
	mov rax, [rsp + PF_DEPTH]	// 同じ種類が外側で開いていれば交差
	test rax, rax
	jz .Lpf_star_outer
	cmp byte ptr [rsp + PF_OPEN], r8b
	je .Lpf_e_em_crossed
	cmp rax, 1
	jbe .Lpf_star_outer
	cmp byte ptr [rsp + PF_OPEN + 1], r8b
	je .Lpf_e_em_crossed
.Lpf_star_outer:			// 値の外側で開いていれば入れ子
	cmp r8b, 'e'
	jne .Lpf_star_outer_strong
	cmp byte ptr [r15 + F_EM], 0
	jne .Lpf_e_em_nested
	jmp .Lpf_star_push
.Lpf_star_outer_strong:
	cmp byte ptr [r15 + F_STRONG], 0
	jne .Lpf_e_em_nested
.Lpf_star_push:
	mov rax, [rsp + PF_DEPTH]
	mov byte ptr [rsp + PF_OPEN + rax], r8b
	mov [rsp + PF_AT0 + rax * 8], r14
	inc qword ptr [rsp + PF_DEPTH]
	mov edi, XASE_EM_BEGIN
	cmp r8b, 'e'
	je .Lpf_star_emit
	mov edi, XASE_STRONG_BEGIN
.Lpf_star_emit:
	mov rsi, [rsp + PF_OFF]
	call emit_mark
	add r14, [rsp + PF_W]
	jmp .Lpf_loop

.Lpf_caret:				// 縦中横
	mov rdi, r15
	mov rsi, r14
	lea rdx, [rsp + PF_NEXT]
	mov rcx, [rsp + PF_OFF]
	mov r8, [rsp + PF_ERR]
	call parse_tcy
	test eax, eax
	jnz .Lpf_ret
	mov r14, [rsp + PF_NEXT]
	jmp .Lpf_loop

.Lpf_brace:				// 変数かルビ
	mov rdi, r12
	mov rsi, r13
	lea rdx, [r14 + 1]
	call read_name
	test eax, eax
	jnz .Lpf_var
	mov rdi, r15
	mov rsi, r14
	lea rdx, [rsp + PF_NEXT]
	mov rcx, [rsp + PF_OFF]
	mov r8, [rsp + PF_ERR]
	call parse_ruby
	test eax, eax
	jnz .Lpf_ret
	mov r14, [rsp + PF_NEXT]
	jmp .Lpf_loop
.Lpf_var:
	mov [rsp + PF_NEXT], r8
	lea rax, [r12 + rcx]
	mov [rsp + PF_NAMEP], rax
	mov [rsp + PF_NAMEN], rdx
	cmp qword ptr [r15 + F_UP], 0	// 値の中の変数は展開しない
	je .Lpf_var_page
	mov edi, XASE_VAR
	mov rsi, rax
	mov rcx, [rsp + PF_OFF]
	call emit
	jmp .Lpf_var_done
.Lpf_var_page:
	cmp qword ptr [rbx + P_SINK], 0	// 検査だけなら、値は見ない
	je .Lpf_var_done
	mov rdi, [rsp + PF_NAMEP]
	mov rsi, [rsp + PF_NAMEN]
	lea rdx, [rsp + PF_VP]
	call get_value
	test eax, eax
	jnz .Lpf_var_value
	mov edi, XASE_VAR		// 値がない
	mov rsi, [rsp + PF_NAMEP]
	mov rdx, [rsp + PF_NAMEN]
	mov rcx, [rsp + PF_OFF]
	call emit
	jmp .Lpf_var_done
.Lpf_var_value:
	cmp eax, XASE_LITERAL
	jne .Lpf_var_markup
	mov rdi, [rsp + PF_VP]
	mov rsi, [rsp + PF_VN]
	mov rdx, [rsp + PF_OFF]
	call emit_literal
	jmp .Lpf_var_done
.Lpf_var_markup:			// 記法として読む値。空なら何もしない
	cmp qword ptr [rsp + PF_VN], 0
	je .Lpf_var_done
	lea rax, [rsp + PF_G]
	mov rcx, [rsp + PF_VP]
	mov [rax + F_S], rcx
	mov rcx, [rsp + PF_VN]
	mov [rax + F_N], rcx
	mov [rax + F_UP], r15
	mov [rax + F_UPPOS], r14
	mov byte ptr [rax + F_LS], 1	// 変数が行頭にあるか
	test r14, r14
	jz .Lpf_var_open
	cmp byte ptr [r12 + r14 - 1], 10
	je .Lpf_var_open
	mov byte ptr [rax + F_LS], 0
.Lpf_var_open:				// 外側で開いている強調
	mov byte ptr [rax + F_EM], 0
	mov byte ptr [rax + F_STRONG], 0
	mov rcx, [rsp + PF_DEPTH]
	test rcx, rcx
	jz .Lpf_var_q
	movzx edx, byte ptr [rsp + PF_OPEN]
	call frag_mark_open
	cmp rcx, 1
	jbe .Lpf_var_q
	movzx edx, byte ptr [rsp + PF_OPEN + 1]
	call frag_mark_open
.Lpf_var_q:
	mov qword ptr [rax + F_Q + Q_DONE], 0
	mov qword ptr [rax + F_Q + Q_DEPTH], 0
	mov qword ptr [rax + F_Q + Q_LABEL], 0
	mov rcx, [rbx + P_SINK]		// 検査だけで1回読む
	mov [rsp + PF_SINK], rcx
	mov rcx, [rbx + P_RANGES]
	mov [rsp + PF_RANGES], rcx
	mov qword ptr [rbx + P_SINK], 0
	lea rdi, [rsp + PF_G]
	lea rsi, [rsp + PF_IGN]
	call parse_frag
	mov rcx, [rsp + PF_SINK]
	mov [rbx + P_SINK], rcx
	mov rcx, [rsp + PF_RANGES]
	mov [rbx + P_RANGES], rcx
	test eax, eax
	jnz .Lpf_var_bad
	lea rdi, [rsp + PF_G]		// 閉じた断片なので、通知しながらもう1回読む
	lea rsi, [rsp + PF_IGN]
	call parse_frag
	jmp .Lpf_var_done
.Lpf_var_bad:				// 閉じていない値は、文字どおりに表示して警告する
	mov edi, XASE_WARN_VALUE
	mov rsi, [rsp + PF_NAMEP]
	mov rdx, [rsp + PF_NAMEN]
	mov rcx, [rsp + PF_OFF]
	call emit
	mov rdi, [rsp + PF_VP]
	mov rsi, [rsp + PF_VN]
	mov rdx, [rsp + PF_OFF]
	call emit_literal
.Lpf_var_done:
	mov r14, [rsp + PF_NEXT]
	jmp .Lpf_loop

.Lpf_after:
	cmp byte ptr [rbx + P_STOPPED], 0
	jne .Lpf_ok
	mov rax, [rsp + PF_DEPTH]	// 強調の閉じ忘れ
	test rax, rax
	jz .Lpf_after_ranges
	mov rdx, [rsp + PF_AT0 + rax * 8 - 8]
	mov rcx, [rsp + PF_ERR]
	mov [rcx], rdx
	mov eax, XASE_E_EM_UNCLOSED
	jmp .Lpf_ret
.Lpf_after_ranges:			// この断片で開いた範囲の閉じ忘れ
	mov rax, [rsp + PF_BASE]
	cmp [rbx + P_RANGES], rax
	jbe .Lpf_ok
	mov rdx, [rbx + P_RANGE + rax * 8]
	sub rdx, r12
	sub rdx, 3
	mov rcx, [rsp + PF_ERR]
	mov [rcx], rdx
	mov eax, XASE_E_RANGE_UNCLOSED
	jmp .Lpf_ret
.Lpf_ok:
	mov eax, XASE_OK
	jmp .Lpf_ret

.Lpf_e_reserved_at_rdx:
	mov rcx, [rsp + PF_ERR]
	mov [rcx], rdx
.Lpf_e_reserved:
	mov eax, XASE_E_RESERVED
	jmp .Lpf_ret
.Lpf_e_page:
	mov eax, XASE_E_PAGE
	jmp .Lpf_ret
.Lpf_e_escape:
	mov eax, XASE_E_ESCAPE
	jmp .Lpf_ret
.Lpf_e_brace:
	mov eax, XASE_E_BRACE
	jmp .Lpf_ret
.Lpf_e_range_form:
	mov eax, XASE_E_RANGE_FORM
	jmp .Lpf_ret
.Lpf_e_range_nested:
	mov eax, XASE_E_RANGE_NESTED
	jmp .Lpf_ret
.Lpf_e_range_limit:
	mov eax, XASE_E_RANGE_LIMIT
	jmp .Lpf_ret
.Lpf_e_range_unopened:
	mov eax, XASE_E_RANGE_UNOPENED
	jmp .Lpf_ret
.Lpf_e_em_empty:
	mov eax, XASE_E_EM_EMPTY
	jmp .Lpf_ret
.Lpf_e_em_crossed:
	mov eax, XASE_E_EM_CROSSED
	jmp .Lpf_ret
.Lpf_e_em_nested:
	mov eax, XASE_E_EM_NESTED
.Lpf_ret:
	add rsp, PF_SIZE
	pop r15
	pop r14
	pop r13
	pop r12
	pop rbp
	ret

// frag_mark_open: parse_frag の中から呼ぶ。dl の強調('e' か 's')が開いていることを、
// rax の frag に書く。rax と rcx は壊さない
frag_mark_open:
	cmp dl, 'e'
	jne .Lfmo_strong
	mov byte ptr [rax + F_EM], 1
	ret
.Lfmo_strong:
	mov byte ptr [rax + F_STRONG], 1
	ret

// xase_status xase_parse_page(xase_str page, xase_lookup lookup, void *lookup_user,
//                             xase_sink sink, void *sink_user, size_t *err_off)
// rdi = page.p, rsi = page.n, rdx = lookup, rcx = lookup_user, r8 = sink, r9 = sink_user,
// [rbp + 16] = err_off → eax
#define PP_ERR 0
#define PP_SINK 8
#define PP_P 16
#define PP_F (PP_P + P_SIZE)
#define PP_SIZE (PP_F + F_SIZE)
	.globl xase_parse_page
	.type xase_parse_page, @function
xase_parse_page:
	push rbp
	mov rbp, rsp
	push rbx
	push r12
	sub rsp, PP_SIZE
	lea rbx, [rsp + PP_P]		// rbx = parser
	mov [rbx + P_LOOKUP], rdx
	mov [rbx + P_LUSER], rcx
	mov qword ptr [rbx + P_SINK], 0	// 1回目は検査だけ
	mov [rbx + P_SUSER], r9
	mov byte ptr [rbx + P_STOPPED], 0
	mov qword ptr [rbx + P_PEND_P], 0
	mov qword ptr [rbx + P_PEND_N], 0
	mov qword ptr [rbx + P_PEND_OFF], 0
	mov qword ptr [rbx + P_RANGES], 0
	mov [rsp + PP_SINK], r8
	lea r12, [rsp + PP_F]		// r12 = ページの frag
	mov [r12 + F_S], rdi
	mov [r12 + F_N], rsi
	mov qword ptr [r12 + F_UP], 0
	mov qword ptr [r12 + F_UPPOS], 0
	mov byte ptr [r12 + F_LS], 1
	mov byte ptr [r12 + F_EM], 0
	mov byte ptr [r12 + F_STRONG], 0
	mov qword ptr [r12 + F_Q + Q_DONE], 0
	mov qword ptr [r12 + F_Q + Q_DEPTH], 0
	mov qword ptr [r12 + F_Q + Q_LABEL], 0
	mov qword ptr [rsp + PP_ERR], 0
	mov rdi, r12
	lea rsi, [rsp + PP_ERR]
	call parse_frag
	test eax, eax
	jz .Lpp_checked
	mov rcx, [rbp + 16]		// 誤り。要素は1つも通知していない
	test rcx, rcx
	jz .Lpp_ret
	mov rdx, [rsp + PP_ERR]
	mov [rcx], rdx
	jmp .Lpp_ret
.Lpp_checked:
	mov rax, [rsp + PP_SINK]
	test rax, rax
	jz .Lpp_ret			// eax = XASE_OK
	mov [rbx + P_SINK], rax		// 2回目で通知する
	mov rdi, r12
	lea rsi, [rsp + PP_ERR]
	call parse_frag
	call flush
	movzx eax, byte ptr [rbx + P_STOPPED]
	test eax, eax
	jz .Lpp_ret
	mov eax, XASE_STOPPED
.Lpp_ret:
	add rsp, PP_SIZE
	pop r12
	pop rbx
	pop rbp
	ret

	.section .note.GNU-stack,"",@progbits
