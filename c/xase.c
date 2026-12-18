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
#include "xase.h"

/* ---- 文字 ---- */

static bool is_ws(char c) { return c == ' ' || c == '\t'; }

static bool is_digit(char c) { return c >= '0' && c <= '9'; }

static bool is_alpha(char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static bool is_ident(char c)
{
    return is_alpha(c) || is_digit(c) || c == '_' || c == '.' || c == '-';
}

static bool is_punct(char c)
{
    return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') ||
           (c >= '[' && c <= '`') || (c >= '{' && c <= '~');
}

static xase_str slice(const char *s, size_t b, size_t e)
{
    xase_str r;
    r.p = s + b;
    r.n = e - b;
    return r;
}

static xase_str none(void)
{
    xase_str r;
    r.p = NULL;
    r.n = 0;
    return r;
}

static bool str_eq(xase_str a, xase_str b)
{
    size_t i;
    if (a.n != b.n) return false;
    for (i = 0; i < a.n; i++)
        if (a.p[i] != b.p[i]) return false;
    return true;
}

/* i から1文字を読み、バイト数を返す。不正なら1バイトを1文字とみなす。 */
static size_t decode(const char *s, size_t n, size_t i, unsigned long *cp, bool *ok)
{
    unsigned long c = (unsigned char)s[i], min;
    size_t len, k;

    *ok = true;
    *cp = c;
    if (c < 0x80) return 1;
    if (c >= 0xC2 && c <= 0xDF) { len = 2; c &= 0x1F; min = 0x80; }
    else if (c >= 0xE0 && c <= 0xEF) { len = 3; c &= 0x0F; min = 0x800; }
    else if (c >= 0xF0 && c <= 0xF4) { len = 4; c &= 0x07; min = 0x10000; }
    else { *ok = false; return 1; }
    if (n - i < len) { *ok = false; return 1; }
    for (k = 1; k < len; k++) {
        unsigned long d = (unsigned char)s[i + k];
        if ((d & 0xC0) != 0x80) { *ok = false; return 1; }
        c = (c << 6) | (d & 0x3F);
    }
    if (c < min || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) {
        *ok = false;
        return 1;
    }
    *cp = c;
    return len;
}

/* 直前の文字に付き、ルビの文字数に数えないもの。 */
static bool is_extender(unsigned long c)
{
    return (c >= 0x0300 && c <= 0x036F) || (c >= 0x1AB0 && c <= 0x1AFF) ||
           (c >= 0x1DC0 && c <= 0x1DFF) || c == 0x200D ||
           (c >= 0x20D0 && c <= 0x20FF) || c == 0x3099 || c == 0x309A ||
           (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFE20 && c <= 0xFE2F) ||
           (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F) ||
           (c >= 0xE0100 && c <= 0xE01EF);
}

xase_str xase_skip_bom(xase_str s)
{
    if (s.n >= 3 && (unsigned char)s.p[0] == 0xEF &&
        (unsigned char)s.p[1] == 0xBB && (unsigned char)s.p[2] == 0xBF) {
        s.p += 3;
        s.n -= 3;
    }
    return s;
}

bool xase_utf8_valid(xase_str s, size_t *off)
{
    size_t i = 0;
    while (i < s.n) {
        unsigned long cp;
        bool ok;
        size_t len = decode(s.p, s.n, i, &cp, &ok);
        if (!ok || cp == 0) {
            if (off) *off = i;
            return false;
        }
        i += len;
    }
    return true;
}

/* ---- 原稿 ---- */

/* pos から始まる行の、改行を除いた終わりを返し、*next に次の行を入れる。 */
static size_t line_end(const char *s, size_t n, size_t pos, size_t *next)
{
    size_t e = pos;
    while (e < n && s[e] != '\n') e++;
    *next = e < n ? e + 1 : e;
    if (e < n && e > pos && s[e - 1] == '\r') e--;
    return e;
}

static bool is_blank(const char *s, size_t b, size_t e)
{
    for (; b < e; b++)
        if (!is_ws(s[b])) return false;
    return true;
}

typedef struct {
    size_t indent; /* 行頭の空白の幅。タブは4と数える */
    char ch;
    size_t count;
    size_t info, end;
} fence;

static bool info_is_xase(const char *s, const fence *f)
{
    size_t i = f->info;
    return f->end - i >= 4 && s[i] == 'x' && s[i + 1] == 'a' &&
           s[i + 2] == 's' && s[i + 3] == 'e' &&
           (f->end - i == 4 || is_ws(s[i + 4]));
}

/* [b, e) がコードブロックの区切りなら true。 */
static bool read_fence(const char *s, size_t b, size_t e, fence *f)
{
    size_t i = b, k;
    f->indent = 0;
    for (; i < e && is_ws(s[i]); i++) f->indent += s[i] == '\t' ? 4 : 1;
    if (i == e || (s[i] != '`' && s[i] != '~')) return false;
    f->ch = s[i];
    for (k = i; k < e && s[k] == f->ch; k++) {}
    f->count = k - i;
    if (f->count < 3) return false;
    while (k < e && is_ws(s[k])) k++;
    while (e > k && is_ws(s[e - 1])) e--;
    f->info = k;
    f->end = e;
    /* CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
     * 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。 */
    if (f->ch == '`' && !info_is_xase(s, f))
        for (; k < e; k++)
            if (s[k] == '`') return false;
    return true;
}

static bool closes(const fence *f, const fence *open, bool strict)
{
    return f->ch == open->ch && f->count >= open->count &&
           f->info == f->end && f->indent <= (strict ? 0u : 3u);
}

/* 見出しの行なら true。 */
static bool is_heading(const char *s, size_t b, size_t e)
{
    size_t i = b, k;
    while (i < e && s[i] == ' ') i++;
    if (i - b > 3) return false;
    for (k = i; k < e && s[k] == '#'; k++) {}
    return k - i >= 1 && k - i <= 6 && (k == e || is_ws(s[k]));
}

void xase_scan_init(xase_scanner *sc, xase_str src)
{
    sc->src = src;
    sc->pos = 0;
    sc->line = 1;
    sc->err_line = 0;
    sc->st = XASE_OK;
}

static xase_status scan_fail(xase_scanner *sc, xase_status st, size_t line)
{
    sc->st = st;
    sc->err_line = line;
    return st;
}

xase_status xase_scan_next(xase_scanner *sc, xase_block *out)
{
    const char *s = sc->src.p;
    size_t n = sc->src.n, pos = sc->pos, line = sc->line;
    xase_str heading = none();

    if (sc->st != XASE_OK) return sc->st;

    while (pos < n) {
        size_t next, e = line_end(s, n, pos, &next), q, qline;
        fence f, c;
        bool xase;

        if (!read_fence(s, pos, e, &f)) {
            if (is_heading(s, pos, e)) heading = slice(s, pos, next);
            pos = next;
            line++;
            continue;
        }
        xase = info_is_xase(s, &f);
        if (xase && (f.indent > 0 || f.ch != '`'))
            return scan_fail(sc, XASE_E_FENCE_FORM, line);
        if (f.indent > 3) { /* 字下げによるコードの一部 */
            pos = next;
            line++;
            continue;
        }

        /* 終了行を探す */
        q = next;
        qline = line + 1;
        for (;;) {
            size_t qnext, qe;
            if (q >= n) return scan_fail(sc, XASE_E_FENCE_UNCLOSED, line);
            qe = line_end(s, n, q, &qnext);
            if (read_fence(s, q, qe, &c) && closes(&c, &f, xase)) {
                if (xase) {
                    size_t k = f.info + 4, be = q, i;
                    while (k < f.end && is_ws(s[k])) k++;
                    if (k == f.end) return scan_fail(sc, XASE_E_KEY, line);
                    for (i = k; i < f.end; i++)
                        if (!is_ws(s[i]) && !is_ident(s[i]))
                            return scan_fail(sc, XASE_E_KEY, line);
                    if (be > next) be--;
                    if (be > next && s[be - 1] == '\r') be--;
                    out->key = slice(s, k, f.end);
                    out->body = slice(s, next, be);
                    out->heading = heading;
                    out->section = sc->pos;
                    out->begin = pos;
                    out->end = qnext;
                    out->line = line;
                    sc->pos = qnext;
                    sc->line = qline + 1;
                    return XASE_OK;
                }
                pos = qnext;
                line = qline + 1;
                break;
            }
            q = qnext;
            qline++;
        }
    }
    return XASE_END;
}

bool xase_key_next(xase_str key, size_t *pos, xase_str *word)
{
    size_t i = *pos, b;
    while (i < key.n && is_ws(key.p[i])) i++;
    b = i;
    while (i < key.n && !is_ws(key.p[i])) i++;
    *pos = i;
    if (b == i) return false;
    *word = slice(key.p, b, i);
    return true;
}

bool xase_key_eq(xase_str a, xase_str b)
{
    size_t i = 0, j = 0;
    for (;;) {
        xase_str x, y;
        bool p = xase_key_next(a, &i, &x), q = xase_key_next(b, &j, &y);
        if (!p || !q) return p == q;
        if (!str_eq(x, y)) return false;
    }
}

xase_status xase_find(xase_str src, xase_str key, xase_block *out)
{
    xase_scanner sc;
    xase_status st;
    xase_scan_init(&sc, xase_skip_bom(src));
    while ((st = xase_scan_next(&sc, out)) == XASE_OK)
        if (xase_key_eq(out->key, key)) return XASE_OK;
    return st;
}

/* ---- ページ ---- */

void xase_pages_init(xase_pages *pg, xase_str body)
{
    pg->body = body;
    pg->pos = 0;
    pg->started = false;
}

bool xase_page_next(xase_pages *pg, xase_str *page)
{
    const char *s = pg->body.p;
    size_t n = pg->body.n, pos = pg->pos, next, e, b, last;

    while (pos < n) {
        e = line_end(s, n, pos, &next);
        if (!is_blank(s, pos, e)) break;
        pos = next;
    }
    if (pos >= n) {
        bool first = !pg->started;
        pg->started = true;
        pg->pos = n;
        page->p = s;
        page->n = 0;
        return first;
    }
    b = last = pos;
    while (pos < n) {
        e = line_end(s, n, pos, &next);
        if (is_blank(s, pos, e)) break;
        last = e;
        pos = next;
    }
    pg->pos = pos;
    pg->started = true;
    *page = slice(s, b, last);
    return true;
}

/* ---- 本文 ---- */

/* 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態。 */
typedef struct {
    size_t done;   /* ここより前の記号は調べ終えた */
    size_t depth;  /* 閉じていない [ の数 */
    bool label;    /* 直前の角括弧が、行頭で開いた [ か */
    bool no_gt;    /* done より後ろに > がない */
} inline_state;

/* 原稿の1ページ、または記法として読む値ひとつ。 */
typedef struct frag {
    const char *s;
    size_t n;
    const struct frag *up; /* 値なら、変数が置かれた側 */
    size_t up_pos;
    bool line_start;       /* 先頭が行頭か */
    bool em, strong;       /* 外側で開いている強調 */
    inline_state q;
} frag;

typedef struct {
    xase_lookup lookup;
    void *lookup_user;
    xase_sink sink; /* NULL なら検査だけ */
    void *sink_user;
    bool stopped;
    xase_str pend; /* まとめて知らせるために溜めた文字 */
    size_t pend_off;
    const char *range[XASE_MAX_RANGES]; /* 開いている範囲の名前。開いた順 */
    size_t ranges;
} parser;

static void send(parser *P, xase_event_type type, xase_str text, size_t off)
{
    xase_event ev;
    if (!P->sink || P->stopped) return;
    ev.type = type;
    ev.text = text;
    ev.offset = off;
    if (!P->sink(P->sink_user, &ev)) P->stopped = true;
}

static void flush(parser *P)
{
    if (P->pend.n) send(P, XASE_TEXT, P->pend, P->pend_off);
    P->pend = none();
}

static void emit(parser *P, xase_event_type type, xase_str text, size_t off)
{
    if (!P->sink) return;
    flush(P);
    send(P, type, text, off);
}

static void emit_text(parser *P, const char *p, size_t n, size_t off)
{
    if (!P->sink || n == 0) return;
    if (P->pend.n && P->pend.p + P->pend.n == p) {
        P->pend.n += n;
        return;
    }
    flush(P);
    P->pend.p = p;
    P->pend.n = n;
    P->pend_off = off;
}

static xase_value get_value(parser *P, xase_str name, xase_str *v)
{
    xase_value k;
    *v = none();
    k = P->lookup ? P->lookup(P->lookup_user, name, v) : XASE_UNDEFINED;
    if (!v->p) v->n = 0;
    return k;
}

/* s[i] から識別子と } が続けば true。*end は } の次。 */
static bool read_name(const char *s, size_t n, size_t i, xase_str *name, size_t *end)
{
    size_t b = i;
    while (i < n && is_ident(s[i])) i++;
    if (i == b || i >= n || s[i] != '}') return false;
    *name = slice(s, b, i);
    *end = i + 1;
    return true;
}

/* 改行のバイト数。改行でなければ 0。 */
static size_t newline(const char *s, size_t n, size_t i)
{
    if (s[i] == '\n') return 1;
    if (s[i] == '\r' && i + 1 < n && s[i + 1] == '\n') return 2;
    return 0;
}

/* s[i] が行の終わり(入力の終わり、LF、または LF が続く CR)なら true。line_end と同じ区切り方。 */
static bool at_eol(const char *s, size_t n, size_t i)
{
    return i >= n || s[i] == '\n' || (s[i] == '\r' && i + 1 < n && s[i + 1] == '\n');
}

/* 行頭の予約記法なら true。行末を先に探さず、前から読みながら判定し、
 * 答えが決まれば行の残りは読まない。長い行でも、ほとんどは数バイトで終わる。 */
static bool reserved_line(const char *s, size_t n, size_t b)
{
    size_t i = b, k, marks = 0, last;
    char c;
    bool same = true, table = true, bar = false, dash = false;

    for (k = b; !at_eol(s, n, k) && is_ws(s[k]); k++) {}
    if (at_eol(s, n, k)) return false; /* 空白だけの行 */
    while (s[i] == ' ') i++;
    if (i - b > 3 || s[i] == '\t') return true;
    c = s[i];
    if (c == '>' || c == '|') return true;
    if (c == '#') {
        for (k = i; k < n && s[k] == '#'; k++) {}
        if (k - i <= 6 && (at_eol(s, n, k) || is_ws(s[k]))) return true;
    }
    if ((c == '-' || c == '+' || c == '*') && (at_eol(s, n, i + 1) || is_ws(s[i + 1])))
        return true;
    if (is_digit(c)) { /* 数字で始まる行は、水平線にも表にもならない */
        for (k = i; k < n && is_digit(s[k]); k++) {}
        return k - i <= 9 && k < n && (s[k] == '.' || s[k] == ')') &&
               (at_eol(s, n, k + 1) || is_ws(s[k + 1]));
    }
    if (c == '~' && i + 2 < n && s[i + 1] == '~' && s[i + 2] == '~') return true;

    /* 水平線、下線式の見出し、表の区切り行。どれにもならないと分かれば打ち切る */
    last = i; /* 最後の空白でない文字の次 */
    for (k = i; (same || table) && !at_eol(s, n, k); k++) {
        char d = s[k];
        if (d == c) marks++;
        else if (!is_ws(d)) same = false;
        if (!is_ws(d)) last = k + 1;
        if (d == '|') bar = true;
        else if (d == '-') dash = true;
        else if (d != ':' && !is_ws(d)) table = false;
    }
    if (same && marks == last - i && (c == '=' || c == '-')) return true;
    if (same && marks >= 3 && (c == '*' || c == '-')) return true;
    return table && bar && dash;
}

/* 本文の解析で、普通の文字として読めないもの */
static bool is_special(char c)
{
    switch (c) {
    case '\n': case '\r': case '\\': case '*': case '^': case '{': case '}':
    case '`': case '<': case '[': case ']':
        return true;
    default:
        return false;
    }
}

static void inline_init(inline_state *q)
{
    q->done = q->depth = 0;
    q->label = q->no_gt = false;
}

/* s[i] で文中の予約記法だと分かれば true。リンクは ] で分かる。
 * i は前から順に渡す。同じ場所を渡し直してもよい。 */
static bool reserved_inline(const char *s, size_t n, size_t i, inline_state *q)
{
    size_t k;
    char c = s[i], d;

    if (c != '`' && c != '<' && c != '[' && c != ']') return false;
    if (i < q->done) return false;
    q->done = i + 1;
    d = i + 1 < n ? s[i + 1] : '\0';

    if (c == '`') return true;
    if (c == '<') {
        if (!is_alpha(d) && d != '/' && d != '!' && d != '?' && d != '@')
            return false;
        for (k = i + 1; !q->no_gt && k < n; k++)
            if (s[k] == '>') return true;
        q->no_gt = true;
        return false;
    }
    if (c == '[') {
        if (d == '^') return true;
        for (k = i; k > 0 && s[k - 1] == ' '; k--) {}
        q->label = k == 0 || s[k - 1] == '\n';
        q->depth++;
        return false;
    }
    if (q->depth == 0) return false;
    if (d == '(' || d == '[' || (d == ':' && q->label)) return true;
    q->depth--;
    q->label = false;
    return false;
}

/* ---- 名前付き範囲 ---- */

/* open は \s{ の直後を指し、} で終わる。 */
static bool same_range(const char *open, xase_str name)
{
    size_t k;
    for (k = 0; k < name.n; k++)
        if (open[k] != name.p[k]) return false;
    return open[k] == '}';
}

/* 開いている範囲のうち name の番号。なければ P->ranges。 */
static size_t find_range(const parser *P, xase_str name)
{
    size_t k;
    for (k = 0; k < P->ranges && !same_range(P->range[k], name); k++) {}
    return k;
}

/* ---- ルビと縦中横の中 ---- */

typedef enum { IN_RUBY, IN_TCY } plain_ctx;

/* 文字、エスケープ、変数だけを i から読み、区切りの位置を *end に入れる。
 * 区切りがなければ *end は n。 */
static xase_status scan_plain(const char *s, size_t n, size_t i, plain_ctx ctx,
                              inline_state *q, size_t *end)
{
    while (i < n) {
        char c = s[i];
        xase_str name;
        size_t k;
        if (ctx == IN_RUBY ? (c == '|' || c == '}') : c == '^') break;
        *end = i;
        if (c == '\\') {
            if (i + 1 < n && is_punct(s[i + 1])) { i += 2; continue; }
            if (i + 2 < n && (s[i + 1] == 's' || s[i + 1] == 'e') && s[i + 2] == '{')
                return XASE_E_PLAIN;
            return XASE_E_ESCAPE;
        }
        if (c == '{') {
            if (!read_name(s, n, i + 1, &name, &k)) return XASE_E_BRACE;
            i = k;
            continue;
        }
        if (c == '}') return XASE_E_BRACE;
        if (c == '*' || c == '^' || newline(s, n, i)) return XASE_E_PLAIN;
        if (reserved_inline(s, n, i, q)) return XASE_E_RESERVED;
        i++;
    }
    *end = i;
    return XASE_OK;
}

/* 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。 */
static bool plain_value_ok(xase_str v, plain_ctx ctx)
{
    size_t end;
    inline_state q;
    inline_init(&q);
    return scan_plain(v.p, v.n, 0, ctx, &q, &end) == XASE_OK && end == v.n;
}

/* 変数の値に入りながら、1文字ずつ取り出す。 */
typedef struct {
    const char *s;
    size_t i, end;
    plain_ctx ctx;
    bool in_value, literal;
    xase_str v;
    size_t vi;
    bool any, joined; /* 1文字でも読んだか、直前が ZWJ か */
} plain_iter;

typedef enum { IT_END, IT_CHAR, IT_VAR } it_kind;

static void iter_init(plain_iter *it, const char *s, size_t b, size_t e, plain_ctx ctx)
{
    it->s = s;
    it->i = b;
    it->end = e;
    it->ctx = ctx;
    it->in_value = it->literal = false;
    it->v = none();
    it->vi = 0;
    it->any = it->joined = false;
}

/* *out は文字か変数名。*start は、ルビの文字数に数える文字なら true。 */
static it_kind iter_next(parser *P, plain_iter *it, xase_str *out, bool *start)
{
    static const char space[] = " ";
    for (;;) {
        const char *s;
        size_t n, *i, len;
        unsigned long cp;
        bool ok;

        if (it->in_value && it->vi >= it->v.n) it->in_value = false;
        if (it->in_value) {
            s = it->v.p; n = it->v.n; i = &it->vi;
        } else {
            if (it->i >= it->end) return IT_END;
            s = it->s; n = it->end; i = &it->i;
            if (s[*i] == '{') {
                xase_str name;
                size_t k = *i + 1;
                xase_value kind;
                if (!read_name(s, n, k, &name, &k)) return IT_END; /* 検査済み */
                *i = k;
                kind = get_value(P, name, &it->v);
                if (kind == XASE_UNDEFINED) {
                    it->any = true;
                    it->joined = false;
                    *out = name;
                    *start = true;
                    return IT_VAR;
                }
                it->literal = kind == XASE_LITERAL || !plain_value_ok(it->v, it->ctx);
                it->vi = 0;
                it->in_value = true;
                continue;
            }
        }
        if (s[*i] == '\\' && !(it->in_value && it->literal) && *i + 1 < n) (*i)++;
        len = newline(s, n, *i);
        if (len) {
            *i += len;
            *out = slice(space, 0, 1);
            *start = true;
            it->any = true;
            it->joined = false;
            return IT_CHAR;
        }
        len = decode(s, n, *i, &cp, &ok);
        *out = slice(s, *i, *i + len);
        *i += len;
        *start = !it->any || (!it->joined && !is_extender(cp));
        it->any = true;
        it->joined = cp == 0x200D;
        return IT_CHAR;
    }
}

static bool plain_empty(parser *P, const char *s, size_t b, size_t e, plain_ctx ctx)
{
    plain_iter it;
    xase_str t;
    bool start;
    iter_init(&it, s, b, e, ctx);
    return iter_next(P, &it, &t, &start) == IT_END;
}

static void emit_item(parser *P, it_kind k, xase_str t, size_t off)
{
    if (k == IT_VAR) emit(P, XASE_VAR, t, off);
    else emit_text(P, t.p, t.n, off);
}

static void emit_plain(parser *P, const char *s, size_t b, size_t e, plain_ctx ctx, size_t off)
{
    plain_iter it;
    xase_str t;
    bool start;
    it_kind k;
    iter_init(&it, s, b, e, ctx);
    while ((k = iter_next(P, &it, &t, &start)) != IT_END) emit_item(P, k, t, off);
}

/* [b, e) にある変数のうち、閉じていない値を警告する。 */
static void warn_values(parser *P, const char *s, size_t b, size_t e, plain_ctx ctx, size_t off)
{
    while (b < e) {
        xase_str name, v;
        if (s[b] == '\\') { b += 2; continue; }
        if (s[b] == '{' && read_name(s, e, b + 1, &name, &b)) {
            if (get_value(P, name, &v) == XASE_MARKUP && !plain_value_ok(v, ctx))
                emit(P, XASE_WARN_VALUE, name, off);
            continue;
        }
        b++;
    }
}

/* s[at] の { から始まるルビ。値の中でも使えるが、その中の変数は展開しない。 */
static xase_status parse_ruby(parser *P, frag *f, size_t at, size_t *next,
                              size_t off, size_t *err)
{
    const char *s = f->s;
    size_t n = f->n, base = at + 1, base_end, i, end = 0, readings = 0, count = 0;
    xase_status st;
    bool known = true, start, all_empty = true, mono;
    plain_iter it;
    xase_str t;
    it_kind k;
    xase_lookup saved = P->lookup;

    st = scan_plain(s, n, base, IN_RUBY, &f->q, &base_end);
    if (st != XASE_OK) { *err = base_end; return st; }
    if (base_end >= n || s[base_end] == '}') { *err = at; return XASE_E_BRACE; }
    if (base_end == base) { *err = at; return XASE_E_RUBY_EMPTY; }

    if (f->up) P->lookup = NULL;
    for (i = base_end; i < n && s[i] == '|'; i = end) {
        st = scan_plain(s, n, i + 1, IN_RUBY, &f->q, &end);
        if (st != XASE_OK) { *err = end; P->lookup = saved; return st; }
        readings++;
        if (P->sink && !plain_empty(P, s, i + 1, end, IN_RUBY)) all_empty = false;
    }
    if (i >= n) { *err = at; P->lookup = saved; return XASE_E_BRACE; }
    *next = end + 1;
    if (!P->sink) { P->lookup = saved; return XASE_OK; }

    warn_values(P, s, base, end, IN_RUBY, off);
    iter_init(&it, s, base, base_end, IN_RUBY);
    while ((k = iter_next(P, &it, &t, &start)) != IT_END) {
        if (k == IT_VAR) known = false;
        else if (start) count++;
    }
    if (known && count == 0) { /* 値が空で親文字がなくなった */
        P->lookup = saved;
        return XASE_OK;
    }
    if (readings > 1 && known && count != readings)
        emit(P, XASE_WARN_RUBY_COUNT, none(), off);
    if (all_empty) {
        emit_plain(P, s, base, base_end, IN_RUBY, off);
        P->lookup = saved;
        return XASE_OK;
    }
    mono = readings > 1 && known && count == readings;
    emit(P, XASE_RUBY_BEGIN, none(), off);
    if (mono) {
        size_t r = base_end, re = 0;
        bool first = true;
        iter_init(&it, s, base, base_end, IN_RUBY);
        while ((k = iter_next(P, &it, &t, &start)) != IT_END) {
            if (start && !first) {
                (void)scan_plain(s, n, r + 1, IN_RUBY, &f->q, &re);
                emit(P, XASE_RUBY_READING, none(), off);
                emit_plain(P, s, r + 1, re, IN_RUBY, off);
                emit(P, XASE_RUBY_NEXT, none(), off);
                r = re;
            }
            first = false;
            emit_item(P, k, t, off);
        }
        (void)scan_plain(s, n, r + 1, IN_RUBY, &f->q, &re);
        emit(P, XASE_RUBY_READING, none(), off);
        emit_plain(P, s, r + 1, re, IN_RUBY, off);
    } else {
        size_t re = 0;
        emit_plain(P, s, base, base_end, IN_RUBY, off);
        emit(P, XASE_RUBY_READING, none(), off);
        for (i = base_end; s[i] == '|'; i = re) {
            (void)scan_plain(s, n, i + 1, IN_RUBY, &f->q, &re);
            emit_plain(P, s, i + 1, re, IN_RUBY, off);
        }
    }
    emit(P, XASE_RUBY_END, none(), off);
    P->lookup = saved;
    return XASE_OK;
}

static xase_status parse_tcy(parser *P, frag *f, size_t at, size_t *next,
                             size_t off, size_t *err)
{
    size_t end;
    xase_lookup saved = P->lookup;
    xase_status st = scan_plain(f->s, f->n, at + 1, IN_TCY, &f->q, &end);
    if (st != XASE_OK) { *err = end; return st; }
    if (end >= f->n || end == at + 1) { *err = at; return XASE_E_TCY; }
    *next = end + 1;
    if (!P->sink) return XASE_OK;
    if (f->up) P->lookup = NULL;
    warn_values(P, f->s, at + 1, end, IN_TCY, off);
    if (!plain_empty(P, f->s, at + 1, end, IN_TCY)) {
        emit(P, XASE_TCY_BEGIN, none(), off);
        emit_plain(P, f->s, at + 1, end, IN_TCY, off);
        emit(P, XASE_TCY_END, none(), off);
    }
    P->lookup = saved;
    return XASE_OK;
}

/* ---- 全体 ---- */

static void emit_literal(parser *P, xase_str v, size_t off)
{
    size_t i = 0, b = 0;
    while (i < v.n) {
        size_t len = newline(v.p, v.n, i);
        if (!len) { i++; continue; }
        emit_text(P, v.p + b, i - b, off);
        emit(P, XASE_BREAK, none(), off);
        i += len;
        b = i;
    }
    if (v.n) emit_text(P, v.p + b, v.n - b, off);
}

/* 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。 */
static xase_status parse_frag(parser *P, frag *f, size_t *err)
{
    const char *s = f->s;
    size_t n = f->n, i = 0, next;
    char open[2] = {0, 0};
    size_t open_at[2] = {0, 0};
    size_t depth = 0;
    const size_t base = P->ranges; /* これより前は、値の外側で開いた範囲 */
    xase_status st;

    if (n && f->line_start && reserved_line(s, n, 0)) { *err = 0; return XASE_E_RESERVED; }

    while (i < n && !P->stopped) {
        size_t off = f->up ? f->up_pos : i, len;
        char c = s[i];
        xase_str name;

        *err = i;
        len = newline(s, n, i);
        if (len) {
            /* 次の行が空白だけなら、ページの中の空行。行末までは読まない。
             * ページでは、最後の空白だけの行も認めない。 */
            size_t k = i + len, j = k;
            while (j < n && is_ws(s[j])) j++;
            if (j < n ? newline(s, n, j) != 0 : !f->up && k < n) return XASE_E_PAGE;
            emit(P, XASE_BREAK, none(), off);
            i = k;
            if (i < n && reserved_line(s, n, i)) { *err = i; return XASE_E_RESERVED; }
            continue;
        }

        switch (c) {
        case '\\':
            if (i + 1 < n && is_punct(s[i + 1])) {
                emit_text(P, s + i + 1, 1, off);
                i += 2;
                continue;
            }
            if (i + 2 < n && (s[i + 1] == 's' || s[i + 1] == 'e') && s[i + 2] == '{') {
                size_t k;
                if (!read_name(s, n, i + 3, &name, &next)) return XASE_E_RANGE_FORM;
                k = find_range(P, name);
                if (s[i + 1] == 's') {
                    if (k < P->ranges) {
                        if (k >= base) *err = (size_t)(P->range[k] - s) - 3;
                        return XASE_E_RANGE_NESTED;
                    }
                    if (k == XASE_MAX_RANGES) return XASE_E_RANGE_LIMIT;
                    P->range[P->ranges++] = name.p;
                    emit(P, XASE_RANGE_BEGIN, name, off);
                } else {
                    if (k < base || k == P->ranges) return XASE_E_RANGE_UNOPENED;
                    for (P->ranges--; k < P->ranges; k++) P->range[k] = P->range[k + 1];
                    emit(P, XASE_RANGE_END, name, off);
                }
                i = next;
                continue;
            }
            return XASE_E_ESCAPE;

        case '*': {
            size_t run = 0, w;
            char in = depth ? open[depth - 1] : 0, kind;
            bool is_open, outer;
            while (i + run < n && s[i + run] == '*') run++;
            kind = (run == 1 || (run > 2 && in == 'e')) ? 'e' : 's';
            w = kind == 'e' ? 1 : 2;
            is_open = (depth > 0 && open[0] == kind) || (depth > 1 && open[1] == kind);
            outer = kind == 'e' ? f->em : f->strong;
            if (in == kind) {
                if (open_at[depth - 1] + w == i) return XASE_E_EM_EMPTY;
                depth--;
                emit(P, kind == 'e' ? XASE_EM_END : XASE_STRONG_END, none(), off);
            } else if (is_open) {
                return XASE_E_EM_CROSSED;
            } else if (outer) {
                return XASE_E_EM_NESTED;
            } else {
                open[depth] = kind;
                open_at[depth] = i;
                depth++;
                emit(P, kind == 'e' ? XASE_EM_BEGIN : XASE_STRONG_BEGIN, none(), off);
            }
            i += w;
            continue;
        }

        case '^':
            st = parse_tcy(P, f, i, &next, off, err);
            if (st != XASE_OK) return st;
            i = next;
            continue;

        case '{':
            if (!read_name(s, n, i + 1, &name, &next)) {
                st = parse_ruby(P, f, i, &next, off, err);
                if (st != XASE_OK) return st;
            } else if (f->up) {
                emit(P, XASE_VAR, name, off);
            } else if (P->sink) {
                xase_str v;
                xase_value kind = get_value(P, name, &v);
                if (kind == XASE_UNDEFINED) {
                    emit(P, XASE_VAR, name, off);
                } else if (kind == XASE_LITERAL) {
                    emit_literal(P, v, off);
                } else if (v.n) {
                    frag g;
                    const xase_sink sink = P->sink;
                    const size_t ranges = P->ranges;
                    size_t ignored;
                    g.s = v.p;
                    g.n = v.n;
                    g.up = f;
                    g.up_pos = i;
                    g.line_start = i == 0 || s[i - 1] == '\n';
                    g.em = (depth > 0 && open[0] == 'e') || (depth > 1 && open[1] == 'e');
                    g.strong = (depth > 0 && open[0] == 's') || (depth > 1 && open[1] == 's');
                    inline_init(&g.q);
                    P->sink = NULL;
                    st = parse_frag(P, &g, &ignored);
                    P->sink = sink;
                    P->ranges = ranges;
                    if (st == XASE_OK) {
                        (void)parse_frag(P, &g, &ignored);
                    } else {
                        emit(P, XASE_WARN_VALUE, name, off);
                        emit_literal(P, v, off);
                    }
                }
            }
            i = next;
            continue;

        case '}':
            return XASE_E_BRACE;

        default: {
            size_t k = i + 1; /* 続く普通の文字は、まとめて溜める */
            if (reserved_inline(s, n, i, &f->q)) return XASE_E_RESERVED;
            while (k < n && !is_special(s[k])) k++;
            emit_text(P, s + i, k - i, off);
            i = k;
        }
        }
    }
    if (P->stopped) return XASE_OK;
    if (depth) {
        *err = open_at[depth - 1];
        return XASE_E_EM_UNCLOSED;
    }
    if (P->ranges > base) {
        *err = (size_t)(P->range[base] - s) - 3;
        return XASE_E_RANGE_UNCLOSED;
    }
    return XASE_OK;
}

xase_status xase_parse_page(xase_str page,
                            xase_lookup lookup, void *lookup_user,
                            xase_sink sink, void *sink_user,
                            size_t *err_off)
{
    parser P;
    frag f;
    size_t err = 0;
    xase_status st;

    f.s = page.p;
    f.n = page.n;
    f.up = NULL;
    f.up_pos = 0;
    f.line_start = true;
    f.em = f.strong = false;
    inline_init(&f.q);

    P.lookup = lookup;
    P.lookup_user = lookup_user;
    P.sink = NULL;
    P.sink_user = sink_user;
    P.stopped = false;
    P.pend = none();
    P.pend_off = 0;
    P.ranges = 0;

    st = parse_frag(&P, &f, &err);
    if (st != XASE_OK) {
        if (err_off) *err_off = err;
        return st;
    }
    if (!sink) return XASE_OK;
    P.sink = sink;
    (void)parse_frag(&P, &f, &err);
    flush(&P);
    return P.stopped ? XASE_STOPPED : XASE_OK;
}
