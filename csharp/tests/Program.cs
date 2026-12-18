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

// C# 実装のテスト。C の参照実装の結果(tests/vectors.txt か build/test --vectors の出力)を標準入力から読み、照合する。
// 入力の形式は c/tests/test.c を参照。
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using Xase;

static class Program
{
    static int cases, failures;

    static void Check(bool ok, string what)
    {
        cases++;
        if (ok) return;
        if (++failures <= 10) Console.WriteLine("失敗: " + what);
    }

    static string Unescape(string s)
    {
        if (s.IndexOf('\\') < 0) return s;
        var r = new StringBuilder();
        for (int i = 0; i < s.Length; i++)
        {
            if (s[i] != '\\') { r.Append(s[i]); continue; }
            char c = s[++i];
            r.Append(c == 't' ? '\t' : c == 'n' ? '\n' : c == 'r' ? '\r' : c);
        }
        return r.ToString();
    }

    static string Escape(string s) =>
        s.Replace("\\", "\\\\").Replace("\t", "\\t").Replace("\n", "\\n").Replace("\r", "\\r");

    // UTF-16 の位置を UTF-8 の位置に直す
    static int Bytes(string s, int offset) => Encoding.UTF8.GetByteCount(s.Substring(0, offset));

    static List<string> RunPage(string page, Dictionary<string, XaseValue> values)
    {
        var got = new List<string>();
        var events = new List<XaseEvent>();
        XaseLookup look = name => values.TryGetValue(name, out XaseValue v) ? v : XaseValue.Undefined;
        XaseError e = XaseText.TryParsePage(page, look, events, out int offset);
        foreach (XaseEvent ev in events)
            got.Add("E\t" + (int)ev.Type + "\t" + Bytes(page, ev.Offset) + "\t" + Escape(ev.Text));
        got.Add("R\t" + (int)e + "\t" + Bytes(page, offset));
        return got;
    }

    static List<string> RunSource(string source, List<string> want)
    {
        var got = new List<string>();
        try
        {
            foreach (XaseBlock b in XaseScenario.Load(source).Blocks)
            {
                got.Add("B\t" + b.Line + "\t" + b.Key + "\t" + Escape(b.Body));
                foreach (string page in XaseText.SplitPages(b.Body)) got.Add("G\t" + Escape(page));
            }
            got.Add("R\t1\t0");
        }
        catch (XaseException e) when (e.Error == XaseError.DuplicateKey)
        {
            // 重複は、C では中核でなく CLI が調べる
            var keys = want.Where(l => l[0] == 'B').Select(l => l.Split('\t')).ToList();
            var at = keys.FindIndex(k => k[1] == e.Line.ToString());
            Check(at > 0 && keys.Take(at).Any(k => k[2] == keys[at][2]), "重複ではない: " + Escape(source));
            return want;
        }
        catch (XaseException e)
        {
            // Load は誤りがあれば何も返さないので、途中のブロックは比べない
            want.RemoveRange(0, want.Count - 1);
            got.Add("R\t" + (int)e.Error + "\t" + e.Line);
        }
        return got;
    }

    static int Vectors(TextReader input)
    {
        var values = new Dictionary<string, XaseValue>();
        var want = new List<string>();
        string head = null, line;
        int n = 0;
        while ((line = input.ReadLine()) != null)
        {
            string[] f = line.Split('\t');
            switch (f[0])
            {
                case "V":
                    values[f[1]] = f[2] == "literal" ? XaseValue.Literal(Unescape(f[3])) : XaseValue.Markup(Unescape(f[3]));
                    break;
                case "P":
                case "S":
                    head = line;
                    want.Clear();
                    break;
                default:
                    want.Add(line);
                    if (f[0] != "R") break;
                    string text = Unescape(head.Substring(2));
                    List<string> got = head[0] == 'P' ? RunPage(text, values) : RunSource(text, want);
                    Check(got.SequenceEqual(want), head + "\n  " + string.Join("\n  ", want) + "\n と違う\n  " + string.Join("\n  ", got));
                    if (head[0] == 'P') values.Clear();
                    head = null;
                    n++;
                    break;
            }
        }
        Check(head == null, "入力が途中で終わった");
        return n;
    }

