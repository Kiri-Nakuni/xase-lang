// SPDX-License-Identifier: MIT OR Apache-2.0 OR Zlib
// Copyright (c) 2026 The Xase contributors
// https://github.com/Kiri-Nakuni/xase-lang
//
// LICENSE NOTICE
// [English] Free to use, including in commercial games. Choose any one of the MIT,
//   Apache-2.0, or zlib licenses and follow its terms. If unsure, choose zlib: no
//   credit is required in your game. Do not remove this notice from the source.
// [日本語] 商用のゲームでも無料で使えます。MIT、Apache-2.0、zlib のどれか1つを選び、
//   その条件に従ってください。迷ったら zlib を選べば、ゲーム内のクレジット表記は不要です。
//   ソースコードからこの告知を消さないでください。
// [简体中文] 可免费使用，包括用于商业游戏。请从 MIT、Apache-2.0、zlib 中任选一个许可证，
//   并遵守其条款。如果不确定，可选择 zlib：无需在游戏中署名。请勿从源代码中删除本声明。
// [한국어] 상업용 게임에서도 무료로 사용할 수 있습니다. MIT, Apache-2.0, zlib 중 하나를 골라
//   그 조건을 따라 주세요. 잘 모르겠다면 zlib을 고르세요. 게임 안에 크레딧을 표시하지 않아도
//   됩니다. 소스 코드에서 이 고지를 삭제하지 마세요.
//
// The full license texts prevail over this summary: LICENSE-MIT, LICENSE-APACHE, LICENSE-ZLIB.

// Xase の TypeScript 実装。このファイルだけをプロジェクトに入れれば使える。
// 規則は docs/spec.md、書き方は C の参照実装(c/xase.c)に合わせてある。
// 型を取り除くだけで JavaScript になる書き方に限る(enum などは使わない)。

/** この実装が従う仕様(docs/spec.md)の版 */
export const SPEC_VERSION = "0.2.0";

/** 同時に開ける名前付き範囲の数 */
export const MAX_RANGES = 16;

/** 原稿の構造の誤り */
export type SourceErrorCode =
  | "encoding" // 文字コードとして不正、または NUL を含む
  | "fence-unclosed" // コードブロックの閉じ忘れ(メモの中も含む)
  | "fence-form" // xase ブロックが字下げされている、または ~~~
  | "key" // キーがない、または使えない文字がある
  | "duplicate-key"; // 同じキーのブロックが2つある

/** 本文の誤り */
export type PageErrorCode =
  | "escape" // 使えないエスケープ
  | "brace" // { } が変数にもルビにもならない
  | "ruby-empty" // ルビの親文字が空
  | "plain" // ルビか縦中横の中に、文字と変数以外がある
  | "tcy" // 縦中横が空、または閉じ忘れ
  | "em-empty" // 強調の中が空
  | "em-unclosed" // 強調の閉じ忘れ
  | "em-crossed" // 強調どうしの交差
  | "em-nested" // 同じ種類の強調の入れ子
  | "range-form" // \s{name} \e{name} の書き方
  | "range-unclosed" // 範囲に終了がない
  | "range-unopened" // 範囲に開始がない
  | "range-nested" // 同じ名前の範囲の重なり
  | "reserved" // 予約された Markdown 記法
  | "page" // ページの中に空行がある
  | "range-limit"; // 同時に開いた範囲が MAX_RANGES 個を超えた

export class XaseError extends Error {
  readonly code: SourceErrorCode | PageErrorCode;
  /** 原稿の誤りなら行番号(1 から)。本文の誤りなら 0。 */
  readonly line: number;
  /** 本文の誤りなら、ページ先頭からの位置(UTF-16)。原稿の誤りなら -1。 */
  readonly offset: number;

  constructor(code: SourceErrorCode | PageErrorCode, line: number, offset: number) {
    super(`Xase: ${code} (${line > 0 ? `line ${line}` : `offset ${offset}`})`);
    this.name = "XaseError";
    this.code = code;
    this.line = line;
    this.offset = offset;
  }
}

// ---- 文字 ----

