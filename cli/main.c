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
/* xase コマンド。標準 C99 だけで書く。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../c/xase.h"

/* ---- 道具 ---- */

static void die(const char *msg)
{
    fprintf(stderr, "xase: %s\n", msg);
    exit(1);
}

/* 要素を1つ足せるだけの領域を確保する。 */
static void *grow(void *p, size_t n, size_t *cap, size_t size)
{
    size_t c = *cap;
    if (n < c) return p;
    c = c ? c * 2 : 16;
    if (c < *cap || c > (size_t)-1 / size) die("メモリーが足りません");
    p = realloc(p, c * size);
    if (!p) die("メモリーが足りません");
    *cap = c;
    return p;
}

typedef struct {
    char *p;
    size_t n, cap;
} buf;

static void put(buf *b, const char *p, size_t n)
{
    if (n > b->cap - b->n) {
        size_t c = b->cap ? b->cap : 4096;
        while (c - b->n < n) {
            if (c > (size_t)-1 / 2) die("メモリーが足りません");
            c *= 2;
        }
        b->p = realloc(b->p, c);
        if (!b->p) die("メモリーが足りません");
        b->cap = c;
    }
    if (n) memcpy(b->p + b->n, p, n);
    b->n += n;
}

static void puts_(buf *b, const char *s) { put(b, s, strlen(s)); }

static void put_num(buf *b, size_t v)
{
    char t[32];
    sprintf(t, "%lu", (unsigned long)v);
    puts_(b, t);
}

/* CRLF を LF にして書く。 */
static void put_lf(buf *b, xase_str s)
{
    size_t i;
    for (i = 0; i < s.n; i++)
        if (!(s.p[i] == '\r' && i + 1 < s.n && s.p[i + 1] == '\n')) put(b, s.p + i, 1);
}

static void put_key(buf *b, xase_str key)
{
    size_t pos = 0;
    xase_str w;
    bool first = true;
    while (xase_key_next(key, &pos, &w)) {
        if (!first) puts_(b, " ");
        put(b, w.p, w.n);
        first = false;
    }
}

static void put_json(buf *b, xase_str s)
{
    size_t i;
    for (i = 0; i < s.n; i++) {
        unsigned char c = (unsigned char)s.p[i];
        char t[8];
        if (c == '"' || c == '\\') {
            t[0] = '\\';
            t[1] = (char)c;
            put(b, t, 2);
        } else if (c == '\n') {
            puts_(b, "\\n");
        } else if (c == '\t') {
            puts_(b, "\\t");
        } else if (c < 0x20) {
            sprintf(t, "\\u%04x", (unsigned)c);
            puts_(b, t);
        } else {
            put(b, s.p + i, 1);
        }
    }
}

static xase_str cstr(const char *s)
{
    xase_str r;
    r.p = s;
    r.n = strlen(s);
    return r;
}

static bool blank(xase_str s)
{
    size_t i;
    for (i = 0; i < s.n; i++)
        if (!strchr(" \t\r\n", s.p[i]) || !s.p[i]) return false;
    return true;
}

static xase_str trim(xase_str s)
{
    while (s.n && strchr(" \t\r\n", s.p[0]) && s.p[0]) { s.p++; s.n--; }
    while (s.n && strchr(" \t\r\n", s.p[s.n - 1]) && s.p[s.n - 1]) s.n--;
    return s;
}

static bool same(xase_str a, xase_str b)
{
    return a.n == b.n && (a.n == 0 || memcmp(a.p, b.p, a.n) == 0);
}

static size_t count_lines(const char *b, const char *e)
{
    size_t n = 0;
    for (; b < e; b++) n += *b == '\n';
    return n;
}

static bool read_all(const char *path, buf *b)
{
    char t[65536];
    size_t n;
    bool ok;
    FILE *f = fopen(path, "rb");
    if (!f) return false;
    while ((n = fread(t, 1, sizeof t, f)) > 0) put(b, t, n);
    ok = !ferror(f);
    fclose(f);
    return ok;
}