    static void Throws(XaseError error, int line, int offset, Action run)
    {
        try
        {
            run();
            Check(false, error + " が起きない");
        }
        catch (XaseException e)
        {
            Check(e.Error == error && e.Line == line && e.Offset == offset, error + " でなく " + e.Message);
        }
    }

    static void Api()
    {
        const string source = "\uFEFFメモ\n```xase  main \t E1\r\nあ\r\n\r\nい\r\n```\n```xase a\n```\n";
        foreach (XaseScenario s in new[] { XaseScenario.Load(source), XaseScenario.Load(Encoding.UTF8.GetBytes(source)) })
        {
            Check(s.TryGet("main E1", out string body) && body == "あ\r\n\r\nい", "TryGet");
            Check(s.TryGet(" main   E1 ", out body) && body == "あ\r\n\r\nい", "空白の数");
            Check(s.TryGet("a", out body) && body == "" && XaseText.SplitPages(body).SequenceEqual(new[] { "" }), "空のブロック");
            Check(!s.TryGet("main", out body) && body == null, "ないキー");
            Check(!s.TryGet("", out body), "空のキー");
            Check(s.Blocks.Count == 2 && s.Blocks[0].Key == "main E1" && s.Blocks[0].Line == 2, "Blocks");
        }
        Throws(XaseError.DuplicateKey, 3, -1, () => XaseScenario.Load("```xase a b\n```\n```xase a  b\n```\n"));
        Throws(XaseError.Encoding, 2, -1, () => XaseScenario.Load(new byte[] { 0x61, 0x0A, 0xFF }));
        Throws(XaseError.Encoding, 2, -1, () => XaseScenario.Load(new byte[] { 0x61, 0x0A, 0x62, 0xE6, 0xBC }));
        Throws(XaseError.Encoding, 2, -1, () => XaseScenario.Load("a\n\uD842"));
        Throws(XaseError.Encoding, 1, -1, () => XaseScenario.Load("a\0"));
        Throws(XaseError.EmUnclosed, 0, 1, () => XaseText.ParsePage("a*b"));
        Check(XaseText.ParsePage("{u}").Single().Type == XaseEventType.Var, "lookup なし");
        Check(XaseText.ParsePage("a{x}b", _ => XaseValue.Markup(null)).Single().Text == "ab", "null の値は空");
        Check(XaseText.TryParsePage("*a", null, null, out int at) == XaseError.EmUnclosed && at == 0, "検査だけ");
        var events = new List<XaseEvent>(XaseText.ParsePage("x"));
        Check(XaseText.TryParsePage("a}", null, events, out at) == XaseError.Brace && at == 1 && events.Count == 1, "誤りなら加えない");
        Check(XaseText.TryParsePage("y", null, events, out at) == XaseError.None && events.Count == 2, "末尾に加える");
        // 片方だけのサロゲートが値に来ても止まらない
        Check(XaseText.ParsePage("{{x}|a|b}", _ => XaseValue.Literal("\uD842\uD842")).Count > 0, "不正な値");
    }

    // 同じ並びをくり返した長いページ。後ろを読み直す実装だと、時間が2乗に伸びる。
    static void Long()
    {
        foreach (string unit in new[] { "\\s{a}x\\e{a}", "[a", "[a]x", "<a ", "[a\na", "[a[b]: ", "{<a|[}", "*a*b" })
        {
            string page = string.Concat(Enumerable.Repeat(unit, 100000));
            var t = Stopwatch.StartNew();
            Check(XaseText.ParsePage(page).Count > 0, unit);
            Check(t.ElapsedMilliseconds < 5000, unit + " が遅い");
        }
    }

    static int Main()
    {
        Api();
        Long();
        using (var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false, true)))
        {
            int n = Vectors(input);
            Check(n > 100, "照合する入力が少ない");
            Console.WriteLine("csharp: C と照合 " + n + " 件、検査 " + cases + " 件、失敗 " + failures + " 件");
        }
        return failures == 0 ? 0 : 1;
    }
}
