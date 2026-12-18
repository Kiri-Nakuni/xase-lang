-- SPDX-License-Identifier: MIT OR Apache-2.0 OR Zlib
-- Copyright (c) 2026 The Xase contributors
-- https://github.com/Kiri-Nakuni/xase-lang
--
-- LICENSE NOTICE
-- [English] Free to use, including in commercial games. Choose any one of the MIT,
--   Apache-2.0, or zlib licenses and follow its terms. If unsure, choose zlib: no
--   credit is required in your game. Do not remove this notice from the source.
-- [日本語] 商用のゲームでも無料で使えます。MIT、Apache-2.0、zlib のどれか1つを選び、
--   その条件に従ってください。迷ったら zlib を選べば、ゲーム内のクレジット表記は不要です。
--   ソースコードからこの告知を消さないでください。
-- [简体中文] 可免费使用，包括用于商业游戏。请从 MIT、Apache-2.0、zlib 中任选一个许可证，
--   并遵守其条款。如果不确定，可选择 zlib：无需在游戏中署名。请勿从源代码中删除本声明。
-- [한국어] 상업용 게임에서도 무료로 사용할 수 있습니다. MIT, Apache-2.0, zlib 중 하나를 골라
--   그 조건을 따라 주세요. 잘 모르겠다면 zlib을 고르세요. 게임 안에 크레딧을 표시하지 않아도
--   됩니다. 소스 코드에서 이 고지를 삭제하지 마세요.
--
-- The full license texts prevail over this summary: LICENSE-MIT, LICENSE-APACHE, LICENSE-ZLIB.


-- Xase の Lua 実装。このファイルだけをプロジェクトに入れれば使える。
-- Lua 5.1 から 5.4、LuaJIT、Luau で動く。そのため、goto、//、ビット演算、continue は使わない。
-- 規則は docs/spec.md、書き方は C の参照実装(c/xase.c)に合わせてある。
-- 内部の位置は 0 から数え、外に返す位置だけを 1 から数える。

local M = {}

-- この実装が従う仕様(docs/spec.md)の版
M.SPEC_VERSION = "0.2.0"

-- 同時に開ける名前付き範囲の数
M.MAX_RANGES = 16

local byte, sub, find, match, concat = string.byte, string.sub, string.find, string.match, table.concat

local LF, CR, BS, BQ, OPEN, BAR, CLOSE, STAR, CARET = 10, 13, 92, 96, 123, 124, 125, 42, 94

-- s の i バイト目(0 から数える)。範囲外なら nil
local function at(s, i)
  return byte(s, i + 1)
end

-- ---- 文字 ----

local function is_ws(c)
  return c == 32 or c == 9
end

local function is_digit(c)
  return c ~= nil and c >= 48 and c <= 57
end

local function is_alpha(c)
  return c ~= nil and ((c >= 97 and c <= 122) or (c >= 65 and c <= 90))
end

local function is_ident(c)
  return is_alpha(c) or is_digit(c) or c == 95 or c == 46 or c == 45
end

local function is_punct(c)
  return c ~= nil and ((c >= 33 and c <= 47) or (c >= 58 and c <= 64) or (c >= 91 and c <= 96) or (c >= 123 and c <= 126))
end

-- 直前の文字に付き、ルビの文字数に数えないもの。
local function is_extender(c)
  return (c >= 0x0300 and c <= 0x036F) or (c >= 0x1AB0 and c <= 0x1AFF) or
    (c >= 0x1DC0 and c <= 0x1DFF) or c == 0x200D or
    (c >= 0x20D0 and c <= 0x20FF) or c == 0x3099 or c == 0x309A or
    (c >= 0xFE00 and c <= 0xFE0F) or (c >= 0xFE20 and c <= 0xFE2F) or
    (c >= 0x1F3FB and c <= 0x1F3FF) or (c >= 0xE0020 and c <= 0xE007F) or
    (c >= 0xE0100 and c <= 0xE01EF)
end

