//// Xase の Gleam 実装。Erlang(BEAM)と JavaScript のどちらにも出力できる。
//// 規則は docs/spec.md、書き方は C の参照実装(c/xase.c)に合わせてある。
//// 文字列は UTF-8 のバイト列として読む。位置はどちらの出力先でもバイト単位で、0 から数える。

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

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// この実装が従う仕様(docs/spec.md)の版
pub const spec_version = "0.2.0"

/// 同時に開ける名前付き範囲の数
pub const max_ranges = 16

/// 原稿の構造の誤り
pub type SourceErrorCode {
  /// UTF-8 として不正、または NUL を含む
  Encoding
  /// コードブロックの閉じ忘れ(メモの中も含む)
  FenceUnclosed
  /// xase ブロックが字下げされている、または ~~~
  FenceForm
  /// キーがない、または使えない文字がある
  KeyError
  /// 同じキーのブロックが2つある
  DuplicateKey
}

/// 本文の誤り
pub type PageErrorCode {
  /// 使えないエスケープ
  Escape
  /// { } が変数にもルビにもならない
  Brace
  /// ルビの親文字が空
  RubyEmpty
  /// ルビか縦中横の中に、文字と変数以外がある
  Plain
  /// 縦中横が空、または閉じ忘れ
  Tcy
  /// 強調の中が空
  EmEmpty
  /// 強調の閉じ忘れ
  EmUnclosed
  /// 強調どうしの交差
  EmCrossed
  /// 同じ種類の強調の入れ子
  EmNested
  /// \s{name} \e{name} の書き方
  RangeForm
  /// 範囲に終了がない
  RangeUnclosed
  /// 範囲に開始がない
  RangeUnopened
  /// 同じ名前の範囲の重なり
  RangeNested
  /// 予約された Markdown 記法
  Reserved
  /// ページの中に空行がある
  Page
  /// 同時に開いた範囲が max_ranges 個を超えた
  RangeLimit
}

/// 原稿の誤り。line は行番号で、1 から数える。
pub type SourceError {
  SourceError(code: SourceErrorCode, line: Int)
}

/// 本文の誤り。offset はページ先頭からのバイト数。
pub type PageError {
  PageError(code: PageErrorCode, offset: Int)
}

/// ブロック。key の語の間は半角空白1個にそろえてある。body は最後の改行を含まない。
/// line は開始行の行番号で、1 から数える。
pub type Block {
  Block(key: String, body: String, line: Int)
}

/// 読み込んだ原稿。tangle の出力を渡す。
pub opaque type Scenario {
  Scenario(blocks: List(Block), bodies: Dict(String, String))
}

/// 変数の値。Markup は記法として読み、Literal は文字どおりに表示する。
/// プレイヤーの入力には Literal を使う。値がなければ None を返す。
pub type Value {
  Markup(String)
  Literal(String)
}

pub type EventKind {
  /// text: 文字。続けて2つ来ることはない
  Text
  /// 改行
  Break
  /// text: 値のない変数の名前
  Var
  EmBegin
  EmEnd
  StrongBegin
  StrongEnd
  TcyBegin
  TcyEnd
  /// text: 範囲の名前
  RangeBegin
  /// text: 範囲の名前
  RangeEnd
  /// ルビは RubyBegin 親文字 RubyReading 読み (RubyNext 親文字 RubyReading 読み)* RubyEnd の順。
  /// 親文字と読みは Text と Var で来る。
  RubyBegin
  RubyReading
  RubyNext
  RubyEnd
  /// 警告。読みの数が親文字数と合わず、グループルビにした
  WarnRubyCount
  /// 警告。text: 閉じていない値を文字どおりにした変数の名前
  WarnValue
}

/// 要素。text は文字や名前で、なければ ""。
/// offset はページ先頭からのバイト数。値の中なら変数の位置。
pub type Event {
  Event(kind: EventKind, text: String, offset: Int)
}

// ---- 文字 ----

fn is_ws(c: Int) -> Bool {
  c == 32 || c == 9
}