const LF = 0x0a;
const CR = 0x0d;
const BACKSLASH = 0x5c;
const BACKQUOTE = 0x60;
const OPEN = 0x7b; // {
const BAR = 0x7c; // |
const CLOSE = 0x7d; // }
const STAR = 0x2a;
const CARET = 0x5e;

const isWs = (c: number): boolean => c === 0x20 || c === 0x09;
const isDigit = (c: number): boolean => c >= 0x30 && c <= 0x39;
const isAlpha = (c: number): boolean => (c >= 0x61 && c <= 0x7a) || (c >= 0x41 && c <= 0x5a);
const isIdent = (c: number): boolean => isAlpha(c) || isDigit(c) || c === 0x5f || c === 0x2e || c === 0x2d;
const isPunct = (c: number): boolean =>
  (c >= 0x21 && c <= 0x2f) || (c >= 0x3a && c <= 0x40) || (c >= 0x5b && c <= 0x60) || (c >= 0x7b && c <= 0x7e);

/** 直前の文字に付き、ルビの文字数に数えないもの。 */
const isExtender = (c: number): boolean =>
  (c >= 0x0300 && c <= 0x036f) || (c >= 0x1ab0 && c <= 0x1aff) ||
  (c >= 0x1dc0 && c <= 0x1dff) || c === 0x200d ||
  (c >= 0x20d0 && c <= 0x20ff) || c === 0x3099 || c === 0x309a ||
  (c >= 0xfe00 && c <= 0xfe0f) || (c >= 0xfe20 && c <= 0xfe2f) ||
  (c >= 0x1f3fb && c <= 0x1f3ff) || (c >= 0xe0020 && c <= 0xe007f) ||
  (c >= 0xe0100 && c <= 0xe01ef);

/** pos から始まる行。end は改行を除いた終わり、next は次の行。 */
function lineAt(s: string, pos: number): { end: number; next: number } {
  const lf = s.indexOf("\n", pos);
  if (lf < 0) return { end: s.length, next: s.length };
  return { end: lf > pos && s.charCodeAt(lf - 1) === CR ? lf - 1 : lf, next: lf + 1 };
}

function isBlank(s: string, b: number, e: number): boolean {
  for (; b < e; b++) if (!isWs(s.charCodeAt(b))) return false;
  return true;
}

/** 改行の文字数。改行でなければ 0。 */
function newline(s: string, n: number, i: number): number {
  const c = s.charCodeAt(i);
  if (c === LF) return 1;
  return c === CR && i + 1 < n && s.charCodeAt(i + 1) === LF ? 2 : 0;
}

/** 見出しの行なら true。 */
function isHeading(s: string, b: number, e: number): boolean {
  let i = b;
  while (i < e && s[i] === " ") i++;
  if (i - b > 3) return false;
  let k = i;
  while (k < e && s[k] === "#") k++;
  return k - i >= 1 && k - i <= 6 && (k === e || isWs(s.charCodeAt(k)));
}

// ---- 原稿 ----

export interface Block {
  /** キー。語の間は半角空白1個にそろえてある。 */
  readonly key: string;
  /** 本文。最後の改行は含まない。 */
  readonly body: string;
  /** 開始行の行番号。1 から数える。 */
  readonly line: number;
}

interface Fence {
  indent: number; // 行頭の空白の幅。タブは4と数える
  ch: string;
  count: number;
  info: string;
}

const normalizeKey = (key: string): string => key.split(/[ \t]+/).filter((w) => w !== "").join(" ");

const isXaseInfo = (info: string): boolean =>
  info.startsWith("xase") && (info.length === 4 || isWs(info.charCodeAt(4)));

/** [b, e) がコードブロックの区切りなら、その内容を返す。 */
function readFence(s: string, b: number, e: number): Fence | null {
  let i = b;
  let indent = 0;
  for (; i < e && isWs(s.charCodeAt(i)); i++) indent += s[i] === "\t" ? 4 : 1;
  if (i === e || (s[i] !== "`" && s[i] !== "~")) return null;
  const ch = s.charAt(i);
  let k = i;
  while (k < e && s[k] === ch) k++;
  const count = k - i;
  if (count < 3) return null;
  while (k < e && isWs(s.charCodeAt(k))) k++;
  while (e > k && isWs(s.charCodeAt(e - 1))) e--;
  const info = s.slice(k, e);
  // CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
  // 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
  if (ch === "`" && !isXaseInfo(info) && info.includes("`")) return null;
  return { indent, ch, count, info };
}