-- i から1文字を読み、バイト数、コードポイント、正しいかを返す。不正なら1バイトを1文字とみなす。
local function decode(s, n, i)
  local c = at(s, i)
  if c < 0x80 then return 1, c, true end
  local len, v, min
  if c >= 0xC2 and c <= 0xDF then
    len, v, min = 2, c - 0xC0, 0x80
  elseif c >= 0xE0 and c <= 0xEF then
    len, v, min = 3, c - 0xE0, 0x800
  elseif c >= 0xF0 and c <= 0xF4 then
    len, v, min = 4, c - 0xF0, 0x10000
  else
    return 1, c, false
  end
  if n - i < len then return 1, c, false end
  for k = 1, len - 1 do
    local d = at(s, i + k)
    if d < 0x80 or d > 0xBF then return 1, c, false end
    v = v * 64 + (d - 0x80)
  end
  if v < min or v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF) then return 1, c, false end
  return len, v, true
end

-- pos から始まる行の、改行を除いた終わりと、次の行の位置。
local function line_end(s, n, pos)
  local lf = find(s, "\n", pos + 1, true)
  local e, next = n, n
  if lf then
    e, next = lf - 1, lf
  end
  if e < n and e > pos and at(s, e - 1) == CR then e = e - 1 end
  return e, next
end

local function is_blank(s, b, e)
  for i = b, e - 1 do
    if not is_ws(at(s, i)) then return false end
  end
  return true
end

-- 改行のバイト数。改行でなければ 0。
local function newline(s, n, i)
  local c = at(s, i)
  if c == LF then return 1 end
  if c == CR and i + 1 < n and at(s, i + 1) == LF then return 2 end
  return 0
end

-- 見出しの行なら true。
local function is_heading(s, b, e)
  local i = b
  while i < e and at(s, i) == 32 do i = i + 1 end
  if i - b > 3 then return false end
  local k = i
  while k < e and at(s, k) == 35 do k = k + 1 end
  return k - i >= 1 and k - i <= 6 and (k == e or is_ws(at(s, k)))
end

-- ---- 原稿 ----