fn is_digit(c: Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_alpha(c: Int) -> Bool {
  { c >= 97 && c <= 122 } || { c >= 65 && c <= 90 }
}

fn is_ident(c: Int) -> Bool {
  is_alpha(c) || is_digit(c) || c == 95 || c == 46 || c == 45
}

fn is_punct(c: Int) -> Bool {
  { c >= 33 && c <= 47 }
  || { c >= 58 && c <= 64 }
  || { c >= 91 && c <= 96 }
  || { c >= 123 && c <= 126 }
}

/// 直前の文字に付き、ルビの文字数に数えないもの。
fn is_extender(c: Int) -> Bool {
  { c >= 0x0300 && c <= 0x036F }
  || { c >= 0x1AB0 && c <= 0x1AFF }
  || { c >= 0x1DC0 && c <= 0x1DFF }
  || c == 0x200D
  || { c >= 0x20D0 && c <= 0x20FF }
  || c == 0x3099
  || c == 0x309A
  || { c >= 0xFE00 && c <= 0xFE0F }
  || { c >= 0xFE20 && c <= 0xFE2F }
  || { c >= 0x1F3FB && c <= 0x1F3FF }
  || { c >= 0xE0020 && c <= 0xE007F }
  || { c >= 0xE0100 && c <= 0xE01EF }
}

/// s の i バイト目。範囲外なら -1。
fn at(s: BitArray, i: Int) -> Int {
  case bit_array.slice(s, i, 1) {
    Ok(<<b>>) -> b
    _ -> -1
  }
}

/// [b, e) の文字列。
fn sub(s: BitArray, b: Int, e: Int) -> String {
  case bit_array.slice(s, b, e - b) {
    Ok(x) -> result.unwrap(bit_array.to_string(x), "")
    Error(_) -> ""
  }
}

fn skip_while(s: BitArray, i: Int, e: Int, pred: fn(Int) -> Bool) -> Int {
  case i < e && pred(at(s, i)) {
    True -> skip_while(s, i + 1, e, pred)
    False -> i
  }
}

fn skip_back(s: BitArray, e: Int, b: Int, pred: fn(Int) -> Bool) -> Int {
  case e > b && pred(at(s, e - 1)) {
    True -> skip_back(s, e - 1, b, pred)
    False -> e
  }
}

/// [i, e) で最初に byte が現れる位置。なければ -1。
fn find_byte(s: BitArray, i: Int, e: Int, byte: Int) -> Int {
  case i >= e {
    True -> -1
    False ->
      case at(s, i) == byte {
        True -> i
        False -> find_byte(s, i + 1, e, byte)
      }
  }
}

/// i から1文字を読み、バイト数、コードポイント、正しいかを返す。不正なら1バイトを1文字とみなす。
fn decode(s: BitArray, n: Int, i: Int) -> #(Int, Int, Bool) {
  let c = at(s, i)
  let #(len, v, min) = case c {
    _ if c < 0x80 -> #(1, c, 0)
    _ if c >= 0xC2 && c <= 0xDF -> #(2, c - 0xC0, 0x80)
    _ if c >= 0xE0 && c <= 0xEF -> #(3, c - 0xE0, 0x800)
    _ if c >= 0xF0 && c <= 0xF4 -> #(4, c - 0xF0, 0x10000)
    _ -> #(0, c, 0)
  }
  case len {
    1 -> #(1, c, True)
    0 -> #(1, c, False)
    _ if n - i < len -> #(1, c, False)
    _ -> decode_tail(s, i, 1, len, v, min, c)
  }
}

fn decode_tail(
  s: BitArray,
  i: Int,
  k: Int,
  len: Int,
  v: Int,
  min: Int,
  c: Int,
) -> #(Int, Int, Bool) {
  case k == len {
    True ->
      case v < min || v > 0x10FFFF || { v >= 0xD800 && v <= 0xDFFF } {
        True -> #(1, c, False)
        False -> #(len, v, True)
      }
    False -> {
      let d = at(s, i + k)
      case d < 0x80 || d > 0xBF {
        True -> #(1, c, False)
        False -> decode_tail(s, i, k + 1, len, v * 64 + d - 0x80, min, c)
      }
    }
  }
}

/// pos から始まる行の、改行を除いた終わりと、次の行の位置。
fn line_end(s: BitArray, n: Int, pos: Int) -> #(Int, Int) {
  let lf = find_byte(s, pos, n, 10)
  let #(e, next) = case lf < 0 {
    True -> #(n, n)
    False -> #(lf, lf + 1)
  }
  case e < n && e > pos && at(s, e - 1) == 13 {
    True -> #(e - 1, next)
    False -> #(e, next)
  }
}

fn is_blank(s: BitArray, b: Int, e: Int) -> Bool {
  skip_while(s, b, e, is_ws) == e
}

/// 改行のバイト数。改行でなければ 0。
fn newline(s: BitArray, n: Int, i: Int) -> Int {
  case at(s, i) {
    10 -> 1
    13 ->
      case i + 1 < n && at(s, i + 1) == 10 {
        True -> 2
        False -> 0
      }
    _ -> 0
  }
}

/// 見出しの行なら true。
fn is_heading(s: BitArray, b: Int, e: Int) -> Bool {
  let i = skip_while(s, b, e, fn(c) { c == 32 })
  let k = skip_while(s, i, e, fn(c) { c == 35 })
  i - b <= 3 && k - i >= 1 && k - i <= 6 && { k == e || is_ws(at(s, k)) }
}

// ---- 原稿 ----

type Fence {
  Fence(indent: Int, ch: Int, count: Int, info: Int, stop: Int)
}

fn normalize_key(key: String) -> String {
  key
  |> string.replace("\t", " ")
  |> string.split(" ")
  |> list.filter(fn(w) { w != "" })
  |> string.join(" ")
}

fn info_is_xase(s: BitArray, f: Fence) -> Bool {
  f.stop - f.info >= 4
  && sub(s, f.info, f.info + 4) == "xase"
  && { f.stop - f.info == 4 || is_ws(at(s, f.info + 4)) }
}

fn indent_of(s: BitArray, i: Int, e: Int, width: Int) -> #(Int, Int) {
  case i < e && is_ws(at(s, i)) {
    True ->
      indent_of(s, i + 1, e, case at(s, i) == 9 {
        True -> width + 4
        False -> width + 1
      })
    False -> #(i, width)
  }
}

/// [b, e) がコードブロックの区切りなら、その内容を返す。
fn read_fence(s: BitArray, b: Int, e: Int) -> Option(Fence) {
  let #(i, indent) = indent_of(s, b, e, 0)
  let ch = at(s, i)
  let k = skip_while(s, i, e, fn(c) { c == ch })
  case i == e || { ch != 96 && ch != 126 } || k - i < 3 {
    True -> None
    False -> {
      let info = skip_while(s, k, e, is_ws)
      let f = Fence(indent, ch, k - i, info, skip_back(s, e, info, is_ws))
      // CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
      // 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
      case
        ch == 96 && !info_is_xase(s, f) && find_byte(s, info, f.stop, 96) >= 0
      {
        True -> None
        False -> Some(f)
      }
    }
  }
}