function scan(s: string): Block[] {
  const blocks: Block[] = [];
  let pos = s.charCodeAt(0) === 0xfeff ? 1 : 0;
  let line = 1;
  while (pos < s.length) {
    const { end, next } = lineAt(s, pos);
    const open = readFence(s, pos, end);
    const xase = open !== null && isXaseInfo(open.info);
    if (xase && (open.indent > 0 || open.ch !== "`")) throw new XaseError("fence-form", line, -1);
    if (open === null || open.indent > 3) { // 字下げが深いものは、字下げによるコードの一部
      pos = next;
      line++;
      continue;
    }

    // 終了行を探す
    let q = next;
    let lines = 1;
    for (;;) {
      if (q >= s.length) throw new XaseError("fence-unclosed", line, -1);
      const l = lineAt(s, q);
      const f = readFence(s, q, l.end);
      lines++;
      if (f && f.ch === open.ch && f.count >= open.count && f.info === "" && f.indent <= (xase ? 0 : 3)) {
        pos = l.next;
        break;
      }
      q = l.next;
    }
    if (xase) {
      const key = normalizeKey(open.info.slice(4));
      if (!/^[A-Za-z0-9_. -]+$/.test(key)) throw new XaseError("key", line, -1);
      if (q > next) q--;
      if (q > next && s.charCodeAt(q - 1) === CR) q--;
      blocks.push({ key, body: s.slice(next, q), line });
    }
    line += lines;
  }
  return blocks;
}

function checkEncoding(s: string): void {
  let line = 1;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c === LF) line++;
    if (c !== 0 && (c < 0xd800 || c > 0xdfff)) continue;
    const d = s.charCodeAt(i + 1); // 終わりなら NaN
    if (c >= 0xd800 && c <= 0xdbff && d >= 0xdc00 && d <= 0xdfff) i++;
    else throw new XaseError("encoding", line, -1);
  }
}

function decodeUtf8(bytes: Uint8Array): string {
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
  try {
    return decoder.decode(bytes);
  } catch {
    // 誤りの位置は分からないので、行ごとに調べる
    for (let line = 1, pos = 0; ; line++) {
      const lf = bytes.indexOf(LF, pos);
      try {
        decoder.decode(bytes.subarray(pos, lf < 0 ? bytes.length : lf));
      } catch {
        throw new XaseError("encoding", line, -1);
      }
      if (lf < 0) throw new XaseError("encoding", line, -1);
      pos = lf + 1;
    }
  }
}

/** 読み込んだ原稿。tangle の出力を渡す。読み込んだ後は変わらない。 */
export class Scenario {
  /** すべてのブロック。書かれた順。 */
  readonly blocks: readonly Block[];
  readonly #bodies = new Map<string, string>();