/* 既存のファイルは上書きしない。 */
static bool write_out(const char *path, const buf *b)
{
    FILE *f;
    bool ok;
    if (!path) {
        ok = fwrite(b->p ? b->p : "", 1, b->n, stdout) == b->n;
        if (fflush(stdout) != 0) ok = false;
        if (!ok) fprintf(stderr, "xase: 標準出力に書けません\n");
        return ok;
    }
    f = fopen(path, "rb");
    if (f) {
        fclose(f);
        fprintf(stderr, "%s: 既にあるので書きません\n", path);
        return false;
    }
    f = fopen(path, "wb");
    if (!f) {
        fprintf(stderr, "%s: 開けません\n", path);
        return false;
    }
    ok = fwrite(b->p ? b->p : "", 1, b->n, f) == b->n;
    if (fclose(f) != 0) ok = false;
    if (!ok) {
        fprintf(stderr, "%s: 書けません\n", path);
        remove(path);
    }
    return ok;
}

static const char *message(xase_status st)
{
    switch (st) {
    case XASE_OK:
    case XASE_END:
    case XASE_STOPPED: break;
    case XASE_E_UTF8: return "UTF-8 として不正な文字があります";
    case XASE_E_FENCE_UNCLOSED: return "コードブロックが閉じていません";
    case XASE_E_FENCE_FORM: return "xase ブロックは行頭のバッククォートで始めてください";
    case XASE_E_KEY: return "キーがないか、使えない文字があります";
    case XASE_E_ESCAPE: return "使えないエスケープです";
    case XASE_E_BRACE: return "{ } が変数にもルビにもなっていません";
    case XASE_E_RUBY_EMPTY: return "ルビの親文字が空です";
    case XASE_E_PLAIN: return "ルビと縦中横の中には、文字と変数だけを書けます";
    case XASE_E_TCY: return "縦中横(^)が空か、閉じていません";
    case XASE_E_EM_EMPTY: return "強調(*)の中が空です";
    case XASE_E_EM_UNCLOSED: return "強調(*)が閉じていません";
    case XASE_E_EM_CROSSED: return "強調(* と **)が交差しています";
    case XASE_E_EM_NESTED: return "同じ種類の強調が入れ子になっています";
    case XASE_E_RANGE_FORM: return "範囲は \\s{名前} と \\e{名前} で書いてください";
    case XASE_E_RANGE_UNCLOSED: return "範囲に終わり(\\e)がありません";
    case XASE_E_RANGE_UNOPENED: return "範囲に始まり(\\s)がありません";
    case XASE_E_RANGE_NESTED: return "同じ名前の範囲が重なっています";
    case XASE_E_RANGE_LIMIT: return "同時に開ける範囲は16個までです";
    case XASE_E_RESERVED: return "本文では使えない Markdown です。文字として出すには \\ を付けてください";
    case XASE_E_PAGE: return "ページの中に空行があります";
    }
    return "不明な誤りです";
}

/* ---- 入力 ---- */

typedef struct {
    const char *path, *name;
    buf raw;
    xase_str src; /* BOM を除いたもの */
    size_t first, count; /* ブロックの範囲 */
    size_t tail;
} file;

typedef struct {
    size_t file;
    xase_block b;
    size_t first; /* 同じキーの最初のブロック */
    size_t last;  /* 同じキーの最後のブロック。first のものだけ有効 */
} block;

typedef struct {
    xase_str name, value;
    bool has_value;
} item;

typedef struct {
    bool given;
    buf raw;
    item *v;
    size_t n, cap;
} list;

typedef struct {
    file *files;
    size_t nfiles;
    block *blocks;
    size_t nblocks, cap;
    list vars, ranges, keys;
    size_t errors, warnings, unused;
} project;

static const char *base_name(const char *path)
{
    const char *r = path, *p;
    for (p = path; *p; p++)
        if (*p == '/'
#ifdef _WIN32
            || *p == '\\'
#endif
        ) r = p + 1;
    return r;
}

