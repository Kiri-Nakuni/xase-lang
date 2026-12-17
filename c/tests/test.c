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
/* 中核の単体テストと、乱数による異常入力テスト。
 * --vectors [回数 [種]] を付けると、ほかの言語の実装と比べるための入力と正解を出力する。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "../xase.h"

static int failures, cases;

typedef struct { char s[4096]; size_t n; } trace;

static bool record(void *user, const xase_event *ev)
{
    static const char *const mark[] = {
        "", "/", "$", "<e>", "</e>", "<s>", "</s>", "<t>", "</t>", "<+", "<-",
        "(", ":", ")(", ")", "!count", "!value:"};
    trace *t = user;
    const char *m = mark[ev->type];
    size_t k = strlen(m);
    if (t->n + k + ev->text.n + 2 > sizeof t->s) return false;
    memcpy(t->s + t->n, m, k);
    t->n += k;
    if (ev->text.n) memcpy(t->s + t->n, ev->text.p, ev->text.n);
    t->n += ev->text.n;
    if (ev->type == XASE_RANGE_BEGIN || ev->type == XASE_RANGE_END) t->s[t->n++] = '>';
    if (ev->type == XASE_VAR || ev->type == XASE_WARN_VALUE) t->s[t->n++] = ';';
    return true;
}

static const char *markup, *literal;

static xase_value look(void *user, xase_str name, xase_str *v)
{
    const char *s;
    (void)user;
    if (name.n != 1) return XASE_UNDEFINED;
    if (name.p[0] == 'x') s = markup;
    else if (name.p[0] == 'p') s = literal;
    else if (name.p[0] == 'z') s = "";
    else if (name.p[0] == 'n') s = "太郎";
    else if (name.p[0] == 'r') s = "たろう";
    else return XASE_UNDEFINED;
    if (!s) return XASE_UNDEFINED;
    v->p = s;
    v->n = strlen(s);
    return name.p[0] == 'p' ? XASE_LITERAL : XASE_MARKUP;
}

/* ---- ほかの言語の実装と比べるための出力 ----
 * 1行に1項目で、項目の中の欄はタブで区切る。\\ \t \n \r はエスケープする。
 *   V 変数名 markup|literal 値      次からの P で使う値。P を1つ読んだら捨てる
 *   P ページ                        ページを解析する
 *   E 種類の番号 位置 文字          要素。隣り合う TEXT は1つにまとめてある
 *   R 状態の番号 位置               P の結果。誤りなら、位置は誤りの場所
 *   S 原稿                          原稿を読む
 *   B 行番号 キー 本文              ブロック
 *   G ページ                        直前の B の本文を分けたもの
 *   R 状態の番号 行番号             S の結果。最後まで読めれば 1 0
 * 位置は、UTF-8 のバイト数で数える。 */
static bool dumping;

static void put(const char *p, size_t n)
{
    size_t i;
    for (i = 0; i < n; i++) {
        if (p[i] == '\\') fputs("\\\\", stdout);
        else if (p[i] == '\t') fputs("\\t", stdout);
        else if (p[i] == '\n') fputs("\\n", stdout);
        else if (p[i] == '\r') fputs("\\r", stdout);
        else putchar(p[i]);
    }
}

static bool dump_event(void *user, const xase_event *ev)
{
    bool *text = user; /* 直前が TEXT か */
    if (!*text || ev->type != XASE_TEXT) {
        if (*text) putchar('\n');
        printf("E\t%d\t%lu\t", (int)ev->type, (unsigned long)ev->offset);
    }
    put(ev->text.p, ev->text.n);
    *text = ev->type == XASE_TEXT;
    if (!*text) putchar('\n');
    return true;
}