local function normalize_key(key)
  local words = {}
  for w in string.gmatch(key, "[^ \t]+") do words[#words + 1] = w end
  return concat(words, " ")
end

local function info_is_xase(s, f)
  return f.stop - f.info >= 4 and sub(s, f.info + 1, f.info + 4) == "xase" and
    (f.stop - f.info == 4 or is_ws(at(s, f.info + 4)))
end

-- [b, e) がコードブロックの区切りなら、その内容を返す。
local function read_fence(s, b, e)
  local i, indent = b, 0
  while i < e and is_ws(at(s, i)) do
    indent = indent + (at(s, i) == 9 and 4 or 1)
    i = i + 1
  end
  local ch = at(s, i)
  if i == e or (ch ~= BQ and ch ~= 126) then return nil end
  local k = i
  while k < e and at(s, k) == ch do k = k + 1 end
  local count = k - i
  if count < 3 then return nil end
  while k < e and is_ws(at(s, k)) do k = k + 1 end
  while e > k and is_ws(at(s, e - 1)) do e = e - 1 end
  local f = { indent = indent, ch = ch, count = count, info = k, stop = e }
  -- CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
  -- 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
  if ch == BQ and not info_is_xase(s, f) and find(sub(s, k + 1, e), "`", 1, true) then return nil end
  return f
end

local function closes(f, open, strict)
  return f.ch == open.ch and f.count >= open.count and f.info == f.stop and f.indent <= (strict and 0 or 3)
end

-- ブロックの一覧を返す。誤りなら nil、誤りの種類、行番号。
local function scan(s)
  local n, pos, line, blocks = #s, 0, 1, {}
  if sub(s, 1, 3) == "\239\187\191" then pos = 3 end
  while pos < n do
    local e, next = line_end(s, n, pos)
    local f = read_fence(s, pos, e)
    local xase = f ~= nil and info_is_xase(s, f)
    if xase and (f.indent > 0 or f.ch ~= BQ) then return nil, "fence-form", line end
    if f == nil or f.indent > 3 then -- 字下げが深いものは、字下げによるコードの一部
      pos = next
      line = line + 1
    else
      -- 終了行を探す
      local q, qline, qnext = next, line + 1, nil
      while true do
        if q >= n then return nil, "fence-unclosed", line end
        local qe
        qe, qnext = line_end(s, n, q)
        local c = read_fence(s, q, qe)
        if c and closes(c, f, xase) then break end
        q = qnext
        qline = qline + 1
      end
      if xase then
        local k = f.info + 4
        while k < f.stop and is_ws(at(s, k)) do k = k + 1 end
        if k == f.stop then return nil, "key", line end
        for i = k, f.stop - 1 do
          local c = at(s, i)
          if not is_ws(c) and not is_ident(c) then return nil, "key", line end
        end
        if q > next then q = q - 1 end
        if q > next and at(s, q - 1) == CR then q = q - 1 end
        blocks[#blocks + 1] = { key = normalize_key(sub(s, k + 1, f.stop)), body = sub(s, next + 1, q), line = line }
      end
      pos = qnext
      line = qline + 1
    end
  end
  return blocks
end

-- 正しい UTF-8 で NUL を含まなければ nil。だめなら、その行番号。
local function bad_utf8_line(s)
  local n, i = #s, 0
  while i < n do
    local len, cp, ok = decode(s, n, i)
    if not ok or cp == 0 then
      local line = 1
      for _ in string.gmatch(sub(s, 1, i), "\n") do line = line + 1 end
      return line
    end
    i = i + len
  end
  return nil
end

local Scenario = {}
Scenario.__index = Scenario

-- キーの本文を返す。なければ nil。空のブロックは "" になる。キーの空白の数は問わない。
function Scenario:get(key)
  return self.bodies[key] or self.bodies[normalize_key(key)]
end

-- 原稿(tangle の出力)を読み込む。誤りがあれば nil、誤りの種類、行番号を返す。
-- 返す表の blocks に、すべてのブロック(key、body、line)が書かれた順に入る。
function M.load(source)
  assert(type(source) == "string", "source must be a string")
  local line = bad_utf8_line(source)
  if line then return nil, "encoding", line end
  local blocks, code
  blocks, code, line = scan(source)
  if not blocks then return nil, code, line end
  local bodies = {}
  for _, b in ipairs(blocks) do
    if bodies[b.key] then return nil, "duplicate-key", b.line end
    bodies[b.key] = b.body
  end
  return setmetatable({ blocks = blocks, bodies = bodies }, Scenario)
end

-- ---- ページ ----

-- 本文を空行で区切る。空の本文は空の1ページになる。
function M.split_pages(body)
  local pages, n, pos, begin, last = {}, #body, 0, nil, 0
  while pos < n do
    local e, next = line_end(body, n, pos)
    if is_blank(body, pos, e) then
      if begin then pages[#pages + 1] = sub(body, begin + 1, last) end
      begin = nil
    else
      begin = begin or pos
      last = e
    end
    pos = next
  end
  if begin then pages[#pages + 1] = sub(body, begin + 1, last) end
  if #pages == 0 then pages[1] = "" end
  return pages
end

-- ---- 本文 ----

-- 解析中に見つけた誤り。at は、調べている文字列の中の位置。
local Fail = {}

local function fail(code, i)
  error(setmetatable({ code = code, at = i }, Fail), 0)
end

local function is_fail(e)
  return type(e) == "table" and getmetatable(e) == Fail
end

-- 原稿の1ページ、または記法として読む値ひとつ。
local function new_frag(s, var_at, line_start, em, strong)
  return {
    s = s,
    n = #s,
    var_at = var_at, -- 値なら変数の位置。ページなら -1
    line_start = line_start, -- 先頭が行頭か
    em = em, -- 外側で開いている強調
    strong = strong,
    -- 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態
    done = 0, -- ここより前の記号は調べ終えた
    depth = 0, -- 閉じていない [ の数
    label = false, -- 直前の角括弧が、行頭で開いた [ か
    last_gt = nil, -- 最後の > の位置。まだ探していなければ nil
  }
end

-- s[i] から識別子と } が続けば } の次の位置、違えば 0。
local function name_end(s, n, i)
  local b = i
  while i < n and is_ident(at(s, i)) do i = i + 1 end
  if i > b and i < n and at(s, i) == CLOSE then return i + 1 end
  return 0
end

-- s[i] の \ から \s{ か \e{ が始まるか。
local function is_range_mark(s, i)
  local c = at(s, i + 1)
  return (c == 115 or c == 101) and at(s, i + 2) == OPEN
end

-- 行頭の予約記法なら true。
local function reserved_line(s, n, b)
  local e = line_end(s, n, b)
  if is_blank(s, b, e) then return false end
  local i = b
  while i < e and at(s, i) == 32 do i = i + 1 end
  if i - b > 3 or at(s, i) == 9 then return true end
  local c = at(s, i)
  if c == 62 or c == BAR then return true end
  if is_heading(s, b, e) then return true end
  if (c == 45 or c == 43 or c == STAR) and (i + 1 == e or is_ws(at(s, i + 1))) then return true end
  local k = i
  while k < e and is_digit(at(s, k)) do k = k + 1 end
  if k > i and k - i <= 9 and k < e and (at(s, k) == 46 or at(s, k) == 41) and (k + 1 == e or is_ws(at(s, k + 1))) then
    return true
  end
  if e - i >= 3 and c == 126 and at(s, i + 1) == 126 and at(s, i + 2) == 126 then return true end

  while e > i and is_ws(at(s, e - 1)) do e = e - 1 end
  local marks, same, table_row, bar, dash = 0, true, true, false, false
  for j = i, e - 1 do
    local d = at(s, j)
    local ws = is_ws(d)
    if d == c then
      marks = marks + 1
    elseif not ws then
      same = false
    end
    if d == BAR then
      bar = true
    elseif d == 45 then
      dash = true
    elseif d ~= 58 and not ws then
      table_row = false
    end
  end
  if same and marks == e - i and (c == 61 or c == 45) then return true end
  if same and marks >= 3 and (c == STAR or c == 45) then return true end
  return table_row and bar and dash
end

-- i で文中の予約記法だと分かれば true。リンクは ] で分かる。
-- i は前から順に渡す。同じ場所を渡し直してもよい。
local function reserved_inline(f, i)
  local s = f.s
  local c = at(s, i)
  if c ~= BQ and c ~= 60 and c ~= 91 and c ~= 93 then return false end
  if i < f.done then return false end
  f.done = i + 1
  if c == BQ then return true end
  local d = at(s, i + 1)
  if c == 60 then
    if not (is_alpha(d) or d == 47 or d == 33 or d == 63 or d == 64) then return false end
    if f.last_gt == nil then f.last_gt = (match(s, "^.*()>") or 0) - 1 end
    return f.last_gt > i
  end
  if c == 91 then
    if d == CARET then return true end
    local k = i
    while k > 0 and at(s, k - 1) == 32 do k = k - 1 end
    f.label = k == 0 or at(s, k - 1) == LF
    f.depth = f.depth + 1
    return false
  end
  if f.depth == 0 then return false end
  if d == 40 or d == 91 or (d == 58 and f.label) then return true end
  f.depth = f.depth - 1
  f.label = false
  return false
end

-- ---- ルビと縦中横の中 ----

-- 文字、エスケープ、変数だけを i から読み、区切りの位置を返す。ruby が偽なら縦中横。
-- 区切りがなければ終わりの位置を返す。ほかのものがあれば fail する。
local function scan_plain(f, i, ruby)
  local s, n = f.s, f.n
  while i < n do
    local c = at(s, i)
    if ruby and (c == BAR or c == CLOSE) or not ruby and c == CARET then break end
    if c == BS then
      if not is_punct(at(s, i + 1)) then fail(is_range_mark(s, i) and "plain" or "escape", i) end
      i = i + 2
    elseif c == OPEN then
      local k = name_end(s, n, i + 1)
      if k == 0 then fail("brace", i) end
      i = k
    elseif c == CLOSE then
      fail("brace", i)
    elseif c == STAR or c == CARET or newline(s, n, i) > 0 then
      fail("plain", i)
    elseif reserved_inline(f, i) then
      fail("reserved", i)
    else
      i = i + 1
    end
  end
  return i
end

-- 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。
local function plain_value_ok(v, ruby)
  local ok, r = pcall(scan_plain, new_frag(v, 0, false, false, false), 0, ruby)
  if ok then return r == #v end
  if is_fail(r) then return false end
  error(r, 0)
end

-- ---- 全体 ----

-- 解析の状態は P に持つ。1回目は検査だけ、2回目で要素を作る。

local function flush(P)
  if #P.pend == 0 then return end
  P.events[#P.events + 1] = { type = "text", text = concat(P.pend), offset = P.pend_at + 1 }
  P.pend = {}
end

local function emit(P, type, offset, text)
  if not P.emitting then return end
  flush(P)
  P.events[#P.events + 1] = { type = type, text = text or "", offset = offset + 1 }
end

local function emit_text(P, text, offset)
  if not P.emitting or text == "" then return end
  if #P.pend == 0 then P.pend_at = offset end
  P.pend[#P.pend + 1] = text
end

local function emit_literal(P, v, offset)
  local n, i, b = #v, 0, 0
  while i < n do
    local len = newline(v, n, i)
    if len == 0 then
      i = i + 1
    else
      emit_text(P, sub(v, b + 1, i), offset)
      emit(P, "break", offset)
      i = i + len
      b = i
    end
  end
  emit_text(P, sub(v, b + 1, n), offset)
end

-- 変数の値。"markup" か "literal" と文字列を返す。値がなければ nil。
local function get_value(P, name)
  if not P.lookup then return nil end
  local v = P.lookup(name)
  if v == nil then return nil end
  if v.literal ~= nil then return "literal", tostring(v.literal) end
  return "markup", v.markup ~= nil and tostring(v.markup) or ""
end

-- [b, e) を、変数の値に入りながら1文字ずつ読む。
-- 各要素は text、var(値のない変数か)、start(ルビの文字数に数えるか)を持つ。
local function items(P, f, b, e, ruby)
  local list, any, joined = {}, false, false -- 1文字でも読んだか、直前が ZWJ か
  local function chars(s, i, n, literal)
    while i < n do
      if not literal and at(s, i) == BS and i + 1 < n then i = i + 1 end
      local len = newline(s, n, i)
      if len > 0 then
        list[#list + 1] = { text = " ", start = true }
        joined = false
      else
        local cp
        len, cp = decode(s, n, i)
        list[#list + 1] = { text = sub(s, i + 1, i + len), start = not any or (not joined and not is_extender(cp)) }
        joined = cp == 0x200D
      end
      any = true
      i = i + len
    end
  end

  local s = f.s
  while b < e do
    if at(s, b) ~= OPEN then
      local k = b
      while k < e and at(s, k) ~= OPEN do k = k + (at(s, k) == BS and 2 or 1) end
      chars(s, b, k, false)
      b = k
    else
      local k = name_end(s, e, b + 1)
      local name = sub(s, b + 2, k - 1)
      b = k
      local kind, v
      if f.var_at < 0 then kind, v = get_value(P, name) end
      if kind == nil then
        list[#list + 1] = { text = name, var = true, start = true }
        any = true
        joined = false
      elseif kind == "literal" then
        chars(v, 0, #v, true)
      else
        chars(v, 0, #v, not plain_value_ok(v, ruby))
      end
    end
  end
  return list
end

local function emit_items(P, list, offset)
  for _, it in ipairs(list) do
    if it.var then
      emit(P, "var", offset, it.text)
    else
      emit_text(P, it.text, offset)
    end
  end
end

-- [b, e) にある変数のうち、閉じていない値を警告する。
local function warn_values(P, f, b, e, ruby, offset)
  if f.var_at >= 0 then return end
  local s = f.s
  while b < e do
    local c = at(s, b)
    local k = c == OPEN and name_end(s, e, b + 1) or 0
    if k == 0 then
      b = b + (c == BS and 2 or 1)
    else
      local name = sub(s, b + 2, k - 1)
      local kind, v = get_value(P, name)
      if kind == "markup" and not plain_value_ok(v, ruby) then emit(P, "warn-value", offset, name) end
      b = k
    end
  end
end

-- a の { から始まるルビを読み、次の位置を返す。値の中でも使えるが、その中の変数は展開しない。
local function parse_ruby(P, f, a, offset)
  local s, n = f.s, f.n
  local begin = a + 1
  local base_end = scan_plain(f, begin, true)
  if base_end >= n or at(s, base_end) == CLOSE then fail("brace", a) end
  if base_end == begin then fail("ruby-empty", a) end

  local readings, stop = {}, base_end
  while stop < n and at(s, stop) == BAR do
    local rb = stop + 1
    stop = scan_plain(f, rb, true)
    readings[#readings + 1] = { rb, stop }
  end
  if stop >= n then fail("brace", a) end
  local next = stop + 1
  if not P.emitting then return next end

  warn_values(P, f, begin, stop, true, offset)
  local base = items(P, f, begin, base_end, true)
  if #base == 0 then return next end -- 値が空で親文字がなくなった
  local known, count = true, 0
  for _, it in ipairs(base) do
    if it.var then known = false end
    if it.start then count = count + 1 end
  end
  local mono = #readings > 1 and known and count == #readings
  if #readings > 1 and known and not mono then emit(P, "warn-ruby-count", offset) end
  local all_empty = true
  for _, r in ipairs(readings) do
    if #items(P, f, r[1], r[2], true) > 0 then all_empty = false end
  end
  if all_empty then
    emit_items(P, base, offset)
    return next
  end

  emit(P, "ruby-begin", offset)
  local r = 1
  for i, it in ipairs(base) do
    if mono and it.start and i > 1 then
      emit(P, "ruby-reading", offset)
      emit_items(P, items(P, f, readings[r][1], readings[r][2], true), offset)
      emit(P, "ruby-next", offset)
      r = r + 1
    end
    emit_items(P, { it }, offset)
  end
  emit(P, "ruby-reading", offset)
  for j = r, #readings do emit_items(P, items(P, f, readings[j][1], readings[j][2], true), offset) end
  emit(P, "ruby-end", offset)
  return next
end

-- a の ^ から始まる縦中横を読み、次の位置を返す。
local function parse_tcy(P, f, a, offset)
  local stop = scan_plain(f, a + 1, false)
  if stop >= f.n or stop == a + 1 then fail("tcy", a) end
  if not P.emitting then return stop + 1 end
  warn_values(P, f, a + 1, stop, false, offset)
  local list = items(P, f, a + 1, stop, false)
  if #list > 0 then
    emit(P, "tcy-begin", offset)
    emit_items(P, list, offset)
    emit(P, "tcy-end", offset)
  end
  return stop + 1
end

-- i の \s{name} か \e{name} を読み、次の位置を返す。outer 個目までは、値の外側で開いた範囲。
local function parse_range(P, f, i, outer, offset)
  local s = f.s
  local next = name_end(s, f.n, i + 3)
  if next == 0 then fail("range-form", i) end
  local name = sub(s, i + 4, next - 1)
  local k
  for j, r in ipairs(P.ranges) do
    if r.name == name then k = j end
  end
  if at(s, i + 1) == 115 then
    if k then fail("range-nested", k > outer and P.ranges[k].at or i) end
    if #P.ranges == M.MAX_RANGES then fail("range-limit", i) end
    P.ranges[#P.ranges + 1] = { name = name, at = i }
    emit(P, "range-begin", offset, name)
  else
    if k == nil or k <= outer then fail("range-unopened", i) end
    table.remove(P.ranges, k)
    emit(P, "range-end", offset, name)
  end
  return next
end

local parse_frag

-- ページに直接置かれた変数。
local function parse_variable(P, name, a, line_start, em, strong)
  local kind, v = get_value(P, name)
  if kind == nil then
    emit(P, "var", a, name)
    return
  end
  if kind == "literal" then
    emit_literal(P, v, a)
    return
  end
  local g = new_frag(v, a, line_start, em, strong)
  local saved = {}
  for j, r in ipairs(P.ranges) do saved[j] = r end
  P.emitting = false
  local ok, err = pcall(parse_frag, P, g)
  P.emitting = true
  P.ranges = saved
  if ok then
    parse_frag(P, g)
  elseif is_fail(err) then
    emit(P, "warn-value", a, name)
    emit_literal(P, v, a)
  else
    error(err, 0)
  end
end

local function is_open(open, kind)
  return (open[1] ~= nil and open[1].kind == kind) or (open[2] ~= nil and open[2].kind == kind)
end

-- 特別な意味を持たない文字の並び
local PLAIN_RUN = "^[^\n\r\\%*%^{}`<%[%]]+"

-- 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。
parse_frag = function(P, f)
  local s, n = f.s, f.n
  local open = {} -- 開いている強調。多くて2つ
  local outer = #P.ranges

  if f.line_start and reserved_line(s, n, 0) then fail("reserved", 0) end

  local i = 0
  while i < n do
    local offset = f.var_at >= 0 and f.var_at or i
    local c = at(s, i)
    local len = newline(s, n, i)
    if len > 0 then
      local k = i + len
      local e, next = line_end(s, n, k)
      if (next > e or (f.var_at < 0 and k < n)) and is_blank(s, k, e) then fail("page", i) end
      emit(P, "break", offset)
      i = k
      if reserved_line(s, n, i) then fail("reserved", i) end
    elseif c == BS then
      if is_punct(at(s, i + 1)) then
        emit_text(P, sub(s, i + 2, i + 2), offset)
        i = i + 2
      elseif is_range_mark(s, i) then
        i = parse_range(P, f, i, outer, offset)
      else
        fail("escape", i)
      end
    elseif c == STAR then
      local run = 1
      while at(s, i + run) == STAR do run = run + 1 end
      local inner = open[#open]
      local kind = (run == 1 or (run > 2 and inner ~= nil and inner.kind == "em")) and "em" or "strong"
      local width = kind == "em" and 1 or 2
      if inner ~= nil and inner.kind == kind then
        if inner.at + width == i then fail("em-empty", i) end
        open[#open] = nil
        emit(P, kind .. "-end", offset)
      elseif is_open(open, kind) then
        fail("em-crossed", i)
      elseif f[kind] then
        fail("em-nested", i)
      else
        open[#open + 1] = { kind = kind, at = i }
        emit(P, kind .. "-begin", offset)
      end
      i = i + width
    elseif c == CARET then
      i = parse_tcy(P, f, i, offset)
    elseif c == OPEN then
      local next = name_end(s, n, i + 1)
      if next == 0 then
        i = parse_ruby(P, f, i, offset)
      else
        if P.emitting then
          local name = sub(s, i + 2, next - 1)
          if f.var_at >= 0 then
            emit(P, "var", offset, name)
          else
            parse_variable(P, name, i, i == 0 or at(s, i - 1) == LF, is_open(open, "em"), is_open(open, "strong"))
          end
        end
        i = next
      end
    elseif c == CLOSE then
      fail("brace", i)
    else
      local _, e = find(s, PLAIN_RUN, i + 1)
      if e then
        emit_text(P, sub(s, i + 1, e), offset)
        i = e
      else
        if reserved_inline(f, i) then fail("reserved", i) end
        emit_text(P, sub(s, i + 1, i + 1), offset)
        i = i + 1
      end
    end
  end
  if #open > 0 then fail("em-unclosed", open[#open].at) end
  if #P.ranges > outer then fail("range-unclosed", P.ranges[outer + 1].at) end
end

-- 1ページを解析し、要素の表を返す。誤りがあれば nil、誤りの種類、位置(1 から)を返す。
-- 要素は type、text、offset(ページの何バイト目か。値の中なら変数の位置)を持つ。
-- lookup(name) は変数の値を { markup = "..." } か { literal = "..." } で返す。値がなければ nil。
-- 1ページの解析中に何度も呼ばれるので、同じ名前には同じ値を返すこと。
function M.parse_page(page, lookup)
  assert(type(page) == "string", "page must be a string")
  local P = { lookup = lookup, emitting = false, events = {}, pend = {}, pend_at = 0, ranges = {} }
  local f = new_frag(page, -1, true, false, false)
  local ok, err = pcall(function()
    parse_frag(P, f)
    P.emitting = true
    parse_frag(P, f)
    flush(P)
  end)
  if ok then return P.events end
  if is_fail(err) then return nil, err.code, err.at + 1 end
  error(err, 0)
end

return M