static int by_name(const void *a, const void *b)
{
    return strcmp(((const file *)a)->name, ((const file *)b)->name);
}

static void report(const file *f, size_t line, const char *kind, const char *msg)
{
    fprintf(stderr, "%s:%lu: %s: %s\n", f->path, (unsigned long)line, kind, msg);
}

static void report_name(const file *f, size_t line, const char *kind, const char *msg, xase_str name)
{
    fprintf(stderr, "%s:%lu: %s: %s: %.*s\n", f->path, (unsigned long)line, kind, msg,
            (int)name.n, name.p);
}

static void load(project *pr, char **paths, size_t n)
{
    static const char ext[] = ".xase.md";
    size_t i, j;

    pr->files = calloc(n, sizeof *pr->files);
    if (!pr->files) die("メモリーが足りません");
    pr->nfiles = n;
    for (i = 0; i < n; i++) {
        pr->files[i].path = paths[i];
        pr->files[i].name = base_name(paths[i]);
    }
    qsort(pr->files, n, sizeof *pr->files, by_name);

    for (i = 0; i < n; i++) {
        file *f = &pr->files[i];
        size_t len = strlen(f->name), off;
        xase_scanner sc;
        xase_block b;
        xase_status st;

        f->first = pr->nblocks;
        if (i && strcmp(f->name, pr->files[i - 1].name) == 0) {
            report(f, 1, "エラー", "同じファイル名が2つあります");
            pr->errors++;
            continue;
        }
        if (len < sizeof ext - 1 || strcmp(f->name + len - (sizeof ext - 1), ext) != 0) {
            report(f, 1, "エラー", "拡張子が .xase.md ではありません");
            pr->errors++;
            continue;
        }
        if (!read_all(f->path, &f->raw)) {
            report(f, 1, "エラー", "読めません");
            pr->errors++;
            continue;
        }
        f->src.p = f->raw.p ? f->raw.p : "";
        f->src.n = f->raw.n;
        f->src = xase_skip_bom(f->src);
        if (!xase_utf8_valid(f->src, &off)) {
            report(f, 1 + count_lines(f->src.p, f->src.p + off), "エラー", message(XASE_E_UTF8));
            pr->errors++;
            continue;
        }
        xase_scan_init(&sc, f->src);
        while ((st = xase_scan_next(&sc, &b)) == XASE_OK) {
            block *e;
            pr->blocks = grow(pr->blocks, pr->nblocks, &pr->cap, sizeof *pr->blocks);
            e = &pr->blocks[pr->nblocks];
            e->file = i;
            e->b = b;
            e->first = e->last = pr->nblocks;
            for (j = 0; j < pr->nblocks; j++) {
                block *o = &pr->blocks[j];
                if (o->first != j || !xase_key_eq(o->b.key, b.key)) continue;
                if (pr->blocks[o->last].file == i) {
                    report_name(f, b.line, "エラー", "同じファイルに同じキーがあります", b.key);
                    pr->errors++;
                }
                e->first = j;
                o->last = pr->nblocks;
                break;
            }
            pr->nblocks++;
            f->count++;
        }
        f->tail = sc.pos;
        if (st != XASE_END) {
            report(f, sc.err_line, "エラー", message(st));
            pr->errors++;
        }
    }
}