static void dump_page(xase_str page, xase_lookup f, void *user)
{
    static const char *const names[] = {"x", "y", "p", "z", "n", "r"};
    size_t i, off = 0;
    bool text = false;
    xase_status st;
    for (i = 0; i < sizeof names / sizeof *names; i++) {
        xase_str name, v;
        xase_value k;
        name.p = names[i];
        name.n = 1;
        k = f(user, name, &v);
        if (k == XASE_UNDEFINED) continue;
        printf("V\t%s\t%s\t", names[i], k == XASE_LITERAL ? "literal" : "markup");
        put(v.p, v.n);
        putchar('\n');
    }
    fputs("P\t", stdout);
    put(page.p, page.n);
    putchar('\n');
    st = xase_parse_page(page, f, user, dump_event, &text, &off);
    printf("%sR\t%d\t%lu\n", text ? "\n" : "", (int)st, (unsigned long)off);
}

static void dump_source(xase_str src)
{
    xase_scanner sc;
    xase_block b;
    xase_pages pg;
    xase_str page, word;
    xase_status st;
    fputs("S\t", stdout);
    put(src.p, src.n);
    putchar('\n');
    xase_scan_init(&sc, xase_skip_bom(src));
    while ((st = xase_scan_next(&sc, &b)) == XASE_OK) {
        size_t pos = 0;
        bool first = true;
        printf("B\t%lu\t", (unsigned long)b.line);
        for (; xase_key_next(b.key, &pos, &word); first = false)
            printf("%s%.*s", first ? "" : " ", (int)word.n, word.p);
        putchar('\t');
        put(b.body.p, b.body.n);
        putchar('\n');
        xase_pages_init(&pg, b.body);
        while (xase_page_next(&pg, &page)) {
            fputs("G\t", stdout);
            put(page.p, page.n);
            putchar('\n');
        }
    }
    printf("R\t%d\t%lu\n", (int)st, (unsigned long)sc.err_line);
}

static void fail(int line, const char *in, const char *want, const char *got)
{
    failures++;
    printf("test.c:%d: [%s]\n  want %s\n  got  %s\n", line, in, want, got);
}

static void ok_(int line, const char *in, const char *want)
{
    trace t;
    xase_str page;
    size_t off = 0;
    xase_status st;
    cases++;
    t.n = 0;
    page.p = in;
    page.n = strlen(in);
    if (dumping) { dump_page(page, look, NULL); return; }
    st = xase_parse_page(page, look, NULL, record, &t, &off);
    t.s[t.n] = 0;
    if (st != XASE_OK) {
        sprintf(t.s, "error %d at %lu", (int)st, (unsigned long)off);
        fail(line, in, want, t.s);
    } else if (strcmp(t.s, want) != 0) {
        fail(line, in, want, t.s);
    }
}

static void bad_(int line, const char *in, xase_status want, size_t at)
{
    trace t;
    xase_str page;
    size_t off = 0;
    xase_status st;
    cases++;
    t.n = 0;
    page.p = in;
    page.n = strlen(in);
    if (dumping) { dump_page(page, look, NULL); return; }
    st = xase_parse_page(page, look, NULL, record, &t, &off);
    if (st != want || off != at || t.n) {
        char w[64], g[64];
        sprintf(w, "error %d at %lu", (int)want, (unsigned long)at);
        sprintf(g, "status %d at %lu, %lu bytes sent", (int)st, (unsigned long)off, (unsigned long)t.n);
        fail(line, in, w, g);
    }
}

#define OK(in, want) ok_(__LINE__, in, want)
#define BAD(in, st, at) bad_(__LINE__, in, st, at)
/* x に値を入れて解析する */
#define VAL(v, in, want) (markup = (v), ok_(__LINE__, in, want))
#define LIT(v, in, want) (literal = (v), ok_(__LINE__, in, want))
#define CHECK(c) (cases++, (dumping || (c)) ? (void)0 : fail(__LINE__, #c, "true", "false"))

