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
 * アセンブリ版が、入力の外を読まないことを調べる。
 * AddressSanitizer はアセンブリに効かないので、入力と変数の値を、読めないページの
 * 直前と直後に置く。1バイトでもはみ出して読めば、SIGSEGV で止まる。
 */
#define _DEFAULT_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include "../../c/xase.h"

#define MAX_LEN 2048

/* 読めないページ、読めるページ、読めないページの並び */
typedef struct {
    char *data;
    size_t size;
} region;

static region make_region(void)
{
    size_t page = (size_t)sysconf(_SC_PAGESIZE), size = (MAX_LEN + page - 1) / page * page;
    char *p = mmap(NULL, size + 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    region r;
    if (p == MAP_FAILED) exit(1);
    if (mprotect(p, page, PROT_NONE) || mprotect(p + page + size, page, PROT_NONE)) exit(1);
    r.data = p + page;
    r.size = size;
    return r;
}

/* s を、読めないページの直後(at_end が偽)か直前(真)に置く */
static xase_str place(region *r, const char *s, size_t n, int at_end)
{
    xase_str x;
    x.p = at_end ? r->data + r->size - n : r->data;
    x.n = n;
    memcpy((char *)x.p, s, n);
    return x;
}

static unsigned long seed = 4242;
static unsigned rnd(unsigned n)
{
    seed = (seed * 1103515245UL + 12345UL) & 0xFFFFFFFFUL;
    return (unsigned)(seed >> 16) % n;
}

/* 文の終わりの記号と、壊れた UTF-8 を多めに含む入力を作る */
static size_t make(char *t)
{
    static const char *const bits[] = {
        "*", "**", "{", "}", "|", "^", "\\", "\\s{a}", "\\e{a}", "\\s{", "\\e", "\\s", "{x}", "{y}", "{p}", "{u}",
        "\n", "\r\n", "\r", "\n\n", "```", "```xase a\n", "```xase", "~~~", "a", "漢", "\xE3\x82\x99", "\xE2\x80\x8D",
        "\xE6", "\xE6\xBC", "\xF0\x9F", "\xFF", "#", " ", "\t", "[", "]", "]:", "](", "[^", "<", "<a", ">", "`", "-",
        "1.", "1. ", "{漢字|か|じ}", "{{x}|{y}}", "{a|", "{a", "^5", "\xEF\xBB\xBF", "\\\\", "\\*", "{a|b|"};
    size_t n = 0;
    unsigned k = rnd(16);
    while (k--) {
        const char *b = bits[rnd(sizeof bits / sizeof *bits)];
        size_t len = strlen(b);
        memcpy(t + n, b, len);
        n += len;
    }
    return n;
}

static xase_str values[3];

static xase_value look(void *user, xase_str name, xase_str *v)
{
    (void)user;
    if (name.n != 1) return XASE_UNDEFINED;
    switch (name.p[0]) {
    case 'x': *v = values[0]; return XASE_MARKUP;
    case 'y': *v = values[1]; return XASE_MARKUP;
    case 'p': *v = values[2]; return XASE_LITERAL;
    default: return XASE_UNDEFINED;
    }
}

/* 通知された文字列が、どこかの入力の中にあることも確かめる */
static const char *lo[4], *hi[4];
static unsigned long events, outside;

static bool sink(void *user, const xase_event *ev)
{
    int k, inside = ev->text.n == 0;
    (void)user;
    for (k = 0; k < 4 && !inside; k++)
        if (ev->text.p >= lo[k] && ev->text.p + ev->text.n <= hi[k]) inside = 1;
    if (!inside && !(ev->text.n == 1 && ev->text.p[0] == ' ')) outside++;
    events++;
    return true;
}

int main(void)
{
    region src = make_region(), val[3];
    static char t[MAX_LEN];
    unsigned long round, rounds = 1000000, pages = 0;
    int k;
    for (k = 0; k < 3; k++) val[k] = make_region();
    for (round = 0; round < rounds; round++) {
        int end = (int)(round & 1);
        xase_str s, word;
        xase_scanner sc;
        xase_block b;
        xase_pages pg;
        xase_str page;
        size_t pos = 0, off;
        for (k = 0; k < 3; k++) {
            values[k] = place(&val[k], t, make(t), (int)rnd(2));
            lo[k + 1] = values[k].p;
            hi[k + 1] = values[k].p + values[k].n;
        }
        s = place(&src, t, make(t), end);
        lo[0] = s.p;
        hi[0] = s.p + s.n;

        (void)xase_utf8_valid(s, &off);
        (void)xase_skip_bom(s);
        while (xase_key_next(s, &pos, &word)) {}
        (void)xase_key_eq(s, values[0]);
        (void)xase_find(s, values[1], &b);
        xase_scan_init(&sc, s);
        while (xase_scan_next(&sc, &b) == XASE_OK) {}
        xase_pages_init(&pg, s);
        while (xase_page_next(&pg, &page)) {
            if (xase_parse_page(page, look, NULL, sink, NULL, &off) == XASE_OK) pages++;
            (void)xase_parse_page(page, NULL, NULL, NULL, NULL, NULL);
        }
        (void)xase_parse_page(s, look, NULL, sink, NULL, &off);
    }
    printf("guard: %lu 回、解析できたページ %lu、要素 %lu、入力の外を指す要素 %lu\n", rounds, pages, events, outside);
    return outside != 0;
}
