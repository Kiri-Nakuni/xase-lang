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


-- Lua 実装のテスト。C の参照実装の結果(tests/vectors.txt か build/test --vectors の出力)を読み、照合する。
-- 入力の形式は c/tests/test.c を参照。
-- io がある処理系は標準入力から、Luau は build/vectors.luau(make test-lua が作る)から読む。

local xase, data
if dofile then
  local dir = string.match(arg and arg[0] or "", "^(.*[/\\])") or "./"
  xase = dofile(dir .. "../xase.lua")
  data = io.read("*a")
else
  xase = require("../xase")
  data = require("../../build/vectors")
end

-- 並びは c/xase.h の番号に合わせる
local EVENTS = {
  "text", "break", "var", "em-begin", "em-end", "strong-begin", "strong-end", "tcy-begin", "tcy-end",
  "range-begin", "range-end", "ruby-begin", "ruby-reading", "ruby-next", "ruby-end", "warn-ruby-count", "warn-value" }
local ERRORS = {
  "", "", "encoding", "fence-unclosed", "fence-form", "key", "escape", "brace", "ruby-empty", "plain", "tcy",
  "em-empty", "em-unclosed", "em-crossed", "em-nested", "range-form", "range-unclosed", "range-unopened",
  "range-nested", "reserved", "page", "range-limit" }

local function index(list, v)
  for i, x in ipairs(list) do
    if x == v then return i end
  end
  return -1
end

local cases, failures = 0, 0

local function check(ok, what)
  cases = cases + 1
  if ok then return end
  failures = failures + 1
  if failures <= 10 then print("失敗: " .. what) end
end

local function unescape(s)
  local map = { t = "\t", n = "\n", r = "\r" }
  return (string.gsub(s, "\\(.)", function(c) return map[c] or c end))
end

local function escape(s)
  return (string.gsub(s, "[\\\t\n\r]", { ["\\"] = "\\\\", ["\t"] = "\\t", ["\n"] = "\\n", ["\r"] = "\\r" }))
end

local function split(s)
  local f = {}
  for x in string.gmatch(s .. "\t", "([^\t]*)\t") do f[#f + 1] = x end
  return f
end

-- 位置は、C は 0 から、Lua は 1 から数える
local function run_page(page, values)
  local events, code, offset = xase.parse_page(page, function(name) return values[name] end)
  if not events then return { "R\t" .. index(ERRORS, code) .. "\t" .. (offset - 1) } end
  local got = {}
  for _, e in ipairs(events) do
    got[#got + 1] = "E\t" .. (index(EVENTS, e.type) - 1) .. "\t" .. (e.offset - 1) .. "\t" .. escape(e.text)
  end
  got[#got + 1] = "R\t0\t0"
  return got
end

local function run_source(source, want)
  local sc, code, line = xase.load(source)
  if sc then
    local got = {}
    for _, b in ipairs(sc.blocks) do
      got[#got + 1] = "B\t" .. b.line .. "\t" .. b.key .. "\t" .. escape(b.body)
      for _, page in ipairs(xase.split_pages(b.body)) do got[#got + 1] = "G\t" .. escape(page) end
    end
    got[#got + 1] = "R\t1\t0"
    return got
  end
  if code == "duplicate-key" then
    -- 重複は、C では中核でなく CLI が調べる
    local seen, ok = {}, false
    for _, l in ipairs(want) do
      local f = split(l)
      if f[1] == "B" then
        if f[2] == tostring(line) and seen[f[3]] then ok = true end
        seen[f[3]] = true
      end
    end
    check(ok, "重複ではない: " .. escape(source))
    return want
  end
  -- 誤りがあれば何も返さないので、途中のブロックは比べない
  while #want > 1 do table.remove(want, 1) end
  return { "R\t" .. index(ERRORS, code) .. "\t" .. line }
end

local function vectors()
  local values, want, head, n = {}, {}, nil, 0
  for line in string.gmatch(data, "([^\n]*)\n") do
    local f = split(line)
    if f[1] == "V" then
      local v = unescape(f[4])
      values[f[2]] = f[3] == "literal" and { literal = v } or { markup = v }
    elseif f[1] == "P" or f[1] == "S" then
      head = line
      want = {}
    else
      want[#want + 1] = line
      if f[1] == "R" and head then
        local text = unescape(string.sub(head, 3))
        local got
        if string.sub(head, 1, 1) == "P" then
          got = run_page(text, values)
          values = {}
        else
          got = run_source(text, want)
        end
        local a, b = table.concat(want, "\n"), table.concat(got, "\n")
        check(a == b, head .. "\n  " .. a .. "\n と違う\n  " .. b)
        head = nil
        n = n + 1
      end
    end
  end
  check(head == nil, "入力が途中で終わった")
  return n
end

local function api()
  local source = "\239\187\191メモ\n```xase  main \t E1\r\nあ\r\n\r\nい\r\n```\n```xase a\n```\n"
  local s = xase.load(source)
  check(s:get("main E1") == "あ\r\n\r\nい", "get")
  check(s:get(" main   E1 ") == "あ\r\n\r\nい", "空白の数")
  check(s:get("a") == "" and #xase.split_pages("") == 1 and xase.split_pages("")[1] == "", "空のブロック")
  check(s:get("main") == nil and s:get("") == nil, "ないキー")
  check(#s.blocks == 2 and s.blocks[1].key == "main E1" and s.blocks[1].line == 2, "blocks")
  local function bad(want, line, source)
    local x, code, l = xase.load(source)
    check(x == nil and code == want and l == line, want .. " でなく " .. tostring(code) .. " " .. tostring(l))
  end
  bad("duplicate-key", 3, "```xase a b\n```\n```xase a  b\n```\n")
  bad("encoding", 2, "a\n\255")
  bad("encoding", 2, "a\nb\230\188")
  bad("encoding", 1, "a\0")
  local events, code, offset = xase.parse_page("a*b")
  check(events == nil and code == "em-unclosed" and offset == 2, "誤りの位置")
  check(xase.parse_page("{u}")[1].type == "var", "lookup なし")
  check(#xase.parse_page("{{x}|a|b}", function() return { literal = "\255\255" } end) > 0, "不正な値")
  -- 値を返す関数の誤りは、そのまま呼び出し側に届く
  local ok, err = pcall(xase.parse_page, "{x}", function() error("from lookup", 0) end)
  check(not ok and err == "from lookup", "lookup の誤り")
  check(xase.MAX_RANGES == 16, "MAX_RANGES")
end

-- 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。
local function long()
  for _, unit in ipairs({ "\\s{a}x\\e{a}", "[a", "[a]x", "<a ", "[a\na", "[a[b]: ", "{<a|[}", "*a*b" }) do
    local t = os.clock()
    check(#xase.parse_page(string.rep(unit, 100000)) > 0, unit)
    check(os.clock() - t < 5, unit .. " が遅い")
  end
end

api()
long()
local n = vectors()
check(n > 100, "照合する入力が少ない")
print(string.format("lua (%s): C と照合 %d 件、検査 %d 件、失敗 %d 件", jit and jit.version or _VERSION, n, cases, failures))
if failures > 0 then
  if os and os.exit then os.exit(1) end
  error("失敗あり")
end