  /** 原稿か、UTF-8 のバイト列を読み込む。誤りがあれば XaseError を投げる。 */
  constructor(source: string | Uint8Array) {
    const s = typeof source === "string" ? source : decodeUtf8(source);
    checkEncoding(s);
    this.blocks = scan(s);
    for (const b of this.blocks) {
      if (this.#bodies.has(b.key)) throw new XaseError("duplicate-key", b.line, -1);
      this.#bodies.set(b.key, b.body);
    }
  }

  /** キーの本文を返す。なければ undefined。空のブロックは "" になる。キーの空白の数は問わない。 */
  get(key: string): string | undefined {
    return this.#bodies.get(key) ?? this.#bodies.get(normalizeKey(key));
  }
}

// ---- ページ ----

/** 本文を空行で区切る。空の本文は空の1ページになる。 */
export function splitPages(body: string): string[] {
  const pages: string[] = [];
  let begin = -1;
  let last = 0;
  for (let pos = 0; pos < body.length; ) {
    const { end, next } = lineAt(body, pos);
    if (isBlank(body, pos, end)) {
      if (begin >= 0) pages.push(body.slice(begin, last));
      begin = -1;
    } else {
      if (begin < 0) begin = pos;
      last = end;
    }
    pos = next;
  }
  if (begin >= 0) pages.push(body.slice(begin, last));
  return pages.length > 0 ? pages : [""];
}

// ---- 本文 ----

/**
 * 変数の値。markup は記法として読み、literal は文字どおりに表示する。
 * プレイヤーの入力には literal を使う。undefined は値がないことを表し、{name} と表示する。
 */
export type Value = { readonly markup: string } | { readonly literal: string } | undefined;

/** 変数の値を返す。1ページの解析中に何度も呼ばれるので、同じ名前には同じ値を返すこと。 */
export type Lookup = (name: string) => Value;

export type XaseEventType =
  | "text" // text: 文字。続けて2つ来ることはない
  | "break" // 改行
  | "var" // text: 値のない変数の名前
  | "em-begin"
  | "em-end"
  | "strong-begin"
  | "strong-end"
  | "tcy-begin"
  | "tcy-end"
  | "range-begin" // text: 範囲の名前
  | "range-end" // text: 範囲の名前
  // ルビは ruby-begin 親文字 ruby-reading 読み (ruby-next 親文字 ruby-reading 読み)* ruby-end の順。
  // 親文字と読みは text と var で来る。
  | "ruby-begin"
  | "ruby-reading"
  | "ruby-next"
  | "ruby-end"
  // 警告。表示には影響しない。
  | "warn-ruby-count" // 読みの数が親文字数と合わず、グループルビにした
  | "warn-value"; // text: 閉じていない値を文字どおりにした変数の名前

export interface XaseEvent {
  readonly type: XaseEventType;
  /** 文字や名前。なければ ""。 */
  readonly text: string;
  /** ページ先頭からの位置(UTF-16)。値の中なら変数の位置。 */
  readonly offset: number;
}

export type ParseResult =
  | { readonly ok: true; readonly events: XaseEvent[] }
  | { readonly ok: false; readonly error: PageErrorCode; readonly offset: number };

/** 1ページを解析する。誤りがあれば XaseError を投げる。 */
export function parsePage(page: string, lookup?: Lookup): XaseEvent[] {
  const r = tryParsePage(page, lookup);
  if (!r.ok) throw new XaseError(r.error, 0, r.offset);
  return r.events;
}

/** 1ページを解析する。誤りがあれば、例外を投げずに誤りと位置を返す。 */
export function tryParsePage(page: string, lookup?: Lookup): ParseResult {
  try {
    return { ok: true, events: new Parser(lookup).run(page) };
  } catch (e) {
    if (e instanceof Fail) return { ok: false, error: e.code, offset: e.at };
    throw e;
  }
}

/** 解析中に見つけた誤り。at は、調べている文字列の中の位置。 */
class Fail {
  readonly code: PageErrorCode;
  readonly at: number;
  constructor(code: PageErrorCode, at: number) {
    this.code = code;
    this.at = at;
  }
}

/** 原稿の1ページ、または記法として読む値ひとつ。 */
class Frag {
  readonly s: string;
  readonly varAt: number; // 値なら変数の位置。ページなら -1
  readonly lineStart: boolean; // 先頭が行頭か
  readonly em: boolean; // 外側で開いている強調
  readonly strong: boolean;

  // 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態
  done = 0; // ここより前の記号は調べ終えた
  depth = 0; // 閉じていない [ の数
  label = false; // 直前の角括弧が、行頭で開いた [ か
  readonly lastGt: number; // 最後の > の位置

  constructor(s: string, varAt: number, lineStart: boolean, em: boolean, strong: boolean) {
    this.s = s;
    this.varAt = varAt;
    this.lineStart = lineStart;
    this.em = em;
    this.strong = strong;
    this.lastGt = s.lastIndexOf(">");
  }