fn closes(f: Fence, open: Fence, strict: Bool) -> Bool {
  f.ch == open.ch
  && f.count >= open.count
  && f.info == f.stop
  && f.indent
  <= case strict {
    True -> 0
    False -> 3
  }
}

/// q から終了行を探し、その位置、次の行の位置、飛ばした行数を返す。
fn find_close(
  s: BitArray,
  n: Int,
  q: Int,
  open: Fence,
  strict: Bool,
  skipped: Int,
) -> Result(#(Int, Int, Int), Nil) {
  case q >= n {
    True -> Error(Nil)
    False -> {
      let #(e, next) = line_end(s, n, q)
      let closed = case read_fence(s, q, e) {
        Some(c) -> closes(c, open, strict)
        None -> False
      }
      case closed {
        True -> Ok(#(q, next, skipped))
        False -> find_close(s, n, next, open, strict, skipped + 1)
      }
    }
  }
}

fn make_block(
  s: BitArray,
  f: Fence,
  next: Int,
  q: Int,
  line: Int,
) -> Result(Block, SourceError) {
  let k = skip_while(s, f.info + 4, f.stop, is_ws)
  let valid = fn(c) { is_ws(c) || is_ident(c) }
  use <- bool.guard(
    k == f.stop || skip_while(s, k, f.stop, valid) != f.stop,
    Error(SourceError(KeyError, line)),
  )
  let e = case q > next {
    True -> q - 1
    False -> q
  }
  let e = case e > next && at(s, e - 1) == 13 {
    True -> e - 1
    False -> e
  }
  Ok(Block(normalize_key(sub(s, k, f.stop)), sub(s, next, e), line))
}

fn scan(
  s: BitArray,
  n: Int,
  pos: Int,
  line: Int,
  acc: List(Block),
) -> Result(List(Block), SourceError) {
  case pos >= n {
    True -> Ok(list.reverse(acc))
    False ->
      case scan_line(s, n, pos, line) {
        Ok(#(next, following, None)) -> scan(s, n, next, following, acc)
        Ok(#(next, following, Some(b))) ->
          scan(s, n, next, following, [b, ..acc])
        Error(err) -> Error(err)
      }
  }
}

/// pos の行を読み、次に読む位置と行番号、見つけたブロックを返す。
fn scan_line(
  s: BitArray,
  n: Int,
  pos: Int,
  line: Int,
) -> Result(#(Int, Int, Option(Block)), SourceError) {
  let #(e, next) = line_end(s, n, pos)
  let fence = read_fence(s, pos, e)
  let xase = case fence {
    Some(f) -> info_is_xase(s, f)
    None -> False
  }
  case fence {
    // 字下げが深いものは、字下げによるコードの一部。ただし xase は誤りにする
    Some(f) if f.indent <= 3 || xase ->
      case xase && { f.indent > 0 || f.ch != 96 } {
        True -> Error(SourceError(FenceForm, line))
        False ->
          case find_close(s, n, next, f, xase, 0) {
            Error(Nil) -> Error(SourceError(FenceUnclosed, line))
            Ok(#(q, after, skipped)) -> {
              let following = line + skipped + 2
              case xase {
                False -> Ok(#(after, following, None))
                True ->
                  case make_block(s, f, next, q, line) {
                    Ok(b) -> Ok(#(after, following, Some(b)))
                    Error(err) -> Error(err)
                  }
              }
            }
          }
      }
    _ -> Ok(#(next, line + 1, None))
  }
}

fn count_lines(s: BitArray, i: Int, e: Int, line: Int) -> Int {
  case i >= e {
    True -> line
    False ->
      count_lines(s, i + 1, e, case at(s, i) == 10 {
        True -> line + 1
        False -> line
      })
  }
}

/// 不正な UTF-8 か NUL の位置。なければ -1。
fn bad_utf8(s: BitArray, n: Int, i: Int) -> Int {
  case i >= n {
    True -> -1
    False -> {
      let #(len, cp, ok) = decode(s, n, i)
      case ok && cp != 0 {
        True -> bad_utf8(s, n, i + len)
        False -> i
      }
    }
  }
}

fn index(
  blocks: List(Block),
  bodies: Dict(String, String),
) -> Result(Dict(String, String), SourceError) {
  case blocks {
    [] -> Ok(bodies)
    [b, ..rest] ->
      case dict.has_key(bodies, b.key) {
        True -> Error(SourceError(DuplicateKey, b.line))
        False -> index(rest, dict.insert(bodies, b.key, b.body))
      }
  }
}

/// UTF-8 の原稿を読み込む。
pub fn load_bits(source: BitArray) -> Result(Scenario, SourceError) {
  let n = bit_array.byte_size(source)
  let bad = bad_utf8(source, n, 0)
  use <- bool.guard(
    bad >= 0,
    Error(SourceError(Encoding, count_lines(source, 0, bad, 1))),
  )
  let start = case
    at(source, 0) == 0xEF && at(source, 1) == 0xBB && at(source, 2) == 0xBF
  {
    True -> 3
    False -> 0
  }
  use blocks <- result.try(scan(source, n, start, 1, []))
  use bodies <- result.try(index(blocks, dict.new()))
  Ok(Scenario(blocks, bodies))
}

/// 原稿を読み込む。
pub fn load(source: String) -> Result(Scenario, SourceError) {
  load_bits(bit_array.from_string(source))
}

/// すべてのブロック。書かれた順。
pub fn blocks(scenario: Scenario) -> List(Block) {
  scenario.blocks
}

/// キーの本文を返す。空のブロックは "" になる。キーの空白の数は問わない。
pub fn get(scenario: Scenario, key: String) -> Result(String, Nil) {
  use <- result.lazy_or(dict.get(scenario.bodies, key))
  dict.get(scenario.bodies, normalize_key(key))
}

// ---- ページ ----

/// 本文を空行で区切る。空の本文は空の1ページになる。
pub fn split_pages(body: String) -> List(String) {
  let s = bit_array.from_string(body)
  case pages(s, bit_array.byte_size(s), 0, -1, 0, []) {
    [] -> [""]
    found -> found
  }
}

fn pages(
  s: BitArray,
  n: Int,
  pos: Int,
  begin: Int,
  last: Int,
  acc: List(String),
) -> List(String) {
  case pos >= n {
    True ->
      list.reverse(case begin >= 0 {
        True -> [sub(s, begin, last), ..acc]
        False -> acc
      })
    False -> {
      let #(e, next) = line_end(s, n, pos)
      case is_blank(s, pos, e), begin >= 0 {
        True, True -> pages(s, n, next, -1, 0, [sub(s, begin, last), ..acc])
        True, False -> pages(s, n, next, -1, 0, acc)
        False, True -> pages(s, n, next, begin, e, acc)
        False, False -> pages(s, n, next, pos, e, acc)
      }
    }
  }
}

// ---- 本文 ----

/// 解析中に見つけた誤り。at は、調べている文字列の中の位置。
type Fail {
  Fail(code: PageErrorCode, at: Int)
}

/// 原稿の1ページ、または記法として読む値ひとつ。
type Frag {
  Frag(
    s: BitArray,
    n: Int,
    /// 値なら変数の位置。ページなら -1
    var_at: Int,
    /// 先頭が行頭か
    line_start: Bool,
    /// 外側で開いている強調
    em: Bool,
    strong: Bool,
    /// 最後の > の位置
    last_gt: Int,
  )
}

fn new_frag(
  s: BitArray,
  var_at: Int,
  line_start: Bool,
  em: Bool,
  strong: Bool,
) -> Frag {
  let n = bit_array.byte_size(s)
  Frag(
    s,
    n,
    var_at,
    line_start,
    em,
    strong,
    skip_back(s, n, 0, fn(c) { c != 62 }) - 1,
  )
}

/// 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態。
type Inline {
  Inline(
    /// ここより前の記号は調べ終えた
    done: Int,
    /// 閉じていない [ の数
    depth: Int,
    /// 直前の角括弧が、行頭で開いた [ か
    label: Bool,
  )
}

const fresh = Inline(0, 0, False)

/// 開いている強調。em が偽なら強い強調。
type Open {
  Open(em: Bool, at: Int)
}

/// 解析の状態。1回目は検査だけ、2回目で要素を作る。
type St {
  St(
    lookup: fn(String) -> Option(Value),
    emitting: Bool,
    /// 作った要素。新しいものが先頭
    events: List(Event),
    /// まとめて知らせるために溜めた文字。新しいものが先頭
    pend: List(String),
    pend_at: Int,
    /// 開いている範囲の名前と位置。開いた順
    ranges: List(#(String, Int)),
    /// 今読んでいる断片の、文中の予約記法の状態
    q: Inline,
  )
}

/// ルビか縦中横の中の、文字か変数ひとつ。start はルビの文字数に数える文字か。
type Item {
  Item(text: String, is_var: Bool, start: Bool)
}

/// s[i] から識別子と } が続けば } の次の位置、違えば 0。
fn name_end(s: BitArray, n: Int, i: Int) -> Int {
  let k = skip_while(s, i, n, is_ident)
  case k > i && k < n && at(s, k) == 125 {
    True -> k + 1
    False -> 0
  }
}

/// s[i] の \ から \s{ か \e{ が始まるか。
fn is_range_mark(s: BitArray, i: Int) -> Bool {
  let c = at(s, i + 1)
  { c == 115 || c == 101 } && at(s, i + 2) == 123
}

/// 行頭の予約記法なら true。
fn reserved_line(s: BitArray, n: Int, b: Int) -> Bool {
  let #(e, _) = line_end(s, n, b)
  let i = skip_while(s, b, e, fn(c) { c == 32 })
  let c = at(s, i)
  let word_end = fn(k) { k == e || is_ws(at(s, k)) }
  let k = skip_while(s, i, e, is_digit)
  !is_blank(s, b, e)
  && {
    i - b > 3
    || c == 9
    || c == 62
    || c == 124
    || is_heading(s, b, e)
    || { { c == 45 || c == 43 || c == 42 } && word_end(i + 1) }
    || {
      k > i
      && k - i <= 9
      && k < e
      && { at(s, k) == 46 || at(s, k) == 41 }
      && word_end(k + 1)
    }
    || { e - i >= 3 && c == 126 && at(s, i + 1) == 126 && at(s, i + 2) == 126 }
    || rule_or_table(s, i, skip_back(s, e, i, is_ws), c)
  }
}

fn rule_or_table(s: BitArray, i: Int, e: Int, c: Int) -> Bool {
  let #(marks, same, table, bar, dash) =
    line_stats(s, i, e, c, #(0, True, True, False, False))
  { same && marks == e - i && { c == 61 || c == 45 } }
  || { same && marks >= 3 && { c == 42 || c == 45 } }
  || { table && bar && dash }
}

fn line_stats(
  s: BitArray,
  k: Int,
  e: Int,
  c: Int,
  acc: #(Int, Bool, Bool, Bool, Bool),
) -> #(Int, Bool, Bool, Bool, Bool) {
  case k >= e {
    True -> acc
    False -> {
      let d = at(s, k)
      let ws = is_ws(d)
      let #(marks, same, table, bar, dash) = acc
      let marks = case d == c {
        True -> marks + 1
        False -> marks
      }
      let same = same && { d == c || ws }
      let acc = case d {
        124 -> #(marks, same, table, True, dash)
        45 -> #(marks, same, table, bar, True)
        _ -> #(marks, same, table && { d == 58 || ws }, bar, dash)
      }
      line_stats(s, k + 1, e, c, acc)
    }
  }
}

/// i で文中の予約記法だと分かれば true。リンクは ] で分かる。
/// i は前から順に渡す。同じ場所を渡し直してもよい。
fn reserved_inline(f: Frag, q: Inline, i: Int) -> #(Bool, Inline) {
  let s = f.s
  let c = at(s, i)
  case { c != 96 && c != 60 && c != 91 && c != 93 } || i < q.done {
    True -> #(False, q)
    False -> {
      let q = Inline(..q, done: i + 1)
      let d = at(s, i + 1)
      case c {
        96 -> #(True, q)
        60 -> #(
          { is_alpha(d) || d == 47 || d == 33 || d == 63 || d == 64 }
            && f.last_gt > i,
          q,
        )
        91 ->
          case d == 94 {
            True -> #(True, q)
            False -> {
              let k = skip_back(s, i, 0, fn(x) { x == 32 })
              #(
                False,
                Inline(
                  ..q,
                  depth: q.depth + 1,
                  label: k == 0 || at(s, k - 1) == 10,
                ),
              )
            }
          }
        _ ->
          case q.depth == 0, d == 40 || d == 91 || { d == 58 && q.label } {
            True, _ -> #(False, q)
            False, True -> #(True, q)
            False, False -> #(
              False,
              Inline(..q, depth: q.depth - 1, label: False),
            )
          }
      }
    }
  }
}

// ---- ルビと縦中横の中 ----

/// 文字、エスケープ、変数だけを i から読み、区切りの位置を返す。ruby が偽なら縦中横。
/// 区切りがなければ終わりの位置を返す。
fn scan_plain(
  f: Frag,
  q: Inline,
  i: Int,
  ruby: Bool,
) -> Result(#(Int, Inline), Fail) {
  let s = f.s
  let c = at(s, i)
  let stop = case ruby {
    True -> c == 124 || c == 125
    False -> c == 94
  }
  case i >= f.n || stop {
    True -> Ok(#(i, q))
    False ->
      case c {
        92 ->
          case is_punct(at(s, i + 1)), is_range_mark(s, i) {
            True, _ -> scan_plain(f, q, i + 2, ruby)
            False, True -> Error(Fail(Plain, i))
            False, False -> Error(Fail(Escape, i))
          }
        123 ->
          case name_end(s, f.n, i + 1) {
            0 -> Error(Fail(Brace, i))
            k -> scan_plain(f, q, k, ruby)
          }
        125 -> Error(Fail(Brace, i))
        _ ->
          case c == 42 || c == 94 || newline(s, f.n, i) > 0 {
            True -> Error(Fail(Plain, i))
            False ->
              case reserved_inline(f, q, i) {
                #(True, _) -> Error(Fail(Reserved, i))
                #(False, q) -> scan_plain(f, q, i + 1, ruby)
              }
          }
      }
  }
}

/// 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。
fn plain_value_ok(v: String, ruby: Bool) -> Bool {
  let f = new_frag(bit_array.from_string(v), 0, False, False, False)
  case scan_plain(f, fresh, 0, ruby) {
    Ok(#(e, _)) -> e == f.n
    Error(_) -> False
  }
}

/// 1文字ずつ読むときの状態。any は1文字でも読んだか、joined は直前が ZWJ か。
type Chars {
  Chars(any: Bool, joined: Bool, acc: List(Item))
}

fn chars(s: BitArray, i: Int, n: Int, literal: Bool, cs: Chars) -> Chars {
  case i >= n {
    True -> cs
    False -> {
      let i = case !literal && at(s, i) == 92 && i + 1 < n {
        True -> i + 1
        False -> i
      }
      let #(len, item, joined) = case newline(s, n, i) {
        0 -> {
          let #(len, cp, _) = decode(s, n, i)
          let start = !cs.any || { !cs.joined && !is_extender(cp) }
          #(len, Item(sub(s, i, i + len), False, start), cp == 0x200D)
        }
        len -> #(len, Item(" ", False, True), False)
      }
      chars(s, i + len, n, literal, Chars(True, joined, [item, ..cs.acc]))
    }
  }
}

fn value(st: St, name: String) -> Option(Value) {
  st.lookup(name)
}

/// [b, e) を、変数の値に入りながら1文字ずつ読む。
fn items(st: St, f: Frag, b: Int, e: Int, ruby: Bool) -> List(Item) {
  list.reverse(items_loop(st, f, b, e, ruby, Chars(False, False, [])).acc)
}

fn to_open(s: BitArray, k: Int, e: Int) -> Int {
  case k < e && at(s, k) != 123 {
    True ->
      to_open(
        s,
        case at(s, k) == 92 {
          True -> k + 2
          False -> k + 1
        },
        e,
      )
    False -> k
  }
}

fn items_loop(st: St, f: Frag, b: Int, e: Int, ruby: Bool, cs: Chars) -> Chars {
  case b >= e, at(f.s, b) {
    True, _ -> cs
    False, 123 -> {
      let k = name_end(f.s, e, b + 1)
      let name = sub(f.s, b + 1, k - 1)
      let v = case f.var_at >= 0 {
        True -> None
        False -> value(st, name)
      }
      let cs = case v {
        None -> Chars(True, False, [Item(name, True, True), ..cs.acc])
        Some(Literal(t)) -> {
          let x = bit_array.from_string(t)
          chars(x, 0, bit_array.byte_size(x), True, cs)
        }
        Some(Markup(t)) -> {
          let x = bit_array.from_string(t)
          chars(x, 0, bit_array.byte_size(x), !plain_value_ok(t, ruby), cs)
        }
      }
      items_loop(st, f, k, e, ruby, cs)
    }
    False, _ -> {
      let k = to_open(f.s, b, e)
      items_loop(st, f, k, e, ruby, chars(f.s, b, k, False, cs))
    }
  }
}

// ---- 要素を作る ----

fn flush(st: St) -> St {
  case st.pend {
    [] -> st
    pend -> {
      let text = string.concat(list.reverse(pend))
      St(..st, events: [Event(Text, text, st.pend_at), ..st.events], pend: [])
    }
  }
}

fn emit(st: St, kind: EventKind, offset: Int, text: String) -> St {
  case st.emitting {
    False -> st
    True -> {
      let st = flush(st)
      St(..st, events: [Event(kind, text, offset), ..st.events])
    }
  }
}

fn emit_text(st: St, text: String, offset: Int) -> St {
  case !st.emitting || text == "" {
    True -> st
    False -> {
      let pend_at = case st.pend {
        [] -> offset
        _ -> st.pend_at
      }
      St(..st, pend: [text, ..st.pend], pend_at: pend_at)
    }
  }
}

fn emit_items(st: St, items: List(Item), offset: Int) -> St {
  use st, it <- list.fold(items, st)
  case it.is_var {
    True -> emit(st, Var, offset, it.text)
    False -> emit_text(st, it.text, offset)
  }
}

fn emit_literal(st: St, v: String, offset: Int) -> St {
  let lines = string.split(v, "\n")
  let last = list.length(lines) - 1
  use st, line, i <- list.index_fold(lines, st)
  let st = case i > 0 {
    True -> emit(st, Break, offset, "")
    False -> st
  }
  let line = case i < last && string.ends_with(line, "\r") {
    True -> string.drop_end(line, 1)
    False -> line
  }
  emit_text(st, line, offset)
}

/// [b, e) にある変数のうち、閉じていない値を警告する。
fn warn_values(st: St, f: Frag, b: Int, e: Int, ruby: Bool, offset: Int) -> St {
  let c = at(f.s, b)
  let k = case c == 123 {
    True -> name_end(f.s, e, b + 1)
    False -> 0
  }
  case b >= e || f.var_at >= 0, k, c == 92 {
    True, _, _ -> st
    False, 0, True -> warn_values(st, f, b + 2, e, ruby, offset)
    False, 0, False -> warn_values(st, f, b + 1, e, ruby, offset)
    False, _, _ -> {
      let name = sub(f.s, b + 1, k - 1)
      let st = case value(st, name) {
        Some(Markup(v)) ->
          case plain_value_ok(v, ruby) {
            True -> st
            False -> emit(st, WarnValue, offset, name)
          }
        _ -> st
      }
      warn_values(st, f, k, e, ruby, offset)
    }
  }
}

fn read_readings(
  st: St,
  f: Frag,
  stop: Int,
  acc: List(#(Int, Int)),
) -> Result(#(List(#(Int, Int)), Int, St), Fail) {
  case stop < f.n && at(f.s, stop) == 124 {
    False -> Ok(#(list.reverse(acc), stop, st))
    True ->
      case scan_plain(f, st.q, stop + 1, True) {
        Ok(#(e, q)) ->
          read_readings(St(..st, q: q), f, e, [#(stop + 1, e), ..acc])
        Error(err) -> Error(err)
      }
  }
}

/// a の { から始まるルビを読み、次の位置を返す。値の中でも使えるが、その中の変数は展開しない。
fn parse_ruby(
  st: St,
  f: Frag,
  a: Int,
  offset: Int,
) -> Result(#(Int, St), Fail) {
  let begin = a + 1
  use #(base_end, q) <- result.try(scan_plain(f, st.q, begin, True))
  let st = St(..st, q: q)
  use <- bool.guard(
    base_end >= f.n || at(f.s, base_end) == 125,
    Error(Fail(Brace, a)),
  )
  use <- bool.guard(base_end == begin, Error(Fail(RubyEmpty, a)))
  use #(readings, stop, st) <- result.try(read_readings(st, f, base_end, []))
  use <- bool.guard(stop >= f.n, Error(Fail(Brace, a)))
  let next = stop + 1
  use <- bool.guard(!st.emitting, Ok(#(next, st)))

  let st = warn_values(st, f, begin, stop, True, offset)
  let base = items(st, f, begin, base_end, True)
  use <- bool.guard(base == [], Ok(#(next, st)))
  // 値が空で親文字がなくなったら、何も表示しない
  let known = !list.any(base, fn(it) { it.is_var })
  let count = list.count(base, fn(it) { it.start })
  let readings = list.map(readings, fn(r) { items(st, f, r.0, r.1, True) })
  let nr = list.length(readings)
  let mono = nr > 1 && known && count == nr
  let st = case nr > 1 && known && !mono {
    True -> emit(st, WarnRubyCount, offset, "")
    False -> st
  }
  use <- bool.guard(
    list.all(readings, fn(r) { r == [] }),
    Ok(#(next, emit_items(st, base, offset))),
  )

  let st = emit(st, RubyBegin, offset, "")
  let #(st, rest, _) = {
    use #(st, rest, first), it <- list.fold(base, #(st, readings, True))
    let #(st, rest) = case mono && it.start && !first, rest {
      True, [r, ..more] -> {
        let st = emit(st, RubyReading, offset, "")
        let st = emit_items(st, r, offset)
        #(emit(st, RubyNext, offset, ""), more)
      }
      _, _ -> #(st, rest)
    }
    #(emit_items(st, [it], offset), rest, False)
  }
  let st = emit(st, RubyReading, offset, "")
  let st = list.fold(rest, st, fn(st, r) { emit_items(st, r, offset) })
  Ok(#(next, emit(st, RubyEnd, offset, "")))
}

/// a の ^ から始まる縦中横を読み、次の位置を返す。
fn parse_tcy(st: St, f: Frag, a: Int, offset: Int) -> Result(#(Int, St), Fail) {
  use #(stop, q) <- result.try(scan_plain(f, st.q, a + 1, False))
  let st = St(..st, q: q)
  use <- bool.guard(stop >= f.n || stop == a + 1, Error(Fail(Tcy, a)))
  use <- bool.guard(!st.emitting, Ok(#(stop + 1, st)))
  let st = warn_values(st, f, a + 1, stop, False, offset)
  let st = case items(st, f, a + 1, stop, False) {
    [] -> st
    list -> {
      let st = emit(st, TcyBegin, offset, "")
      emit(emit_items(st, list, offset), TcyEnd, offset, "")
    }
  }
  Ok(#(stop + 1, st))
}

fn find_range(ranges: List(#(String, Int)), name: String, k: Int) -> Int {
  case ranges {
    [] -> -1
    [#(x, _), ..rest] ->
      case x == name {
        True -> k
        False -> find_range(rest, name, k + 1)
      }
  }
}

fn range_at(ranges: List(#(String, Int)), k: Int) -> Int {
  case list.drop(ranges, k) {
    [#(_, at), ..] -> at
    [] -> 0
  }
}

/// i の \s{name} か \e{name} を読み、次の位置を返す。outer 個目までは、値の外側で開いた範囲。
fn parse_range(
  st: St,
  f: Frag,
  i: Int,
  outer: Int,
  offset: Int,
) -> Result(#(Int, St), Fail) {
  let next = name_end(f.s, f.n, i + 3)
  use <- bool.guard(next == 0, Error(Fail(RangeForm, i)))
  let name = sub(f.s, i + 3, next - 1)
  let k = find_range(st.ranges, name, 0)
  case at(f.s, i + 1) == 115 {
    True ->
      case k >= 0, k >= outer, list.length(st.ranges) == max_ranges {
        True, True, _ -> Error(Fail(RangeNested, range_at(st.ranges, k)))
        True, False, _ -> Error(Fail(RangeNested, i))
        False, _, True -> Error(Fail(RangeLimit, i))
        False, _, False -> {
          let st = St(..st, ranges: list.append(st.ranges, [#(name, i)]))
          Ok(#(next, emit(st, RangeBegin, offset, name)))
        }
      }
    False ->
      case k < outer {
        // 見つからない場合も含む
        True -> Error(Fail(RangeUnopened, i))
        False -> {
          let ranges =
            list.append(list.take(st.ranges, k), list.drop(st.ranges, k + 1))
          Ok(#(next, emit(St(..st, ranges: ranges), RangeEnd, offset, name)))
        }
      }
  }
}

/// ページに直接置かれた変数。
fn parse_variable(
  st: St,
  name: String,
  a: Int,
  line_start: Bool,
  em: Bool,
  strong: Bool,
) -> St {
  case value(st, name) {
    None -> emit(st, Var, a, name)
    Some(Literal(v)) -> emit_literal(st, v, a)
    Some(Markup(v)) -> {
      let g = new_frag(bit_array.from_string(v), a, line_start, em, strong)
      let checked = parse_frag(St(..st, emitting: False, q: fresh), g)
      case checked, parse_frag(St(..st, q: fresh), g) {
        Ok(_), Ok(done) -> St(..done, ranges: st.ranges, q: st.q)
        _, _ -> emit_literal(emit(st, WarnValue, a, name), v, a)
      }
    }
  }
}

fn is_open(open: List(Open), em: Bool) -> Bool {
  list.any(open, fn(o) { o.em == em })
}

/// 特別な意味を持たない文字の並びの終わり。
fn plain_run(s: BitArray, i: Int, n: Int) -> Int {
  case i < n {
    False -> i
    True ->
      case at(s, i) {
        10 | 13 | 92 | 42 | 94 | 123 | 125 | 96 | 60 | 91 | 93 -> i
        _ -> plain_run(s, i + 1, n)
      }
  }
}

/// 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。
fn parse_frag(st: St, f: Frag) -> Result(St, Fail) {
  use <- bool.guard(
    f.line_start && reserved_line(f.s, f.n, 0),
    Error(Fail(Reserved, 0)),
  )
  frag_loop(st, f, 0, [], list.length(st.ranges))
}

/// open は開いている強調で、内側が先頭。outer 個目までの範囲は、値の外側で開いたもの。
/// 長いページでもスタックを使い切らないよう、末尾で自分を呼ぶ形にしてある。
fn frag_loop(
  st: St,
  f: Frag,
  i: Int,
  open: List(Open),
  outer: Int,
) -> Result(St, Fail) {
  case i >= f.n {
    True -> finish(st, open, outer)
    False ->
      case frag_step(st, f, i, open, outer) {
        Ok(#(st, i, open)) -> frag_loop(st, f, i, open, outer)
        Error(err) -> Error(err)
      }
  }
}

/// i から記法ひとつ分を読み、状態、次の位置、開いている強調を返す。
fn frag_step(
  st: St,
  f: Frag,
  i: Int,
  open: List(Open),
  outer: Int,
) -> Result(#(St, Int, List(Open)), Fail) {
  let s = f.s
  let n = f.n
  let offset = case f.var_at >= 0 {
    True -> f.var_at
    False -> i
  }
  let c = at(s, i)
  case newline(s, n, i) {
    0 ->
      case c {
        92 ->
          case is_punct(at(s, i + 1)), is_range_mark(s, i) {
            True, _ ->
              Ok(#(emit_text(st, sub(s, i + 1, i + 2), offset), i + 2, open))
            False, True ->
              case parse_range(st, f, i, outer, offset) {
                Ok(#(next, st)) -> Ok(#(st, next, open))
                Error(err) -> Error(err)
              }
            False, False -> Error(Fail(Escape, i))
          }

        42 -> {
          let run = skip_while(s, i, n, fn(x) { x == 42 }) - i
          let em = case run, open {
            1, _ -> True
            _, [Open(em: True, ..), ..] if run > 2 -> True
            _, _ -> False
          }
          let width = case em {
            True -> 1
            False -> 2
          }
          let #(begin, end) = case em {
            True -> #(EmBegin, EmEnd)
            False -> #(StrongBegin, StrongEnd)
          }
          let outer_open = case em {
            True -> f.em
            False -> f.strong
          }
          case open {
            [o, ..rest] if o.em == em ->
              case o.at + width == i {
                True -> Error(Fail(EmEmpty, i))
                False -> Ok(#(emit(st, end, offset, ""), i + width, rest))
              }
            _ ->
              case is_open(open, em), outer_open {
                True, _ -> Error(Fail(EmCrossed, i))
                False, True -> Error(Fail(EmNested, i))
                False, False ->
                  Ok(
                    #(emit(st, begin, offset, ""), i + width, [
                      Open(em, i),
                      ..open
                    ]),
                  )
              }
          }
        }

        94 ->
          case parse_tcy(st, f, i, offset) {
            Ok(#(next, st)) -> Ok(#(st, next, open))
            Error(err) -> Error(err)
          }

        123 ->
          case name_end(s, n, i + 1) {
            0 ->
              case parse_ruby(st, f, i, offset) {
                Ok(#(next, st)) -> Ok(#(st, next, open))
                Error(err) -> Error(err)
              }
            next -> {
              let name = sub(s, i + 1, next - 1)
              let st = case st.emitting, f.var_at >= 0 {
                False, _ -> st
                True, True -> emit(st, Var, offset, name)
                True, False ->
                  parse_variable(
                    st,
                    name,
                    i,
                    i == 0 || at(s, i - 1) == 10,
                    is_open(open, True),
                    is_open(open, False),
                  )
              }
              Ok(#(st, next, open))
            }
          }

        125 -> Error(Fail(Brace, i))

        _ ->
          case reserved_inline(f, st.q, i) {
            #(True, _) -> Error(Fail(Reserved, i))
            #(False, q) -> {
              let k = plain_run(s, i + 1, n)
              Ok(#(emit_text(St(..st, q: q), sub(s, i, k), offset), k, open))
            }
          }
      }

    len -> {
      let k = i + len
      let #(e, next) = line_end(s, n, k)
      case { next > e || { f.var_at < 0 && k < n } } && is_blank(s, k, e) {
        True -> Error(Fail(Page, i))
        False ->
          case reserved_line(s, n, k) {
            True -> Error(Fail(Reserved, k))
            False -> Ok(#(emit(st, Break, offset, ""), k, open))
          }
      }
    }
  }
}

fn finish(st: St, open: List(Open), outer: Int) -> Result(St, Fail) {
  case open, list.length(st.ranges) > outer {
    [o, ..], _ -> Error(Fail(EmUnclosed, o.at))
    [], True -> Error(Fail(RangeUnclosed, range_at(st.ranges, outer)))
    [], False -> Ok(st)
  }
}

/// 1ページを解析し、要素の列を返す。
/// lookup は変数の値を返す。1ページの解析中に何度も呼ばれるので、同じ名前には同じ値を返すこと。
pub fn parse_page(
  page: String,
  lookup: fn(String) -> Option(Value),
) -> Result(List(Event), PageError) {
  let f = new_frag(bit_array.from_string(page), -1, True, False, False)
  let st = St(lookup, False, [], [], 0, [], fresh)
  let result = {
    use _ <- result.try(parse_frag(st, f))
    use st <- result.map(parse_frag(St(..st, emitting: True), f))
    list.reverse(flush(st).events)
  }
  result.map_error(result, fn(e) { PageError(e.code, e.at) })
}