/* 1行に1つ。空行と # で始まる行は無視する。 */
static bool load_list(list *l, const char *path, bool values)
{
    size_t pos = 0, off, line = 0;
    xase_str s;
    if (!path) return true;
    if (!read_all(path, &l->raw)) {
        fprintf(stderr, "%s: 読めません\n", path);
        return false;
    }
    l->given = true;
    s.p = l->raw.p ? l->raw.p : "";
    s.n = l->raw.n;
    s = xase_skip_bom(s);
    if (!xase_utf8_valid(s, &off)) {
        fprintf(stderr, "%s: %s\n", path, message(XASE_E_UTF8));
        return false;
    }
    while (pos < s.n) {
        xase_str t;
        item it;
        size_t e = pos, k;
        line++;
        while (e < s.n && s.p[e] != '\n') e++;
        t.p = s.p + pos;
        t.n = e - pos;
        pos = e + 1;
        if (t.n && t.p[t.n - 1] == '\r') t.n--;
        if (blank(t) || t.p[0] == '#') continue;
        it.name = t;
        it.value.p = NULL;
        it.value.n = 0;
        it.has_value = false;
        if (values)
            for (k = 0; k < t.n; k++)
                if (t.p[k] == '=') {
                    it.name.n = k;
                    it.value.p = t.p + k + 1;
                    it.value.n = t.n - k - 1;
                    it.has_value = true;
                    break;
                }
        it.name = trim(it.name);
        if (!it.name.n) {
            fprintf(stderr, "%s:%lu: エラー: 名前がありません\n", path, (unsigned long)line);
            return false;
        }
        l->v = grow(l->v, l->n, &l->cap, sizeof *l->v);
        l->v[l->n++] = it;
    }
    return true;
}

static const item *find_item(const list *l, xase_str name)
{
    size_t i;
    for (i = 0; i < l->n; i++)
        if (same(l->v[i].name, name)) return &l->v[i];
    return NULL;
}

static xase_value sample(void *user, xase_str name, xase_str *value)
{
    const item *it = find_item(&((project *)user)->vars, name);
    if (!it || !it->has_value) return XASE_UNDEFINED;
    *value = it->value;
    return XASE_MARKUP;
}

/* ---- 検査 ---- */

typedef struct {
    project *pr;
    const block *e;
    xase_str page;
} checker;

static size_t line_of(const block *e, const char *p)
{
    return e->b.line + 1 + count_lines(e->b.body.p, p);
}

static bool check_event(void *user, const xase_event *ev)
{
    checker *c = user;
    const file *f = &c->pr->files[c->e->file];
    size_t line = line_of(c->e, c->page.p + ev->offset);
    const char *msg = NULL;

    switch (ev->type) {
    case XASE_VAR:
        if (c->pr->vars.given && !find_item(&c->pr->vars, ev->text)) msg = "一覧にない変数";
        break;
    case XASE_RANGE_BEGIN:
        if (c->pr->ranges.given && !find_item(&c->pr->ranges, ev->text)) msg = "一覧にない範囲";
        break;
    case XASE_WARN_VALUE:
        msg = "値が閉じていないので、文字どおりに表示します";
        break;
    case XASE_WARN_RUBY_COUNT:
        report(f, line, "警告", "読みの数が親文字の数と合わないので、グループルビにします");
        c->pr->warnings++;
        return true;
    default: break;
    }
    if (msg) {
        report_name(f, line, "警告", msg, ev->text);
        c->pr->warnings++;
    }
    return true;
}

static void check_bodies(project *pr, bool warn)
{
    size_t i;
    for (i = 0; i < pr->nblocks; i++) {
        checker c;
        xase_pages pg;
        c.pr = pr;
        c.e = &pr->blocks[i];
        xase_pages_init(&pg, c.e->b.body);
        while (xase_page_next(&pg, &c.page)) {
            size_t off;
            xase_status st = xase_parse_page(c.page, sample, pr, warn ? check_event : NULL, &c, &off);
            if (st == XASE_OK) continue;
            report(&pr->files[c.e->file], line_of(c.e, c.page.p + off), "エラー", message(st));
            pr->errors++;
        }
    }
}