static void inline_tests(void)
{
    OK("", "");
    OK("あ\nい\r\nう", "あ/い/う");
    OK("　字下げ", "　字下げ");
    OK("{漢字|かんじ}だ", "(漢字:かんじ)だ");
    OK("{漢字|かん|じ}", "(漢:かん)(字:じ)");
    OK("{漢字|か|ん|じ}", "!count(漢字:かんじ)");
    OK("{葛\xF3\xA0\x84\x80城|かつら|ぎ}", "(葛\xF3\xA0\x84\x80:かつら)(城:ぎ)");
    OK("{か\xE3\x82\x99字|が|じ}", "(か\xE3\x82\x99:が)(字:じ)");
    OK("{漢字|}", "漢字");
    OK("{漢字||}", "漢字");
    OK("{漢字|かん|}", "(漢:かん)(字:)");
    OK("{a\\|b|c\\}}", "(a|b:c})");
    BAD("{|x}", XASE_E_RUBY_EMPTY, 0);
    BAD("{漢字}", XASE_E_BRACE, 0);
    BAD("{漢字|x", XASE_E_BRACE, 0);
    BAD("a}", XASE_E_BRACE, 1);
    BAD("{a|*b*}", XASE_E_PLAIN, 3);
    BAD("{a|{b|c}}", XASE_E_BRACE, 3);
    BAD("{a|\nb}", XASE_E_PLAIN, 3);

    OK("*a*と**b**", "<e>a</e>と<s>b</s>");
    OK("**「重要」**です", "<s>「重要」</s>です");
    OK("***a***", "<s><e>a</e></s>");
    OK("*a**b***", "<e>a<s>b</s></e>");
    OK("**a*b*c**", "<s>a<e>b</e>c</s>");
    OK("*a\nb*", "<e>a/b</e>");
    BAD("a**b", XASE_E_EM_UNCLOSED, 1);
    BAD("****", XASE_E_RESERVED, 0);
    BAD("a****", XASE_E_EM_EMPTY, 3);
    BAD("*a**b*c**", XASE_E_EM_CROSSED, 5);

    OK("昭和^53^年", "昭和<t>53</t>年");
    BAD("^^", XASE_E_TCY, 0);
    BAD("^5", XASE_E_TCY, 0);
    BAD("^*a*^", XASE_E_PLAIN, 1);

    OK("\\s{a}x\\s{b}y\\e{a}z\\e{b}", "<+a>x<+b>y<-a>z<-b>");
    OK("\\s{a}*x\\e{a}y*", "<+a><e>x<-a>y</e>");
    OK("\\s{w}\\e{w}\\s{w}\\e{w}", "<+w><-w><+w><-w>");
    OK("\\\\s{q}", "\\s$q;");
    BAD("\\s{a}x", XASE_E_RANGE_UNCLOSED, 0);
    BAD("x\\e{a}", XASE_E_RANGE_UNOPENED, 1);
    BAD("\\s{a}\\s{a}\\e{a}\\e{a}", XASE_E_RANGE_NESTED, 0);
    BAD("\\s{あ}", XASE_E_RANGE_FORM, 0);
    BAD("{a|\\s{b}\\e{b}}", XASE_E_PLAIN, 3);

    OK("\\*\\{\\}\\\\", "*{}\\");
    BAD("\\n", XASE_E_ESCAPE, 0);
    BAD("a\\", XASE_E_ESCAPE, 1);
    OK("a_b_ _c_", "a_b_ _c_");
}