  get isValue(): boolean {
    return this.varAt >= 0;
  }
}

/** s[i] から識別子と } が続けば } の次の位置、違えば 0。 */
function nameEnd(s: string, n: number, i: number): number {
  const b = i;
  while (i < n && isIdent(s.charCodeAt(i))) i++;
  return i > b && i < n && s.charCodeAt(i) === CLOSE ? i + 1 : 0;
}

/** s[i] の \ から \s{ か \e{ が始まるか。 */
const isRangeMark = (s: string, i: number): boolean =>
  (s[i + 1] === "s" || s[i + 1] === "e") && s[i + 2] === "{";

/** 行頭の予約記法なら true。 */
function reservedLine(s: string, b: number): boolean {
  let e = lineAt(s, b).end;
  if (isBlank(s, b, e)) return false;
  let i = b;
  while (i < e && s[i] === " ") i++;
  if (i - b > 3 || s[i] === "\t") return true;
  const c = s[i];
  const endsWord = (k: number): boolean => k === e || isWs(s.charCodeAt(k));
  if (c === ">" || c === "|") return true;
  if (isHeading(s, b, e)) return true;
  if ((c === "-" || c === "+" || c === "*") && endsWord(i + 1)) return true;
  let k = i;
  while (k < e && isDigit(s.charCodeAt(k))) k++;
  if (k > i && k - i <= 9 && k < e && (s[k] === "." || s[k] === ")") && endsWord(k + 1)) return true;
  if (e - i >= 3 && s.startsWith("~~~", i)) return true;

  while (e > i && isWs(s.charCodeAt(e - 1))) e--;
  let marks = 0;
  let same = true;
  let table = true;
  let bar = false;
  let dash = false;
  for (k = i; k < e; k++) {
    const d = s[k];
    const ws = isWs(s.charCodeAt(k));
    if (d === c) marks++;
    else if (!ws) same = false;
    if (d === "|") bar = true;
    else if (d === "-") dash = true;
    else if (d !== ":" && !ws) table = false;
  }
  if (same && marks === e - i && (c === "=" || c === "-")) return true;
  if (same && marks >= 3 && (c === "*" || c === "-")) return true;
  return table && bar && dash;
}

/**
 * i で文中の予約記法だと分かれば true。リンクは ] で分かる。
 * i は前から順に渡す。同じ場所を渡し直してもよい。
 */
function reservedInline(f: Frag, i: number): boolean {
  const s = f.s;
  const c = s.charCodeAt(i);
  if (c !== BACKQUOTE && c !== 0x3c && c !== 0x5b && c !== 0x5d) return false;
  if (i < f.done) return false;
  f.done = i + 1;
  if (c === BACKQUOTE) return true;
  const d = s[i + 1] ?? "";
  if (c === 0x3c) {
    return /^[A-Za-z/!?@]$/.test(d) && f.lastGt > i;
  }
  if (c === 0x5b) {
    if (d === "^") return true;
    let k = i;
    while (k > 0 && s[k - 1] === " ") k--;
    f.label = k === 0 || s[k - 1] === "\n";
    f.depth++;
    return false;
  }
  if (f.depth === 0) return false;
  if (d === "(" || d === "[" || (d === ":" && f.label)) return true;
  f.depth--;
  f.label = false;
  return false;
}

// ---- ルビと縦中横の中 ----

type PlainContext = "ruby" | "tcy";

/**
 * 文字、エスケープ、変数だけを i から読み、区切りの位置を返す。
 * 区切りがなければ終わりの位置を返す。ほかのものがあれば Fail を投げる。
 */
function scanPlain(f: Frag, i: number, context: PlainContext): number {
  const s = f.s;
  const n = s.length;
  while (i < n) {
    const c = s.charCodeAt(i);
    if (context === "ruby" ? c === BAR || c === CLOSE : c === CARET) break;
    if (c === BACKSLASH) {
      if (!isPunct(s.charCodeAt(i + 1))) throw new Fail(isRangeMark(s, i) ? "plain" : "escape", i);
      i += 2;
    } else if (c === OPEN) {
      const k = nameEnd(s, n, i + 1);
      if (k === 0) throw new Fail("brace", i);
      i = k;
    } else if (c === CLOSE) {
      throw new Fail("brace", i);
    } else if (c === STAR || c === CARET || newline(s, n, i) > 0) {
      throw new Fail("plain", i);
    } else if (reservedInline(f, i)) {
      throw new Fail("reserved", i);
    } else {
      i++;
    }
  }
  return i;
}

/** 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。 */
function plainValueOk(v: string, context: PlainContext): boolean {
  try {
    return scanPlain(new Frag(v, 0, false, false, false), 0, context) === v.length;
  } catch (e) {
    if (e instanceof Fail) return false;
    throw e;
  }
}

/** ルビか縦中横の中の、文字か変数ひとつ。 */
interface Item {
  readonly text: string;
  readonly isVar: boolean;
  readonly start: boolean; // ルビの文字数に数える文字か
}

// ---- 全体 ----

/** 1ページを解析する。1回目は検査だけ、2回目で要素を作る。 */
class Parser {
  readonly #lookup: Lookup | undefined;
  readonly #events: XaseEvent[] = [];
  #emitting = false;
  #pend = ""; // まとめて知らせるために溜めた文字
  #pendAt = 0;
  #ranges: { name: string; at: number }[] = []; // 開いている範囲。開いた順