static void check_keys(project *pr)
{
    size_t i, j;
    if (!pr->keys.given) return;
    for (i = 0; i < pr->keys.n; i++) {
        for (j = 0; j < pr->nblocks; j++)
            if (xase_key_eq(pr->blocks[j].b.key, pr->keys.v[i].name)) break;
        if (j < pr->nblocks) continue;
        fprintf(stderr, "警告: 未執筆: %.*s\n", (int)pr->keys.v[i].name.n, pr->keys.v[i].name.p);
        pr->warnings++;
    }
    for (j = 0; j < pr->nblocks; j++) {
        const block *e = &pr->blocks[j];
        if (e->first != j) continue;
        for (i = 0; i < pr->keys.n; i++)
            if (xase_key_eq(e->b.key, pr->keys.v[i].name)) break;
        if (i < pr->keys.n) continue;
        report_name(&pr->files[e->file], e->b.line, "警告", "未使用のキー", e->b.key);
        pr->unused++;
    }
}

/* ---- 出力 ---- */

static const block *adopted(const project *pr, size_t first)
{
    return &pr->blocks[pr->blocks[first].last];
}

static void out_list(const project *pr, buf *o)
{
    size_t i;
    for (i = 0; i < pr->nblocks; i++) {
        const block *e;
        if (pr->blocks[i].first != i) continue;
        e = adopted(pr, i);
        put_key(o, e->b.key);
        puts_(o, "\t");
        puts_(o, pr->files[e->file].path);
        puts_(o, ":");
        put_num(o, e->b.line);
        puts_(o, "\n");
    }
}

static void out_overrides(const project *pr, buf *o)
{
    size_t i, j;
    for (i = 0; i < pr->nblocks; i++) {
        if (pr->blocks[i].first != i || pr->blocks[i].last == i) continue;
        put_key(o, pr->blocks[i].b.key);
        puts_(o, "\n");
        for (j = i; j < pr->nblocks; j++) {
            if (pr->blocks[j].first != i) continue;
            puts_(o, j == pr->blocks[i].last ? "  採用  " : "  旧稿  ");
            puts_(o, pr->files[pr->blocks[j].file].path);
            puts_(o, ":");
            put_num(o, pr->blocks[j].b.line);
            puts_(o, "\n");
        }
    }
}

static void out_tangle(const project *pr, buf *o)
{
    size_t i;
    for (i = 0; i < pr->nblocks; i++) {
        const block *e;
        if (pr->blocks[i].first != i) continue;
        e = adopted(pr, i);
        if (o->n) puts_(o, "\n");
        puts_(o, "```xase ");
        put_key(o, e->b.key);
        puts_(o, "\n");
        if (e->b.body.n) {
            put_lf(o, e->b.body);
            puts_(o, "\n");
        }
        puts_(o, "```\n");
    }
}

static void out_tangle_json(const project *pr, buf *o)
{
    size_t i;
    bool first = true;
    puts_(o, "{\n  \"version\": 0,\n  \"entries\": [");
    for (i = 0; i < pr->nblocks; i++) {
        const block *e;
        size_t pos = 0;
        xase_str w;
        bool k = false;
        buf body = {NULL, 0, 0};
        xase_str s;
        if (pr->blocks[i].first != i) continue;
        e = adopted(pr, i);
        puts_(o, first ? "\n" : ",\n");
        first = false;
        puts_(o, "    {\n      \"key\": [");
        while (xase_key_next(e->b.key, &pos, &w)) {
            puts_(o, k ? ", \"" : "\"");
            put_json(o, w);
            puts_(o, "\"");
            k = true;
        }
        puts_(o, "],\n      \"source\": { \"file\": \"");
        put_json(o, cstr(pr->files[e->file].name));
        puts_(o, "\", \"line\": ");
        put_num(o, e->b.line);
        puts_(o, " },\n      \"body\": \"");
        put_lf(&body, e->b.body);
        s.p = body.p;
        s.n = body.n;
        put_json(o, s);
        free(body.p);
        puts_(o, "\"\n    }");
    }
    puts_(o, first ? "]\n}\n" : "\n  ]\n}\n");
}

/* ---- tie ---- */

typedef struct {
    xase_str front, heading, note, body;
} parts;

