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
 * Xase 参照実装の中核。C99、フリースタンディング環境で使える。
 *
 * - メモリーを確保しない。グローバルな可変状態を持たない。
 * - 返す文字列はすべて入力(または変数の値)の一部を指す。NUL 終端ではない。
 *   入力と変数の値は、結果を使い終わるまで保持すること。
 * - 規則は docs/spec.md を参照。
 */
#ifndef XASE_H
#define XASE_H

#include <stdbool.h>
#include <stddef.h>

/* この実装が従う仕様(docs/spec.md)の版 */
#define XASE_SPEC_VERSION "0.2.0"

/* 同時に開ける名前付き範囲の数 */
#define XASE_MAX_RANGES 16

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *p;
    size_t n;
} xase_str;

typedef enum {
    XASE_OK = 0,
    XASE_END,     /* もうブロックがない、またはキーが見つからない */
    XASE_STOPPED, /* 通知先が中断を求めた */

    /* 原稿の構造の誤り */
    XASE_E_UTF8,           /* UTF-8 として不正、または NUL を含む */
    XASE_E_FENCE_UNCLOSED, /* コードブロックの閉じ忘れ(メモの中も含む) */
    XASE_E_FENCE_FORM,     /* xase ブロックが字下げされている、または ~~~ */
    XASE_E_KEY,            /* キーがない、または使えない文字がある */

    /* 本文の誤り */
    XASE_E_ESCAPE,         /* 使えないエスケープ */
    XASE_E_BRACE,          /* { } が変数にもルビにもならない */
    XASE_E_RUBY_EMPTY,     /* ルビの親文字が空 */
    XASE_E_PLAIN,          /* ルビか縦中横の中に、文字と変数以外がある */
    XASE_E_TCY,            /* 縦中横が空、または閉じ忘れ */
    XASE_E_EM_EMPTY,       /* 強調の中が空 */
    XASE_E_EM_UNCLOSED,    /* 強調の閉じ忘れ */
    XASE_E_EM_CROSSED,     /* 強調どうしの交差 */
    XASE_E_EM_NESTED,      /* 同じ種類の強調の入れ子 */
    XASE_E_RANGE_FORM,     /* \s{name} \e{name} の書き方 */
    XASE_E_RANGE_UNCLOSED, /* 範囲に終了がない */
    XASE_E_RANGE_UNOPENED, /* 範囲に開始がない */
    XASE_E_RANGE_NESTED,   /* 同じ名前の範囲の重なり */
    XASE_E_RESERVED,       /* 予約された Markdown 記法 */
    XASE_E_PAGE,           /* ページの中に空行がある */
    XASE_E_RANGE_LIMIT     /* 同時に開いた範囲が XASE_MAX_RANGES 個を超えた */
} xase_status;

/* ---- 原稿 ---- */

typedef struct {
    xase_str key;       /* 開始行に書かれたキー。前後の空白は除いてある */
    xase_str body;      /* 本文。最後の改行は含まない */
    xase_str heading;   /* 区間内の最後の見出し行(改行を含む)。なければ p は NULL */
    size_t section;     /* 区間の開始位置(前のブロックの直後) */
    size_t begin;       /* 開始行の位置 */
    size_t end;         /* 終了行の次の位置 */
    size_t line;        /* 開始行の行番号。1 から数える */
} xase_block;

typedef struct {
    xase_str src;
    size_t pos;
    size_t line;
    size_t err_line; /* 誤りのある行 */
    xase_status st;
} xase_scanner;

/* 先頭の BOM を除く。 */
xase_str xase_skip_bom(xase_str s);

/* 正しい UTF-8 で NUL を含まなければ true。だめなら *off に位置を入れる。
 * ほかの関数は不正な UTF-8 でも安全に動くが、結果の文字区切りは保証しない。 */
bool xase_utf8_valid(xase_str s, size_t *off);

/* ブロックを順に取り出す。XASE_OK、XASE_END、または誤りを返す。
 * XASE_END のとき、pos は最後のブロックの直後を指す。
 * 誤りの後は進まず、同じ誤りを返す。 */
void xase_scan_init(xase_scanner *sc, xase_str src);
xase_status xase_scan_next(xase_scanner *sc, xase_block *out);

/* キーを空白の数によらず比べる。 */
bool xase_key_eq(xase_str a, xase_str b);

/* キーの次の語を取り出す。*pos は 0 から始める。 */
bool xase_key_next(xase_str key, size_t *pos, xase_str *word);

/* 最初に一致したブロックを探す。tangle 済みの原稿に使う。 */
xase_status xase_find(xase_str src, xase_str key, xase_block *out);

/* ---- ページ ---- */

typedef struct {
    xase_str body;
    size_t pos;
    bool started;
} xase_pages;

/* 本文を空行で区切る。空の本文は空の1ページになる。 */
void xase_pages_init(xase_pages *pg, xase_str body);
bool xase_page_next(xase_pages *pg, xase_str *page);

/* ---- 本文 ---- */

typedef enum {
    XASE_UNDEFINED = 0, /* 値がない */
    XASE_MARKUP,        /* 記法として読む */
    XASE_LITERAL        /* 文字どおり。プレイヤーの入力にはこれを使う */
} xase_value;

/* 変数の値を返す。1ページの解析中に何度も呼ばれるので、同じ名前には
 * 同じ値を返すこと。 */
typedef xase_value (*xase_lookup)(void *user, xase_str name, xase_str *value);

typedef enum {
    XASE_TEXT,         /* text: 文字。続けて何度も来ることがある */
    XASE_BREAK,        /* 改行 */
    XASE_VAR,          /* text: 値のない変数の名前 */
    XASE_EM_BEGIN,
    XASE_EM_END,
    XASE_STRONG_BEGIN,
    XASE_STRONG_END,
    XASE_TCY_BEGIN,
    XASE_TCY_END,
    XASE_RANGE_BEGIN,  /* text: 範囲の名前 */
    XASE_RANGE_END,    /* text: 範囲の名前 */
    /* ルビは BEGIN 親文字 READING 読み (NEXT 親文字 READING 読み)* END の順。
     * 親文字と読みは TEXT と VAR で来る。 */
    XASE_RUBY_BEGIN,
    XASE_RUBY_READING,
    XASE_RUBY_NEXT,
    XASE_RUBY_END,
    /* 警告。表示には影響しない。 */
    XASE_WARN_RUBY_COUNT, /* 読みの数が親文字数と合わず、グループルビにした */
    XASE_WARN_VALUE       /* text: 閉じていない値を文字どおりにした変数の名前 */
} xase_event_type;

typedef struct {
    xase_event_type type;
    xase_str text;
    size_t offset; /* ページ先頭からの位置。値の中なら変数の位置 */
} xase_event;

/* false を返すと中断する。 */
typedef bool (*xase_sink)(void *user, const xase_event *ev);

/* 1ページを解析し、要素を順に知らせる。
 * 原稿に誤りがあれば一つも知らせずに誤りを返し、*err_off に位置を入れる。
 * lookup が NULL なら、すべての変数を値なしとして扱う。
 * sink が NULL なら検査だけを行う。err_off は NULL でもよい。 */
xase_status xase_parse_page(xase_str page,
                            xase_lookup lookup, void *lookup_user,
                            xase_sink sink, void *sink_user,
                            size_t *err_off);

#ifdef __cplusplus
}
#endif

#endif