  constructor(lookup: Lookup | undefined) {
    this.#lookup = lookup;
  }

  run(page: string): XaseEvent[] {
    const f = new Frag(page, -1, true, false, false);
    this.#frag(f);
    this.#emitting = true;
    this.#frag(f);
    this.#flush();
    return this.#events;
  }

  #flush(): void {
    if (this.#pend === "") return;
    this.#events.push({ type: "text", text: this.#pend, offset: this.#pendAt });
    this.#pend = "";
  }

  #emit(type: XaseEventType, offset: number, text = ""): void {
    if (!this.#emitting) return;
    this.#flush();
    this.#events.push({ type, text, offset });
  }

  #text(text: string, offset: number): void {
    if (!this.#emitting) return;
    if (this.#pend === "") this.#pendAt = offset;
    this.#pend += text;
  }

  #literal(v: string, offset: number): void {
    v.split(/\r?\n/).forEach((line, i) => {
      if (i > 0) this.#emit("break", offset);
      this.#text(line, offset);
    });
  }

  /** [b, e) を、変数の値に入りながら1文字ずつ読む。 */
  *#items(f: Frag, b: number, e: number, context: PlainContext): Generator<Item, void> {
    let any = false; // 1文字でも読んだか
    let joined = false; // 直前が ZWJ か

    function* chars(s: string, i: number, n: number, literal: boolean): Generator<Item, void> {
      while (i < n) {
        if (!literal && s.charCodeAt(i) === BACKSLASH && i + 1 < n) i++;
        const len = newline(s, n, i);
        if (len > 0) {
          yield { text: " ", isVar: false, start: true };
          joined = false;
          i += len;
        } else {
          let cp = s.codePointAt(i)!;
          if (cp > 0xffff && i + 1 >= n) cp = s.charCodeAt(i);
          const text = String.fromCodePoint(cp);
          yield { text, isVar: false, start: !any || (!joined && !isExtender(cp)) };
          joined = cp === 0x200d;
          i += text.length;
        }
        any = true;
      }
    }

    while (b < e) {
      if (f.s.charCodeAt(b) !== OPEN) {
        let k = b;
        while (k < e && f.s.charCodeAt(k) !== OPEN) k += f.s.charCodeAt(k) === BACKSLASH ? 2 : 1;
        yield* chars(f.s, b, k, false);
        b = k;
        continue;
      }
      const k = nameEnd(f.s, e, b + 1);
      const name = f.s.slice(b + 1, k - 1);
      b = k;
      const v = f.isValue ? undefined : this.#lookup?.(name);
      if (v === undefined) {
        yield { text: name, isVar: true, start: true };
        any = true;
        joined = false;
      } else if ("literal" in v) {
        yield* chars(v.literal, 0, v.literal.length, true);
      } else {
        yield* chars(v.markup, 0, v.markup.length, !plainValueOk(v.markup, context));
      }
    }
  }