static parts split(const project *pr, const block *e)
{
    const char *s = pr->files[e->file].src.p;
    parts p;
    size_t h = e->b.section, n = e->b.section;
    if (e->b.heading.p) {
        h = (size_t)(e->b.heading.p - s);
        n = h + e->b.heading.n;
    }
    p.front.p = s + e->b.section;
    p.front.n = h - e->b.section;
    p.heading.p = s + h;
    p.heading.n = n - h;
    p.note.p = s + n;
    p.note.n = e->b.begin - n;
    p.body.p = s + e->b.begin;
    p.body.n = e->b.end - e->b.begin;
    return p;
}

static void end_line(buf *o)
{
    if (o->n && o->p[o->n - 1] != '\n') puts_(o, "\n");
}

/* 次に書くものの前に空行を置く。 */
static void end_paragraph(buf *o)
{
    size_t i;
    end_line(o);
    if (!o->n) return;
    i = o->n - 1;
    if (i && o->p[i - 1] == '\r') i--;
    if (i && o->p[i - 1] != '\n') puts_(o, "\n");
}

static bool starts_blank(xase_str s)
{
    size_t i = 0;
    while (i < s.n && (s.p[i] == ' ' || s.p[i] == '\t' || s.p[i] == '\r')) i++;
    return i < s.n && s.p[i] == '\n';
}

static void dropped(const project *pr, const block *e, xase_str what, const char *kind)
{
    const file *f = &pr->files[e->file];
    const char *p = trim(what).p;
    report(f, 1 + count_lines(f->src.p, p), "出力に残りません", kind);
}

static void out_tie(const project *pr, buf *o)
{
    size_t i, j, k;
    for (i = 0; i < pr->nfiles; i++) {
        const file *f = &pr->files[i];
        xase_str tail;
        bool fresh = i > 0 && o->n > 0; /* ファイルの境目 */

        for (j = f->first; j < f->first + f->count; j++) {
            const block *e = &pr->blocks[j];
            const block *last, *note;
            parts p, q;
            if (e->first != j) continue;
            p = split(pr, e);
            note = e;
            last = &pr->blocks[e->last];
            for (k = j + 1; k <= e->last; k++) {
                if (pr->blocks[k].first != j || !pr->blocks[k].b.heading.p) continue;
                q = split(pr, &pr->blocks[k]);
                if (!blank(q.note)) note = &pr->blocks[k];
            }
            for (k = j; k <= e->last; k++) {
                const block *b = &pr->blocks[k];
                if (b->first != j) continue;
                q = split(pr, b);
                if (k != j) {
                    if (!blank(q.front)) dropped(pr, b, q.front, "見出しより前のメモ");
                    if (q.heading.n && !same(trim(q.heading), trim(p.heading)))
                        dropped(pr, b, q.heading, "見出し");
                }
                if (b != note && !blank(q.note)) dropped(pr, b, q.note, "付記");
                if (b != last) dropped(pr, b, q.body, "旧稿");
            }

            end_line(o);
            if (fresh && !starts_blank(p.front.n ? p.front : p.heading.n ? p.heading : p.note))
                end_paragraph(o);
            fresh = false;
            put(o, p.front.p, p.front.n);
            put(o, p.heading.p, p.heading.n);
            q = split(pr, note);
            if (note != e && !starts_blank(q.note)) end_paragraph(o);
            put(o, q.note.p, q.note.n);
            end_line(o);
            q = split(pr, last);
            put(o, q.body.p, q.body.n);
        }
        tail.p = f->src.p + f->tail;
        tail.n = f->src.n - f->tail;
        if (tail.n) {
            end_line(o);
            if (fresh && !starts_blank(tail)) end_paragraph(o);
            put(o, tail.p, tail.n);
        }
    }
}

/* ---- parse ---- */

typedef struct {
    buf *o;
    bool in_text;  /* "value": " の中 */
    bool in_plain; /* ルビか縦中横の中 */
    bool first;    /* 配列の最初の要素 */
} json;

static void json_close(json *j)
{
    if (j->in_text) puts_(j->o, "\"}");
    j->in_text = false;
}