static void reserved_tests(void)
{
    static const char *const bad[] = {
        "# a", "###### a", "#", "> a", "- a", "+ a", "* a", "-", "1. a", "12) a", "1.",
        "---", "- - -", "***", "===", "=", "--", "    a", "\ta", "  \ta", "~~~",
        "| a |", "--- | ---", ":--|--:", "`a`", "a`", "[a](b)", "![a](b)", "[a][b]",
        "[a]: b", "[^1]", "<b>x", "</b>", "<!-- x -->", "<http://a>", "[a[b]](c)"};
    static const char *const good[] = {
        "#a", "####### a", "-a", "1.5", "1986年", "1234567890. a", "a # b", "a - b",
        "a | b", "~~", "[a]", "[a] (b)", "a [b]: c", "1 < 2", "<3", "<b", "a = b", "!a",
        "[a[b]]: c", "a]: b", "[a] ](b)"};
    size_t i;
    char two[64];
    for (i = 0; i < sizeof bad / sizeof *bad; i++) {
        xase_str p;
        cases++;
        p.p = bad[i];
        p.n = strlen(bad[i]);
        if (dumping) dump_page(p, look, NULL);
        else if (xase_parse_page(p, NULL, NULL, NULL, NULL, NULL) != XASE_E_RESERVED)
            fail(__LINE__, bad[i], "reserved", "other");
        sprintf(two, "x\n%s", bad[i]);
        p.p = two;
        p.n = strlen(two);
        if (dumping) dump_page(p, look, NULL);
        else if (xase_parse_page(p, NULL, NULL, NULL, NULL, NULL) != XASE_E_RESERVED)
            fail(__LINE__, two, "reserved", "other");
    }
    for (i = 0; i < sizeof good / sizeof *good; i++) OK(good[i], good[i]);
    OK("\\# a", "# a");
    OK("1\\. a", "1. a");
    OK("\\- a", "- a");
    OK("\\[a](b)", "[a](b)");
    OK("\\<b>", "<b>");
}

static void value_tests(void)
{
    OK("{u}です", "$u;です");
    OK("{{n}|{r}}は", "(太郎:たろう)は");
    OK("{{n}|た|ろう}", "(太:た)(郎:ろう)");
    OK("{{n}|{z}}", "太郎");
    OK("a{{z}|よみ}b", "ab");
    OK("a^{z}^b", "ab");
    OK("*{z}*", "<e></e>");
    OK("{{u}|よ|み|}", "($u;:よみ)");
    VAL("*a*と{漢|かん}", "<{x}", "<<e>a</e>と(漢:かん)");
    VAL("*sugo", "{x}*b*", "!value:x;*sugo<e>b</e>");
    VAL("a*b*c", "*{x}*", "<e>!value:x;a*b*c</e>");
    VAL("*a*", "**{x}**", "<s><e>a</e></s>");
    VAL("*a*", "\\*{x}", "*<e>a</e>");
    VAL("a|b", "{{x}|よ}", "!value:x;(a|b:よ)");
    VAL("a|b", "{x}", "a|b");
    VAL("a\\|b", "{{x}|よ}", "(a|b:よ)");
    VAL("*a*", "{{x}|よ}", "!value:x;(*a*:よ)");
    VAL("a\\", "{x}{n}", "!value:x;a\\太郎");
    VAL("a\n\nb", "{x}", "!value:x;a//b");
    VAL("a\nb", "{x}", "a/b");
    VAL("a\nb", "^{x}^", "!value:x;<t>a b</t>");
    VAL("{n}", "{x}", "$n;");
    VAL("{n}", "^{x}^", "<t>{n}</t>");
    VAL("\\s{w}a\\e{w}", "{x}", "<+w>a<-w>");
    VAL("\\s{w}a\\e{w}", "\\s{w}{x}\\e{w}", "<+w>!value:x;\\s{w}a\\e{w}<-w>");
    VAL("\\e{w}a\\s{w}", "\\s{w}{x}\\e{w}", "<+w>!value:x;\\e{w}a\\s{w}<-w>");
    VAL("# a", "{x}", "!value:x;# a");
    VAL("# a", "b{x}", "b# a");
    LIT("*sugo*", "{p}", "*sugo*");
    LIT("a\\*|{n}", "{{p}|よ}", "(a\\*|{n}:よ)");
    LIT("a\nb", "{p}", "a/b");
}

