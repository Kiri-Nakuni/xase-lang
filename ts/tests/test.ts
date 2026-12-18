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

// TypeScript 実装のテスト。C の参照実装の結果(tests/vectors.txt か build/test --vectors の出力)を標準入力から読み、照合する。
// 入力の形式は c/tests/test.c を参照。
import { createInterface } from "node:readline";
import { MAX_RANGES, Scenario, XaseError, parsePage, splitPages, tryParsePage } from "../xase.ts";
import type { Value, XaseEventType } from "../xase.ts";

// 並びは c/xase.h の番号に合わせる
const EVENTS: XaseEventType[] = [
  "text", "break", "var", "em-begin", "em-end", "strong-begin", "strong-end", "tcy-begin", "tcy-end",
  "range-begin", "range-end", "ruby-begin", "ruby-reading", "ruby-next", "ruby-end", "warn-ruby-count", "warn-value"];
const ERRORS = [
  "", "", "", "encoding", "fence-unclosed", "fence-form", "key", "escape", "brace", "ruby-empty", "plain", "tcy",
  "em-empty", "em-unclosed", "em-crossed", "em-nested", "range-form", "range-unclosed", "range-unopened",
  "range-nested", "reserved", "page", "range-limit"];

let cases = 0;
let failures = 0;

function check(ok: boolean, what: string): void {
  cases++;
  if (!ok && ++failures <= 10) console.log("失敗: " + what);
}

const unescape = (s: string): string =>
  s.replace(/\\(.)/g, (_, c: string) => ({ t: "\t", n: "\n", r: "\r" })[c] ?? c);
const escape = (s: string): string =>
  s.replace(/[\\\t\n\r]/g, (c) => ({ "\\": "\\\\", "\t": "\\t", "\n": "\\n", "\r": "\\r" })[c]!);

// UTF-16 の位置を UTF-8 の位置に直す
const bytes = (s: string, offset: number): number => Buffer.byteLength(s.slice(0, offset));

function runPage(page: string, values: Map<string, Value>): string[] {
  const r = tryParsePage(page, (name) => values.get(name));
  if (!r.ok) return [`R\t${ERRORS.indexOf(r.error)}\t${bytes(page, r.offset)}`];
  return [...r.events.map((e) => `E\t${EVENTS.indexOf(e.type)}\t${bytes(page, e.offset)}\t${escape(e.text)}`), "R\t0\t0"];
}

function runSource(source: string, want: string[]): string[] {
  try {
    const got: string[] = [];
    for (const b of new Scenario(source).blocks) {
      got.push(`B\t${b.line}\t${b.key}\t${escape(b.body)}`);
      for (const page of splitPages(b.body)) got.push("G\t" + escape(page));
    }
    return [...got, "R\t1\t0"];
  } catch (e) {
    if (!(e instanceof XaseError)) throw e;
    if (e.code === "duplicate-key") {
      // 重複は、C では中核でなく CLI が調べる
      const keys = want.filter((l) => l[0] === "B").map((l) => l.split("\t"));
      const at = keys.findIndex((k) => k[1] === String(e.line));
      check(at > 0 && keys.slice(0, at).some((k) => k[2] === keys[at][2]), "重複ではない: " + escape(source));
      return want;
    }
    // 誤りがあれば何も返さないので、途中のブロックは比べない
    want.splice(0, want.length - 1);
    return [`R\t${ERRORS.indexOf(e.code)}\t${e.line}`];
  }
}

async function vectors(): Promise<number> {
  const values = new Map<string, Value>();
  let want: string[] = [];
  let head: string | null = null;
  let n = 0;
  for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
    const f = line.split("\t");
    if (f[0] === "V") {
      const v = unescape(f[3]);
      values.set(f[1], f[2] === "literal" ? { literal: v } : { markup: v });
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

function throws(code: string, line: number, offset: number, run: () => unknown): void {
  try {
    run();
    check(false, code + " が起きない");
  } catch (e) {
    check(e instanceof XaseError && e.code === code && e.line === line && e.offset === offset, `${code} でなく ${e}`);
  }
}

function api(): void {
  const source = "﻿メモ\n```xase  main \t E1\r\nあ\r\n\r\nい\r\n```\n```xase a\n```\n";
  for (const s of [new Scenario(source), new Scenario(new TextEncoder().encode(source))]) {
    check(s.get("main E1") === "あ\r\n\r\nい", "get");
    check(s.get(" main   E1 ") === "あ\r\n\r\nい", "空白の数");
    check(s.get("a") === "" && splitPages("").join("|") === "" && splitPages("").length === 1, "空のブロック");
    check(s.get("main") === undefined && s.get("") === undefined, "ないキー");
    check(s.blocks.length === 2 && s.blocks[0].key === "main E1" && s.blocks[0].line === 2, "blocks");
  }
  throws("duplicate-key", 3, -1, () => new Scenario("```xase a b\n```\n```xase a  b\n```\n"));
  throws("encoding", 2, -1, () => new Scenario(new Uint8Array([0x61, 0x0a, 0xff])));
  throws("encoding", 2, -1, () => new Scenario(new Uint8Array([0x61, 0x0a, 0x62, 0xe6, 0xbc])));
  throws("encoding", 2, -1, () => new Scenario("a\n\uD842"));
  throws("encoding", 1, -1, () => new Scenario("a\0"));
  throws("em-unclosed", 0, 1, () => parsePage("a*b"));
  check(parsePage("{u}")[0].type === "var", "lookup なし");
  check(parsePage("{constructor}", (n) => new Map<string, Value>().get(n))[0].type === "var", "constructor");
  // 片方だけのサロゲートが値に来ても止まらない
  check(parsePage("{{x}|a|b}", () => ({ literal: "\uD842\uD842" })).length > 0, "不正な値");
  // 値を返す関数の例外は、そのまま呼び出し側に届く
  try {
    parsePage("{x}", () => { throw new RangeError("x"); });
    check(false, "例外が消えた");
  } catch (e) {
    check(e instanceof RangeError, "例外が変わった");
  }
  check(MAX_RANGES === 16, "MAX_RANGES");
}

// 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。
function long(): void {
  for (const unit of ["\\s{a}x\\e{a}", "[a", "[a]x", "<a ", "[a\na", "[a[b]: ", "{<a|[}", "*a*b"]) {
    const t = performance.now();
    check(parsePage(unit.repeat(100000)).length > 0, unit);
    check(performance.now() - t < 5000, unit + " が遅い");
  }
}

api();
long();
const n = await vectors();
check(n > 100, "照合する入力が少ない");
console.log(`ts: C と照合 ${n} 件、検査 ${cases} 件、失敗 ${failures} 件`);
process.exitCode = failures === 0 ? 0 : 1;