static void json_item(json *j, const char *s)
{
    json_close(j);
    if (!j->first) puts_(j->o, ",");
    j->first = false;
    puts_(j->o, s);
}

static bool json_event(void *user, const xase_event *ev)
{
    json *j = user;
    switch (ev->type) {
    case XASE_TEXT:
        if (!j->in_plain && !j->in_text) {
            json_item(j, "{\"type\":\"text\",\"value\":\"");
            j->in_text = true;
        }
        put_json(j->o, ev->text);
        break;
    case XASE_VAR:
        if (j->in_plain) {
            puts_(j->o, "{");
            put_json(j->o, ev->text);
            puts_(j->o, "}");
            break;
        }
        json_item(j, "{\"type\":\"var\",\"name\":\"");
        put_json(j->o, ev->text);
        puts_(j->o, "\"}");
        break;
    case XASE_BREAK: json_item(j, "{\"type\":\"break\"}"); break;
    case XASE_EM_BEGIN:
        json_item(j, "{\"type\":\"em\",\"children\":[");
        j->first = true;
        break;
    case XASE_STRONG_BEGIN:
        json_item(j, "{\"type\":\"strong\",\"children\":[");
        j->first = true;
        break;
    case XASE_EM_END:
    case XASE_STRONG_END:
        json_close(j);
        puts_(j->o, "]}");
        j->first = false;
        break;
    case XASE_RANGE_BEGIN:
    case XASE_RANGE_END:
        json_item(j, ev->type == XASE_RANGE_BEGIN ? "{\"type\":\"start\",\"name\":\""
                                                  : "{\"type\":\"end\",\"name\":\"");
        put_json(j->o, ev->text);
        puts_(j->o, "\"}");
        break;
    case XASE_TCY_BEGIN:
        json_item(j, "{\"type\":\"tcy\",\"value\":\"");
        j->in_plain = true;
        break;
    case XASE_TCY_END:
        puts_(j->o, "\"}");
        j->in_plain = false;
        break;
    case XASE_RUBY_BEGIN:
        json_item(j, "{\"type\":\"ruby\",\"pairs\":[[\"");
        j->in_plain = true;
        break;
    case XASE_RUBY_READING: puts_(j->o, "\",\""); break;
    case XASE_RUBY_NEXT: puts_(j->o, "\"],[\""); break;
    case XASE_RUBY_END:
        puts_(j->o, "\"]]}");
        j->in_plain = false;
        break;
    case XASE_WARN_RUBY_COUNT:
    case XASE_WARN_VALUE: break;
    }
    return true;
}

static void out_parse(project *pr, const block *e, buf *o)
{
    xase_pages pg;
    xase_str page;
    bool first = true;
    xase_pages_init(&pg, e->b.body);
    puts_(o, "[");
    while (xase_page_next(&pg, &page)) {
        json j;
        j.o = o;
        j.in_text = j.in_plain = false;
        j.first = true;
        if (!first) puts_(o, ",\n ");
        first = false;
        puts_(o, "[");
        (void)xase_parse_page(page, sample, pr, json_event, &j, NULL);
        json_close(&j);
        puts_(o, "]");
    }
    puts_(o, "]\n");
}

/* ---- 引数 ---- */

static int usage(void)
{
    fputs("使い方:\n"
          "  xase check [--strict] [--vars F] [--ranges F] [--keys F] 原稿...\n"
          "  xase list 原稿...\n"
          "  xase show キー 原稿...\n"
          "  xase overrides 原稿...\n"
          "  xase parse [--vars F] キー 原稿...\n"
          "  xase tangle [--json] [-o 出力] 原稿...\n"
          "  xase tie [-o 出力] 原稿...\n"
          "キーに空白があれば \"main E1\" のように囲みます。\n", stderr);
    return 2;
}