static void structure_tests(void)
{
    static const char src[] =
        "\xEF\xBB\xBF# 見出し\n\n```text\n```xase no 1\n```\n"
        "~~~\n```xase no 2\n```\n~~~\n"
        "````xase  main   E1\r\n\r\nあ\r\n\r\n \t\r\nい\r\n````\r\n```xase a\n```\nend";
    xase_str s, k;
    xase_block b;
    xase_pages pg;
    xase_scanner sc;
    size_t i;
    static const struct { const char *s; xase_status st; size_t line; } bad[] = {
        {"a\n```text\nb", XASE_E_FENCE_UNCLOSED, 2},
        {"~~~\n```\n", XASE_E_FENCE_UNCLOSED, 1},
        {"\n\n```xase a\n", XASE_E_FENCE_UNCLOSED, 3},
        {"```xase a\n ```\n", XASE_E_FENCE_UNCLOSED, 1},
        {" ```xase a\n```\n", XASE_E_FENCE_FORM, 1},
        {"\t```xase a\n```\n", XASE_E_FENCE_FORM, 1},
        {"~~~xase a\n~~~\n", XASE_E_FENCE_FORM, 1},
        {"```xase\n```\n", XASE_E_KEY, 1},
        {"```xase 鍵\n```\n", XASE_E_KEY, 1},
        {"a\n```xase a`b\n```\n\n```xase c\n```\n", XASE_E_KEY, 2}};

    s.p = src;
    s.n = sizeof src - 1;
    if (dumping) dump_source(s);
    k.p = "main E1";
    k.n = 7;
    CHECK(xase_find(s, k, &b) == XASE_OK);
    CHECK(b.line == 10);
    CHECK(b.heading.n == strlen("# 見出し\n"));
    xase_pages_init(&pg, b.body);
    CHECK(xase_page_next(&pg, &s) && s.n == 3 && memcmp(s.p, "あ", 3) == 0);
    CHECK(xase_page_next(&pg, &s) && s.n == 3 && memcmp(s.p, "い", 3) == 0);
    CHECK(!xase_page_next(&pg, &s));
    s.p = src;
    s.n = sizeof src - 1;
    k.n = 1;
    k.p = "a";
    CHECK(xase_find(s, k, &b) == XASE_OK && b.body.n == 0);
    xase_pages_init(&pg, b.body);
    CHECK(xase_page_next(&pg, &s) && s.n == 0);
    CHECK(!xase_page_next(&pg, &s));
    s.p = src;
    s.n = sizeof src - 1;
    k.p = "b";
    CHECK(xase_find(s, k, &b) == XASE_END);

    for (i = 0; i < sizeof bad / sizeof *bad; i++) {
        xase_status st;
        cases++;
        s.p = bad[i].s;
        s.n = strlen(bad[i].s);
        if (dumping) { dump_source(s); continue; }
        xase_scan_init(&sc, s);
        while ((st = xase_scan_next(&sc, &b)) == XASE_OK) {}
        if (st != bad[i].st || sc.err_line != bad[i].line) fail(__LINE__, bad[i].s, "error", "other");
        CHECK(xase_scan_next(&sc, &b) == st);
    }
}

/* 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。 */
static void long_tests(void)
{
    static const struct { const char *unit; xase_status st; } pages[] = {
        {"\\s{a}x\\e{a}", XASE_OK}, {"[a", XASE_OK}, {"[a]x", XASE_OK}, {"<a ", XASE_OK},
        {"[a\n", XASE_OK}, {"[a[b]: ", XASE_OK}, {"{<a|[}", XASE_OK}, {"*a*b", XASE_OK}};
    const size_t count = 100000;
    size_t i, k;
    for (i = 0; i < sizeof pages / sizeof *pages; i++) {
        size_t n = strlen(pages[i].unit);
        char *p = malloc(n * count);
        xase_str s;
        clock_t t;
        if (!p) exit(1);
        for (k = 0; k < count; k++) memcpy(p + k * n, pages[i].unit, n);
        s.p = p;
        s.n = n * count - (p[n * count - 1] == '\n');
        t = clock();
        CHECK(xase_parse_page(s, NULL, NULL, NULL, NULL, NULL) == pages[i].st);
        if (clock() - t > 5 * CLOCKS_PER_SEC) fail(__LINE__, pages[i].unit, "linear time", "too slow");
        free(p);
    }
}

