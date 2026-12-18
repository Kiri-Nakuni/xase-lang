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


package io.github.kirinakuni.xase;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Java 実装のテスト。C の参照実装の結果(tests/vectors.txt か build/test --vectors の出力)を標準入力から読み、照合する。
 * 入力の形式は c/tests/test.c を参照。
 */
public final class XaseTest {
    // 並びは c/xase.h の番号に合わせる
    private static final List<String> ERRORS = Arrays.asList(
            "", "", "", "ENCODING", "FENCE_UNCLOSED", "FENCE_FORM", "KEY", "ESCAPE", "BRACE", "RUBY_EMPTY",
            "PLAIN", "TCY", "EM_EMPTY", "EM_UNCLOSED", "EM_CROSSED", "EM_NESTED", "RANGE_FORM", "RANGE_UNCLOSED",
            "RANGE_UNOPENED", "RANGE_NESTED", "RESERVED", "PAGE", "RANGE_LIMIT");

    private static int cases, failures;

    private static void check(boolean ok, String what) {
        cases++;
        if (!ok && ++failures <= 10) System.out.println("失敗: " + what);
    }

    private static String unescape(String s) {
        if (s.indexOf('\\') < 0) return s;
        StringBuilder r = new StringBuilder();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c != '\\') {
                r.append(c);
                continue;
            }
            c = s.charAt(++i);
            r.append(c == 't' ? '\t' : c == 'n' ? '\n' : c == 'r' ? '\r' : c);
        }
        return r.toString();
    }

    private static String escape(String s) {
        return s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r");
    }

    // UTF-16 の位置を UTF-8 の位置に直す
    private static int bytes(String s, int offset) {
        return s.substring(0, offset).getBytes(StandardCharsets.UTF_8).length;
    }

    private static List<String> runPage(String page, Map<String, Xase.Value> values) {
        List<String> got = new ArrayList<>();
        try {
            for (Xase.Event e : Xase.parsePage(page, values::get))
                got.add("E\t" + e.type().ordinal() + "\t" + bytes(page, e.offset()) + "\t" + escape(e.text()));
            got.add("R\t0\t0");
        } catch (Xase.XaseException e) {
            got.add("R\t" + ERRORS.indexOf(e.code().name()) + "\t" + bytes(page, e.offset()));
        }
        return got;
    }

    private static List<String> runSource(String source, List<String> want) {
        List<String> got = new ArrayList<>();
        try {
            for (Xase.Block b : Xase.Scenario.load(source).blocks()) {
                got.add("B\t" + b.line() + "\t" + b.key() + "\t" + escape(b.body()));
                for (String page : Xase.splitPages(b.body())) got.add("G\t" + escape(page));
            }
            got.add("R\t1\t0");
        } catch (Xase.XaseException e) {
            if (e.code() == Xase.ErrorCode.DUPLICATE_KEY) {
                // 重複は、C では中核でなく CLI が調べる
                List<String> seen = new ArrayList<>();
                boolean ok = false;
                for (String l : want) {
                    String[] f = l.split("\t", -1);
                    if (!f[0].equals("B")) continue;
                    if (f[1].equals(String.valueOf(e.line())) && seen.contains(f[2])) ok = true;
                    seen.add(f[2]);
                }
                check(ok, "重複ではない: " + escape(source));
                return want;
            }
            // 誤りがあれば何も返さないので、途中のブロックは比べない
            want.subList(0, want.size() - 1).clear();
            got.add("R\t" + ERRORS.indexOf(e.code().name()) + "\t" + e.line());
        }
        return got;
    }

    private static int vectors(BufferedReader input) throws IOException {
        Map<String, Xase.Value> values = new HashMap<>();
        List<String> want = new ArrayList<>();
        String head = null, line;
        int n = 0;
        while ((line = input.readLine()) != null) {
            String[] f = line.split("\t", -1);
            switch (f[0]) {
                case "V":
                    String v = unescape(f[3]);
                    values.put(f[1], f[2].equals("literal") ? Xase.Value.literal(v) : Xase.Value.markup(v));
                    break;
                case "P":
                case "S":
                    head = line;
                    want = new ArrayList<>();
                    break;
                default:
                    want.add(line);
                    if (!f[0].equals("R") || head == null) break;
                    String text = unescape(head.substring(2));
                    List<String> got = head.charAt(0) == 'P' ? runPage(text, values) : runSource(text, want);
                    check(got.equals(want), head + "\n  " + String.join("\n  ", want) + "\n と違う\n  " + String.join("\n  ", got));
                    if (head.charAt(0) == 'P') values.clear();
                    head = null;
                    n++;
            }
        }
        check(head == null, "入力が途中で終わった");
        return n;
    }

    private static void throwsError(Xase.ErrorCode code, int line, int offset, Runnable run) {
        try {
            run.run();
            check(false, code + " が起きない");
        } catch (Xase.XaseException e) {
            check(e.code() == code && e.line() == line && e.offset() == offset, code + " でなく " + e.getMessage());
        }
    }

    private static void api() {
        String source = "\uFEFFメモ\n```xase  main \t E1\r\nあ\r\n\r\nい\r\n```\n```xase a\n```\n";
        for (Xase.Scenario s : Arrays.asList(Xase.Scenario.load(source),
                Xase.Scenario.load(source.getBytes(StandardCharsets.UTF_8)))) {
            check("あ\r\n\r\nい".equals(s.get("main E1")), "get");
            check("あ\r\n\r\nい".equals(s.get(" main   E1 ")), "空白の数");
            check("".equals(s.get("a")) && Xase.splitPages("").equals(Arrays.asList("")), "空のブロック");
            check(s.get("main") == null && s.get("") == null, "ないキー");
            check(s.blocks().size() == 2 && s.blocks().get(0).key().equals("main E1") && s.blocks().get(0).line() == 2, "blocks");
        }
        throwsError(Xase.ErrorCode.DUPLICATE_KEY, 3, -1, () -> Xase.Scenario.load("```xase a b\n```\n```xase a  b\n```\n"));
        throwsError(Xase.ErrorCode.ENCODING, 2, -1, () -> Xase.Scenario.load(new byte[] {0x61, 0x0A, (byte) 0xFF}));
        throwsError(Xase.ErrorCode.ENCODING, 2, -1, () -> Xase.Scenario.load(new byte[] {0x61, 0x0A, 0x62, (byte) 0xE6, (byte) 0xBC}));
        throwsError(Xase.ErrorCode.ENCODING, 2, -1, () -> Xase.Scenario.load("a\n\uD842"));
        throwsError(Xase.ErrorCode.ENCODING, 1, -1, () -> Xase.Scenario.load("a\0"));
        throwsError(Xase.ErrorCode.EM_UNCLOSED, 0, 1, () -> Xase.parsePage("a*b"));
        check(Xase.parsePage("{u}").get(0).type() == Xase.EventType.VAR, "lookup なし");
        check(Xase.parsePage("a{x}b", name -> Xase.Value.markup(null)).get(0).text().equals("ab"), "null の値は空");
        check(!Xase.parsePage("{{x}|a|b}", name -> Xase.Value.literal("\uD842\uD842")).isEmpty(), "不正な値");
        try {
            Xase.parsePage("{x}", name -> {
                throw new IllegalStateException("x");
            });
            check(false, "例外が消えた");
        } catch (IllegalStateException e) {
            check(true, "");
        }
        check(Xase.MAX_RANGES == 16, "MAX_RANGES");
    }

    // 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。
    private static void longPages() {
        for (String unit : new String[] {"\\s{a}x\\e{a}", "[a", "[a]x", "<a ", "[a\na", "[a[b]: ", "{<a|[}", "*a*b"}) {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 100000; i++) sb.append(unit);
            long t = System.nanoTime();
            check(!Xase.parsePage(sb.toString()).isEmpty(), unit);
            check(System.nanoTime() - t < 5_000_000_000L, unit + " が遅い");
        }
    }

    public static void main(String[] args) throws IOException {
        api();
        longPages();
        int n = vectors(new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8)));
        check(n > 100, "照合する入力が少ない");
        System.out.println("java: C と照合 " + n + " 件、検査 " + cases + " 件、失敗 " + failures + " 件");
        System.exit(failures == 0 ? 0 : 1);
    }
}