int main(int argc, char **argv)
{
    static const char *const commands[] = {
        "check", "list", "show", "overrides", "parse", "tangle", "tie"};
    enum { CHECK, LIST, SHOW, OVERRIDES, PARSE, TANGLE, TIE, NONE } cmd;
    const char *out = NULL, *vars = NULL, *ranges = NULL, *keys = NULL, *key = NULL;
    bool strict = false, as_json = false, options = true;
    char **paths;
    size_t npaths = 0, i, found = 0;
    int a;
    project pr;
    buf o = {NULL, 0, 0};

    if (argc < 2) return usage();
    for (cmd = CHECK; cmd < NONE; cmd++)
        if (strcmp(argv[1], commands[cmd]) == 0) break;
    if (cmd == NONE) return usage();

    paths = calloc((size_t)argc, sizeof *paths);
    if (!paths) die("メモリーが足りません");
    for (a = 2; a < argc; a++) {
        const char *s = argv[a], **to = NULL;
        if (options && s[0] == '-' && s[1]) {
            if (strcmp(s, "--") == 0) { options = false; continue; }
            if (cmd == CHECK && strcmp(s, "--strict") == 0) { strict = true; continue; }
            if (cmd == TANGLE && strcmp(s, "--json") == 0) { as_json = true; continue; }
            if ((cmd == TANGLE || cmd == TIE) && strcmp(s, "-o") == 0) to = &out;
            if ((cmd == CHECK || cmd == PARSE) && strcmp(s, "--vars") == 0) to = &vars;
            if (cmd == CHECK && strcmp(s, "--ranges") == 0) to = &ranges;
            if (cmd == CHECK && strcmp(s, "--keys") == 0) to = &keys;
            if (!to || *to || a + 1 >= argc) return usage();
            *to = argv[++a];
        } else if ((cmd == SHOW || cmd == PARSE) && !key) {
            key = s;
        } else {
            paths[npaths++] = argv[a];
        }
    }
    if (!npaths) return usage();

    memset(&pr, 0, sizeof pr);
    if (!load_list(&pr.vars, vars, true) || !load_list(&pr.ranges, ranges, false) ||
        !load_list(&pr.keys, keys, false))
        return 1;
    load(&pr, paths, npaths);
    check_bodies(&pr, cmd == CHECK);

    if (cmd == CHECK) {
        check_keys(&pr);
        fprintf(stderr, "エラー %lu、警告 %lu\n", (unsigned long)pr.errors,
                (unsigned long)(pr.warnings + pr.unused));
        return pr.errors || (strict && pr.warnings) ? 1 : 0;
    }
    if (pr.errors) return 1;

    if (cmd == SHOW || cmd == PARSE) {
        for (i = 0; i < pr.nblocks; i++)
            if (xase_key_eq(pr.blocks[i].b.key, cstr(key))) break;
        if (i == pr.nblocks) {
            fprintf(stderr, "キーが見つかりません: %s\n", key);
            return 1;
        }
        found = i;
    }
    switch (cmd) {
    case LIST: out_list(&pr, &o); break;
    case SHOW: {
        const block *e = adopted(&pr, found);
        report(&pr.files[e->file], e->b.line, "出典", "以下は展開前の本文です");
        put_lf(&o, e->b.body);
        puts_(&o, "\n");
        break;
    }
    case OVERRIDES: out_overrides(&pr, &o); break;
    case PARSE: out_parse(&pr, adopted(&pr, found), &o); break;
    case TANGLE:
        if (as_json) out_tangle_json(&pr, &o);
        else out_tangle(&pr, &o);
        break;
    case TIE: {
        /* BOM は1つ目のファイルのものだけを残す。改行の判定に混ぜない。 */
        const file *f = &pr.files[0];
        buf body = {NULL, 0, 0};
        out_tie(&pr, &body);
        put(&o, f->raw.p, f->raw.n - f->src.n);
        put(&o, body.p, body.n);
        break;
    }
    case CHECK:
    case NONE: break;
    }
    /* 領域は終了時に OS が回収する。 */
    return write_out(out, &o) ? 0 : 1;
}