static void limit_tests(void)
{
    char in[512] = "", want[512] = "", t[16], x[16];
    int i;
    for (i = 0; i < 16; i++) { sprintf(t, "\\s{%d}", i); strcat(in, t); sprintf(t, "<+%d>", i); strcat(want, t); }
    strcpy(x, "\\s{w}\\e{w}");
    strcat(in, "{x}");
    strcat(want, "!value:x;\\s{w}\\e{w}");
    for (i = 0; i < 16; i++) { sprintf(t, "\\e{%d}", i); strcat(in, t); sprintf(t, "<-%d>", i); strcat(want, t); }
    VAL(x, in, want); /* 16個は開ける。値の中の17個目は、値だけが文字どおりになる */
    in[0] = 0;
    for (i = 0; i < 17; i++) { sprintf(t, "\\s{%d}", i); strcat(in, t); }
    BAD(in, XASE_E_RANGE_LIMIT, 10 * 5 + 6 * 6);
}

/* ---- 異常入力 ---- */

static unsigned long seed = 12345;
static unsigned rnd(unsigned n)
{
    seed = (seed * 1103515245UL + 12345UL) & 0xFFFFFFFFUL;
    return (unsigned)(seed >> 16) % n;
}

static char *make(size_t *n)
{
    static const char *const bits[] = {
        "*", "**", "{", "}", "|", "^", "\\", "\\s{a}", "\\e{a}", "\\s{", "{x}", "{y}", "{u}",
        "\n", "\r\n", "\n\n", "```", "```xase a\n", "~~~", "a", "漢", "\xE3\x82\x99", "\xE2\x80\x8D",
        "\xE6", "\xFF", "#", " ", "\t", "[", "]", "]:", "](", "\\s{b}", "\\e{b}", "<", ">", "`", "-", "1. ", "{漢字|か|じ}", "{{x}|{y}}",
        "{p}", "^", "𠮷", "\xF3\xA0\x84\x80", "{{x}𠮷|か|じ}"};
    char t[1024], *r;
    unsigned k = rnd(14);
    *n = 0;
    while (k--) {
        const char *b = bits[rnd(sizeof bits / sizeof *bits)];
        if (dumping && (b[0] == '\xE6' || b[0] == '\xFF') && !b[1]) continue; /* UTF-8 として不正 */
        memcpy(t + *n, b, strlen(b));
        *n += strlen(b);
    }
    r = malloc(*n ? *n : 1); /* 終わりを1バイトでも越えれば ASan が止める */
    if (!r) exit(1);
    memcpy(r, t, *n);
    return r;
}

typedef struct { xase_str v[4]; bool unstable; } values;

static xase_value fuzz_look(void *user, xase_str name, xase_str *v)
{
    values *w = user;
    unsigned k = name.n && name.p[0] == 'x' ? 0 : 1;
    if (name.n && name.p[0] == 'u') return XASE_UNDEFINED;
    if (dumping && (name.n != 1 || name.p[0] < 'p')) return XASE_UNDEFINED; /* 出力しない名前 */
    if (name.n && name.p[0] == 'p') { *v = w->v[2]; return XASE_LITERAL; }
    if (w->unstable) k = rnd(4);
    *v = w->v[k];
    return w->unstable && rnd(3) == 0 ? XASE_LITERAL : XASE_MARKUP;
}

