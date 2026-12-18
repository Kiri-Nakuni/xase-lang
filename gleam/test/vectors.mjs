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


// Gleam 実装のテスト。JavaScript に出力したものを、C の参照実装の結果(tests/vectors.txt か build/test --vectors の出力)と照合する。
// 入力の形式は c/tests/test.c を参照。gleam build --target javascript の後に、gleam/ で実行する。
import { createInterface } from "node:readline";
import * as xase from "../build/dev/javascript/xase/xase.mjs";
import { Some, None } from "../build/dev/javascript/gleam_stdlib/gleam/option.mjs";
import { Ok, toList } from "../build/dev/javascript/prelude.mjs";

// 並びは c/xase.h の番号に合わせる
const EVENTS = [
  "Text", "Break", "Var", "EmBegin", "EmEnd", "StrongBegin", "StrongEnd", "TcyBegin", "TcyEnd",
  "RangeBegin", "RangeEnd", "RubyBegin", "RubyReading", "RubyNext", "RubyEnd", "WarnRubyCount", "WarnValue"];
const ERRORS = [
  "", "", "", "Encoding", "FenceUnclosed", "FenceForm", "KeyError", "Escape", "Brace", "RubyEmpty", "Plain", "Tcy",
  "EmEmpty", "EmUnclosed", "EmCrossed", "EmNested", "RangeForm", "RangeUnclosed", "RangeUnopened",
  "RangeNested", "Reserved", "Page", "RangeLimit"];
const name = (v) => v.constructor.name;

let cases = 0;
let failures = 0;
function check(ok, what) {
  cases++;
  if (!ok && ++failures <= 10) console.log("失敗: " + what);
}

const unescape = (s) => s.replace(/\\(.)/g, (_, c) => ({ t: "\t", n: "\n", r: "\r" })[c] ?? c);
const escape = (s) => s.replace(/[\\\t\n\r]/g, (c) => ({ "\\": "\\\\", "\t": "\\t", "\n": "\\n", "\r": "\\r" })[c]);

function runPage(page, values) {
  const r = xase.parse_page(page, (n) => (values.has(n) ? new Some(values.get(n)) : new None()));
  if (!(r instanceof Ok)) return [`R\t${ERRORS.indexOf(name(r[0].code))}\t${r[0].offset}`];
  const got = r[0].toArray().map((e) => `E\t${EVENTS.indexOf(name(e.kind))}\t${e.offset}\t${escape(e.text)}`);
  return [...got, "R\t0\t0"];
}

function runSource(source, want) {
  const r = xase.load(source);
  if (r instanceof Ok) {
    const got = [];
    for (const b of xase.blocks(r[0]).toArray()) {
      got.push(`B\t${b.line}\t${b.key}\t${escape(b.body)}`);
      for (const page of xase.split_pages(b.body).toArray()) got.push("G\t" + escape(page));
    }
    return [...got, "R\t1\t0"];
  }
  const e = r[0];
  if (name(e.code) === "DuplicateKey") {
    // 重複は、C では中核でなく CLI が調べる
    const keys = want.filter((l) => l[0] === "B").map((l) => l.split("\t"));
    const at = keys.findIndex((k) => k[1] === String(e.line));
    check(at > 0 && keys.slice(0, at).some((k) => k[2] === keys[at][2]), "重複ではない: " + escape(source));
    return want;
  }
  // 誤りがあれば何も返さないので、途中のブロックは比べない
  want.splice(0, want.length - 1);
  return [`R\t${ERRORS.indexOf(name(e.code))}\t${e.line}`];
}

async function vectors() {
  const values = new Map();
  let want = [];
  let head = null;
  let n = 0;
  for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
    const f = line.split("\t");
    if (f[0] === "V") {
      const v = unescape(f[3]);
      values.set(f[1], f[2] === "literal" ? new xase.Literal(v) : new xase.Markup(v));
    } else if (f[0] === "P" || f[0] === "S") {
      head = line;
      want = [];
    } else {
      want.push(line);
      if (f[0] !== "R" || head === null) continue;
      const text = unescape(head.slice(2));
      const got = head[0] === "P" ? runPage(text, values) : runSource(text, want);
      check(got.join("\n") === want.join("\n"), `${head}\n  ${want.join("\n  ")}\n と違う\n  ${got.join("\n  ")}`);
      if (head[0] === "P") values.clear();
      head = null;
      n++;
    }
  }
  check(head === null, "入力が途中で終わった");
  return n;
}

function api() {
  const source = "\uFEFFメモ\n```xase  main \t E1\r\nあ\r\n\r\nい\r\n```\n```xase a\n```\n";
  for (const r of [xase.load(source), xase.load_bits(toBits(source))]) {
    const s = r[0];
    const get = (k) => { const g = xase.get(s, k); return g instanceof Ok ? g[0] : undefined; };
    check(get("main E1") === "あ\r\n\r\nい", "get");
    check(get(" main   E1 ") === "あ\r\n\r\nい", "空白の数");
    check(get("a") === "" && xase.split_pages("").toArray().join("|") === "", "空のブロック");
    check(get("main") === undefined && get("") === undefined, "ないキー");
    const blocks = xase.blocks(s).toArray();
    check(blocks.length === 2 && blocks[0].key === "main E1" && blocks[0].line === 2, "blocks");
  }
  const bad = (code, line, r) =>
    check(!(r instanceof Ok) && name(r[0].code) === code && r[0].line === line, `${code} でなく ${JSON.stringify(r)}`);
  bad("DuplicateKey", 3, xase.load("```xase a b\n```\n```xase a  b\n```\n"));
  bad("Encoding", 2, xase.load_bits(bytes([0x61, 0x0a, 0xff])));
  bad("Encoding", 2, xase.load_bits(bytes([0x61, 0x0a, 0x62, 0xe6, 0xbc])));
  bad("Encoding", 1, xase.load("a\0"));
  const r = xase.parse_page("a*b", () => new None());
  check(!(r instanceof Ok) && name(r[0].code) === "EmUnclosed" && r[0].offset === 1, "誤りの位置");
  check(xase.max_ranges === 16, "max_ranges");
}

import { BitArray } from "../build/dev/javascript/prelude.mjs";
function bytes(list) {
  return new BitArray(new Uint8Array(list));
}
function toBits(s) {
  return bytes([...new TextEncoder().encode(s)]);
}

// 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。
function long() {
  for (const unit of ["\\s{a}x\\e{a}", "[a", "[a]x", "<a ", "[a\na", "[a[b]: ", "{<a|[}", "*a*b"]) {
    const t = performance.now();
    check(xase.parse_page(unit.repeat(100000), () => new None()) instanceof Ok, unit);
    check(performance.now() - t < 5000, unit + " が遅い " + Math.round(performance.now() - t) + "ms");
  }
}

api();
long();
const n = await vectors();
check(n > 100, "照合する入力が少ない");
console.log(`gleam (javascript): C と照合 ${n} 件、検査 ${cases} 件、失敗 ${failures} 件`);
process.exitCode = failures === 0 ? 0 : 1;