  #emitItem(it: Item, offset: number): void {
    if (it.isVar) this.#emit("var", offset, it.text);
    else this.#text(it.text, offset);
  }

  #emitPlain(f: Frag, b: number, e: number, context: PlainContext, offset: number): void {
    for (const it of this.#items(f, b, e, context)) this.#emitItem(it, offset);
  }

  #plainEmpty(f: Frag, b: number, e: number, context: PlainContext): boolean {
    for (const _ of this.#items(f, b, e, context)) return false;
    return true;
  }

  /** [b, e) にある変数のうち、閉じていない値を警告する。 */
  #warnValues(f: Frag, b: number, e: number, context: PlainContext, offset: number): void {
    if (f.isValue) return;
    while (b < e) {
      const c = f.s.charCodeAt(b);
      const k = c === OPEN ? nameEnd(f.s, e, b + 1) : 0;
      if (k === 0) {
        b += c === BACKSLASH ? 2 : 1;
        continue;
      }
      const name = f.s.slice(b + 1, k - 1);
      const v = this.#lookup?.(name);
      if (v !== undefined && "markup" in v && !plainValueOk(v.markup, context)) this.#emit("warn-value", offset, name);
      b = k;
    }
  }

  /** at の { から始まるルビを読み、次の位置を返す。値の中でも使えるが、その中の変数は展開しない。 */
  #ruby(f: Frag, at: number, offset: number): number {
    const s = f.s;
    const begin = at + 1;
    const baseEnd = scanPlain(f, begin, "ruby");
    if (baseEnd >= s.length || s.charCodeAt(baseEnd) === CLOSE) throw new Fail("brace", at);
    if (baseEnd === begin) throw new Fail("ruby-empty", at);

    const readings: { b: number; e: number }[] = [];
    let end = baseEnd;
    while (end < s.length && s.charCodeAt(end) === BAR) {
      const b = end + 1;
      end = scanPlain(f, b, "ruby");
      readings.push({ b, e: end });
    }
    if (end >= s.length) throw new Fail("brace", at);
    const next = end + 1;
    if (!this.#emitting) return next;

    this.#warnValues(f, begin, end, "ruby", offset);
    const base = [...this.#items(f, begin, baseEnd, "ruby")];
    if (base.length === 0) return next; // 値が空で親文字がなくなった
    const known = !base.some((it) => it.isVar);
    const count = base.filter((it) => it.start).length;
    const mono = readings.length > 1 && known && count === readings.length;
    if (readings.length > 1 && known && !mono) this.#emit("warn-ruby-count", offset);
    if (readings.every((r) => this.#plainEmpty(f, r.b, r.e, "ruby"))) {
      for (const it of base) this.#emitItem(it, offset);
      return next;
    }

    this.#emit("ruby-begin", offset);
    let r = 0;
    base.forEach((it, i) => {
      if (mono && it.start && i > 0) {
        this.#emit("ruby-reading", offset);
        this.#emitPlain(f, readings[r]!.b, readings[r]!.e, "ruby", offset);
        this.#emit("ruby-next", offset);
        r++;
      }
      this.#emitItem(it, offset);
    });
    this.#emit("ruby-reading", offset);
    for (; r < readings.length; r++) this.#emitPlain(f, readings[r]!.b, readings[r]!.e, "ruby", offset);
    this.#emit("ruby-end", offset);
    return next;
  }

  /** at の ^ から始まる縦中横を読み、次の位置を返す。 */
  #tcy(f: Frag, at: number, offset: number): number {
    const end = scanPlain(f, at + 1, "tcy");
    if (end >= f.s.length || end === at + 1) throw new Fail("tcy", at);
    if (!this.#emitting) return end + 1;
    this.#warnValues(f, at + 1, end, "tcy", offset);
    if (!this.#plainEmpty(f, at + 1, end, "tcy")) {
      this.#emit("tcy-begin", offset);
      this.#emitPlain(f, at + 1, end, "tcy", offset);
      this.#emit("tcy-end", offset);
    }
    return end + 1;
  }

  /** i の \s{name} か \e{name} を読み、次の位置を返す。outer より前は、値の外側で開いた範囲。 */
  #range(f: Frag, i: number, outer: number, offset: number): number {
    const next = nameEnd(f.s, f.s.length, i + 3);
    if (next === 0) throw new Fail("range-form", i);
    const name = f.s.slice(i + 3, next - 1);
    const k = this.#ranges.findIndex((r) => r.name === name);
    if (f.s[i + 1] === "s") {
      if (k >= 0) throw new Fail("range-nested", k >= outer ? this.#ranges[k]!.at : i);
      if (this.#ranges.length === MAX_RANGES) throw new Fail("range-limit", i);
      this.#ranges.push({ name, at: i });
      this.#emit("range-begin", offset, name);
    } else {
      if (k < outer) throw new Fail("range-unopened", i); // 見つからない場合も含む
      this.#ranges.splice(k, 1);
      this.#emit("range-end", offset, name);
    }
    return next;
  }

  /** ページに直接置かれた変数。 */
  #variable(name: string, at: number, lineStart: boolean, em: boolean, strong: boolean): void {
    const v = this.#lookup?.(name);
    if (v === undefined) {
      this.#emit("var", at, name);
      return;
    }
    if ("literal" in v) {
      this.#literal(v.literal, at);
      return;
    }
    const g = new Frag(v.markup, at, lineStart, em, strong);
    const ranges = this.#ranges.slice();
    this.#emitting = false;
    let ok = true;
    try {
      this.#frag(g);
    } catch (e) {
      if (!(e instanceof Fail)) throw e;
      ok = false;
    }
    this.#emitting = true;
    this.#ranges = ranges;
    if (ok) {
      this.#frag(g);
    } else {
      this.#emit("warn-value", at, name);
      this.#literal(v.markup, at);
    }
  }

  /** 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。 */
  #frag(f: Frag): void {
    const s = f.s;
    const n = s.length;
    const open: { kind: "em" | "strong"; at: number }[] = []; // 開いている強調。多くて2つ
    const outer = this.#ranges.length;
    const isOpen = (kind: "em" | "strong"): boolean => open.some((o) => o.kind === kind);

    if (f.lineStart && reservedLine(s, 0)) throw new Fail("reserved", 0);

    let i = 0;
    while (i < n) {
      const offset = f.isValue ? f.varAt : i;
      const len = newline(s, n, i);
      if (len > 0) {
        const k = i + len;
        const { end, next } = lineAt(s, k);
        if ((next > end || (!f.isValue && k < n)) && isBlank(s, k, end)) throw new Fail("page", i);
        this.#emit("break", offset);
        i = k;
        if (reservedLine(s, i)) throw new Fail("reserved", i);
        continue;
      }

      switch (s.charCodeAt(i)) {
        case BACKSLASH:
          if (isPunct(s.charCodeAt(i + 1))) {
            this.#text(s.charAt(i + 1), offset);
            i += 2;
          } else if (isRangeMark(s, i)) {
            i = this.#range(f, i, outer, offset);
          } else {
            throw new Fail("escape", i);
          }
          break;

        case STAR: {
          let run = 1;
          while (s.charCodeAt(i + run) === STAR) run++;
          const inner = open[open.length - 1];
          const kind = run === 1 || (run > 2 && inner?.kind === "em") ? "em" : "strong";
          const width = kind === "em" ? 1 : 2;
          if (inner?.kind === kind) {
            if (inner.at + width === i) throw new Fail("em-empty", i);
            open.pop();
            this.#emit(`${kind}-end`, offset);
          } else if (isOpen(kind)) {
            throw new Fail("em-crossed", i);
          } else if (f[kind]) {
            throw new Fail("em-nested", i);
          } else {
            open.push({ kind, at: i });
            this.#emit(`${kind}-begin`, offset);
          }
          i += width;
          break;
        }

        case CARET:
          i = this.#tcy(f, i, offset);
          break;

        case OPEN: {
          const next = nameEnd(s, n, i + 1);
          if (next === 0) {
            i = this.#ruby(f, i, offset);
            break;
          }
          if (this.#emitting) {
            const name = s.slice(i + 1, next - 1);
            if (f.isValue) this.#emit("var", offset, name);
            else this.#variable(name, i, i === 0 || s[i - 1] === "\n", isOpen("em"), isOpen("strong"));
          }
          i = next;
          break;
        }

        case CLOSE:
          throw new Fail("brace", i);

        default:
          if (reservedInline(f, i)) throw new Fail("reserved", i);
          this.#text(s.charAt(i), offset);
          i++;
      }
    }
    if (open.length > 0) throw new Fail("em-unclosed", open[open.length - 1]!.at);
    if (this.#ranges.length > outer) throw new Fail("range-unclosed", this.#ranges[outer]!.at);
  }
}