typedef struct { int em, strong, tcy, ruby; size_t sum; bool good; unsigned stop; } balance;

static bool weigh(void *user, const xase_event *ev)
{
    balance *b = user;
    size_t i;
    for (i = 0; i < ev->text.n; i++) b->sum += (unsigned char)ev->text.p[i];
    switch (ev->type) {
    case XASE_EM_BEGIN: if (b->em++) b->good = false; break;
    case XASE_EM_END: if (--b->em) b->good = false; break;
    case XASE_STRONG_BEGIN: if (b->strong++) b->good = false; break;
    case XASE_STRONG_END: if (--b->strong) b->good = false; break;
    case XASE_TCY_BEGIN: b->tcy++; break;
    case XASE_TCY_END: b->tcy--; break;
    case XASE_RUBY_BEGIN: if (b->ruby++) b->good = false; break;
    case XASE_RUBY_END: b->ruby--; break;
    default: break;
    }
    return !b->stop || --b->stop;
}

static void fuzz(unsigned long rounds)
{
    unsigned long r, parsed = 0;
    for (r = 0; r < rounds; r++) {
        values w;
        size_t i;
        char *in[5];
        xase_str src;
        xase_scanner sc;
        xase_block b;
        xase_pages pg;
        xase_str page;
        for (i = 0; i < 4; i++) {
            in[i] = make(&w.v[i].n);
            w.v[i].p = in[i];
        }
        in[4] = make(&src.n);
        src.p = in[4];
        w.unstable = rnd(4) == 0;
        xase_scan_init(&sc, src);
        while (xase_scan_next(&sc, &b) == XASE_OK) {}
        xase_pages_init(&pg, src);
        while (xase_page_next(&pg, &page)) {
            balance z;
            xase_status st, alone = xase_parse_page(page, NULL, NULL, NULL, NULL, NULL);
            memset(&z, 0, sizeof z);
            z.good = true;
            z.stop = rnd(8) == 0 ? 1 + rnd(5) : 0;
            st = xase_parse_page(page, fuzz_look, &w, weigh, &z, NULL);
            /* 値は、原稿の構文の正しさを変えない */
            if (st != XASE_STOPPED && st != alone) fail(__LINE__, "fuzz", "same status", "differs");
            if (st == XASE_OK) parsed++;
            if (st == XASE_OK && (!z.good || z.em || z.strong || z.tcy || z.ruby))
                fail(__LINE__, "fuzz", "balanced", "unbalanced");
        }
        for (i = 0; i < 5; i++) free(in[i]);
        if (failures > 10) return;
    }
    cases++;
    printf("fuzz: %lu rounds, %lu pages parsed\n", rounds, parsed);
}

static void random_vectors(unsigned long rounds)
{
    while (rounds--) {
        values w;
        char *in[5];
        size_t i;
        xase_str src;
        w.unstable = false;
        for (i = 0; i < 4; i++) {
            in[i] = make(&w.v[i].n);
            w.v[i].p = in[i];
        }
        in[4] = make(&src.n);
        src.p = in[4];
        dump_page(src, fuzz_look, &w);
        dump_source(src);
        for (i = 0; i < 5; i++) free(in[i]);
    }
}

int main(int argc, char **argv)
{
    if (argc > 1 && strcmp(argv[1], "--vectors") == 0) {
        dumping = true;
        if (argc > 3) seed = strtoul(argv[3], NULL, 10);
        inline_tests();
        reserved_tests();
        value_tests();
        structure_tests();
        limit_tests();
        random_vectors(argc > 2 ? strtoul(argv[2], NULL, 10) : 100000);
        return ferror(stdout) || fflush(stdout) != 0;
    }
    inline_tests();
    reserved_tests();
    value_tests();
    structure_tests();
    limit_tests();
    long_tests();
    fuzz(2000000);
    printf("%d cases, %d failures\n", cases, failures);
    return failures != 0;
}
