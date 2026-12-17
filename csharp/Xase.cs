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

// Xase の C# 実装。このファイルだけをプロジェクトに入れれば使える。
// 規則は docs/spec.md、書き方は C の参照実装(c/xase.c)に合わせてある。
using System;
using System.Collections.Generic;
using System.Text;

namespace Xase
{
    /// <summary>誤りの種類。DuplicateKey 以外の番号は C の xase_status と同じ。</summary>
    public enum XaseError
    {
        None = 0,

        /// <summary>UTF-8(文字列なら UTF-16)として不正、または NUL を含む</summary>
        Encoding = 3,
        /// <summary>コードブロックの閉じ忘れ(メモの中も含む)</summary>
        FenceUnclosed,
        /// <summary>xase ブロックが字下げされている、または ~~~</summary>
        FenceForm,
        /// <summary>キーがない、または使えない文字がある</summary>
        Key,

        /// <summary>使えないエスケープ</summary>
        Escape,
        /// <summary>{ } が変数にもルビにもならない</summary>
        Brace,
        /// <summary>ルビの親文字が空</summary>
        RubyEmpty,
        /// <summary>ルビか縦中横の中に、文字と変数以外がある</summary>
        Plain,
        /// <summary>縦中横が空、または閉じ忘れ</summary>
        Tcy,
        /// <summary>強調の中が空</summary>
        EmEmpty,
        /// <summary>強調の閉じ忘れ</summary>
        EmUnclosed,
        /// <summary>強調どうしの交差</summary>
        EmCrossed,
        /// <summary>同じ種類の強調の入れ子</summary>
        EmNested,
        /// <summary>\s{name} \e{name} の書き方</summary>
        RangeForm,
        /// <summary>範囲に終了がない</summary>
        RangeUnclosed,
        /// <summary>範囲に開始がない</summary>
        RangeUnopened,
        /// <summary>同じ名前の範囲の重なり</summary>
        RangeNested,
        /// <summary>予約された Markdown 記法</summary>
        Reserved,
        /// <summary>ページの中に空行がある</summary>
        Page,
        /// <summary>同時に開いた範囲が16個を超えた</summary>
        RangeLimit,

        /// <summary>同じキーのブロックが2つある</summary>
        DuplicateKey = 100,
    }

    public sealed class XaseException : Exception
    {
        public XaseError Error { get; }

        /// <summary>原稿の誤りなら行番号(1 から)。本文の誤りなら 0。</summary>
        public int Line { get; }

        /// <summary>本文の誤りなら、ページ先頭からの位置(UTF-16)。原稿の誤りなら -1。</summary>
        public int Offset { get; }

        internal XaseException(XaseError error, int line, int offset)
            : base("Xase: " + error + (line > 0 ? " (line " + line + ")" : " (offset " + offset + ")"))
        {
            Error = error;
            Line = line;
            Offset = offset;
        }
    }

    public readonly struct XaseBlock
    {
        /// <summary>キー。語の間は半角空白1個にそろえてある。</summary>
        public readonly string Key;

        /// <summary>本文。最後の改行は含まない。</summary>
        public readonly string Body;

        /// <summary>開始行の行番号。1 から数える。</summary>
        public readonly int Line;

        internal XaseBlock(string key, string body, int line)
        {
            Key = key;
            Body = body;
            Line = line;
        }
    }

    /// <summary>読み込んだ原稿。tangle の出力を渡す。読み込んだ後は変わらない。</summary>
    public sealed class XaseScenario
    {
        private readonly Dictionary<string, int> index = new Dictionary<string, int>(StringComparer.Ordinal);
        private readonly List<XaseBlock> blocks = new List<XaseBlock>();

        private XaseScenario() { }

        /// <summary>原稿を読み込む。誤りがあれば XaseException を投げる。</summary>
        public static XaseScenario Load(string source)
        {
            if (source == null) throw new ArgumentNullException(nameof(source));
            CheckEncoding(source);
            var r = new XaseScenario();
            new Scanner(source).Run(r.blocks);
            for (int i = 0; i < r.blocks.Count; i++)
            {
                XaseBlock b = r.blocks[i];
                if (r.index.ContainsKey(b.Key)) throw new XaseException(XaseError.DuplicateKey, b.Line, -1);
                r.index.Add(b.Key, i);
            }
            return r;
        }

        /// <summary>UTF-8 の原稿を読み込む。誤りがあれば XaseException を投げる。</summary>
        public static XaseScenario Load(byte[] utf8)
        {
            if (utf8 == null) throw new ArgumentNullException(nameof(utf8));
            string s;
            try
            {
                s = new UTF8Encoding(false, true).GetString(utf8);
            }
            catch (DecoderFallbackException e)
            {
                int line = 1;
                for (int i = 0; i < e.Index && i < utf8.Length; i++)
                    if (utf8[i] == '\n') line++;
                throw new XaseException(XaseError.Encoding, line, -1);
            }
            return Load(s);
        }

        /// <summary>すべてのブロック。書かれた順。</summary>
        public IReadOnlyList<XaseBlock> Blocks => blocks;

        /// <summary>キーの本文を返す。なければ false。キーの空白の数は問わない。</summary>
        public bool TryGet(string key, out string body)
        {
            if (key == null) throw new ArgumentNullException(nameof(key));
            int i;
            if (!index.TryGetValue(key, out i) && !index.TryGetValue(Scanner.NormalizeKey(key), out i))
            {
                body = null;
                return false;
            }
            body = blocks[i].Body;
            return true;
        }

        private static void CheckEncoding(string s)
        {
            int line = 1;
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (c == '\n') line++;
                if (c != 0 && !char.IsSurrogate(c)) continue;
                if (c != 0 && char.IsHighSurrogate(c) && i + 1 < s.Length && char.IsLowSurrogate(s[i + 1])) i++;
                else throw new XaseException(XaseError.Encoding, line, -1);
            }
        }
    }

    /// <summary>変数の値。何も入れなければ「値がない」になる。</summary>
    public readonly struct XaseValue
    {
        internal enum ValueKind { Undefined, Markup, Literal }

        internal readonly ValueKind Kind;
        internal readonly string Text;

        private XaseValue(ValueKind kind, string text)
        {
            Kind = kind;
            Text = text ?? "";
        }

        /// <summary>値がない。{name} と表示する。</summary>
        public static XaseValue Undefined => default(XaseValue);

        /// <summary>記法として読む値。</summary>
        public static XaseValue Markup(string text) => new XaseValue(ValueKind.Markup, text);

        /// <summary>文字どおりに表示する値。プレイヤーの入力にはこれを使う。</summary>
        public static XaseValue Literal(string text) => new XaseValue(ValueKind.Literal, text);
    }

    /// <summary>
    /// 変数の値を返す。1ページの解析中に何度も呼ばれるので、同じ名前には同じ値を返すこと。
    /// </summary>
    public delegate XaseValue XaseLookup(string name);

    public enum XaseEventType
    {
        /// <summary>Text: 文字。続けて2つ来ることはない</summary>
        Text,
        /// <summary>改行</summary>
        Break,
        /// <summary>Text: 値のない変数の名前</summary>
        Var,
        EmBegin,
        EmEnd,
        StrongBegin,
        StrongEnd,
        TcyBegin,
        TcyEnd,
        /// <summary>Text: 範囲の名前</summary>
        RangeBegin,
        /// <summary>Text: 範囲の名前</summary>
        RangeEnd,
        /// <summary>
        /// ルビは RubyBegin 親文字 RubyReading 読み (RubyNext 親文字 RubyReading 読み)* RubyEnd の順。
        /// 親文字と読みは Text と Var で来る。
        /// </summary>
        RubyBegin,
        RubyReading,
        RubyNext,
        RubyEnd,
        /// <summary>警告。読みの数が親文字数と合わず、グループルビにした</summary>
        WarnRubyCount,
        /// <summary>警告。Text: 閉じていない値を文字どおりにした変数の名前</summary>
        WarnValue,
    }

    public readonly struct XaseEvent
    {
        public readonly XaseEventType Type;

        /// <summary>文字や名前。なければ空文字列。</summary>
        public readonly string Text;

        /// <summary>ページ先頭からの位置(UTF-16)。値の中なら変数の位置。</summary>
        public readonly int Offset;

        internal XaseEvent(XaseEventType type, string text, int offset)
        {
            Type = type;
            Text = text;
            Offset = offset;
        }

        public override string ToString() => Text.Length == 0 ? Type.ToString() : Type + " \"" + Text + "\"";
    }

    public static class XaseText
    {
        /// <summary>この実装が従う仕様(docs/spec.md)の版</summary>
        public const string SpecVersion = "0.2.0";

        /// <summary>同時に開ける名前付き範囲の数</summary>
        public const int MaxRanges = 16;

        /// <summary>本文を空行で区切る。空の本文は空の1ページになる。</summary>
        public static List<string> SplitPages(string body)
        {
            if (body == null) throw new ArgumentNullException(nameof(body));
            var pages = new List<string>();
            int n = body.Length, pos = 0, begin = -1, last = 0;
            while (pos < n)
            {
                int next, e = Chars.LineEnd(body, n, pos, out next);
                if (Chars.IsBlank(body, pos, e))
                {
                    if (begin >= 0) pages.Add(body.Substring(begin, last - begin));
                    begin = -1;
                }
                else
                {
                    if (begin < 0) begin = pos;
                    last = e;
                }
                pos = next;
            }
            if (begin >= 0) pages.Add(body.Substring(begin, last - begin));
            if (pages.Count == 0) pages.Add("");
            return pages;
        }

        /// <summary>1ページを解析する。誤りがあれば XaseException を投げる。</summary>
        public static List<XaseEvent> ParsePage(string page, XaseLookup lookup = null)
        {
            var events = new List<XaseEvent>();
            int offset;
            XaseError e = TryParsePage(page, lookup, events, out offset);
            if (e != XaseError.None) throw new XaseException(e, 0, offset);
            return events;
        }

        /// <summary>
        /// 1ページを解析し、要素を events の末尾に加える。誤りがあれば何も加えずに誤りを返し、
        /// errorOffset に位置を入れる。events が null なら検査だけを行う。
        /// </summary>
        public static XaseError TryParsePage(string page, XaseLookup lookup, List<XaseEvent> events, out int errorOffset)
        {
            if (page == null) throw new ArgumentNullException(nameof(page));
            return new Parser(lookup, events).Run(page, out errorOffset);
        }
    }

    internal static class Chars
    {
        internal static bool IsWs(char c) => c == ' ' || c == '\t';

        internal static bool IsDigit(char c) => c >= '0' && c <= '9';

        internal static bool IsAlpha(char c) => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');

        internal static bool IsIdent(char c) => IsAlpha(c) || IsDigit(c) || c == '_' || c == '.' || c == '-';

        internal static bool IsPunct(char c) =>
            (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');

        /// <summary>直前の文字に付き、ルビの文字数に数えないもの。</summary>
        internal static bool IsExtender(int c) =>
            (c >= 0x0300 && c <= 0x036F) || (c >= 0x1AB0 && c <= 0x1AFF) ||
            (c >= 0x1DC0 && c <= 0x1DFF) || c == 0x200D ||
            (c >= 0x20D0 && c <= 0x20FF) || c == 0x3099 || c == 0x309A ||
            (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFE20 && c <= 0xFE2F) ||
            (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F) ||
            (c >= 0xE0100 && c <= 0xE01EF);

        /// <summary>pos から始まる行の、改行を除いた終わりを返し、next に次の行を入れる。</summary>
        internal static int LineEnd(string s, int n, int pos, out int next)
        {
            int e = pos;
            while (e < n && s[e] != '\n') e++;
            next = e < n ? e + 1 : e;
            if (e < n && e > pos && s[e - 1] == '\r') e--;
            return e;
        }

        internal static bool IsBlank(string s, int b, int e)
        {
            for (; b < e; b++)
                if (!IsWs(s[b])) return false;
            return true;
        }

        /// <summary>改行の文字数。改行でなければ 0。</summary>
        internal static int Newline(string s, int n, int i)
        {
            if (s[i] == '\n') return 1;
            if (s[i] == '\r' && i + 1 < n && s[i + 1] == '\n') return 2;
            return 0;
        }

        /// <summary>見出しの行なら true。</summary>
        internal static bool IsHeading(string s, int b, int e)
        {
            int i = b, k;
            while (i < e && s[i] == ' ') i++;
            if (i - b > 3) return false;
            for (k = i; k < e && s[k] == '#'; k++) { }
            return k - i >= 1 && k - i <= 6 && (k == e || IsWs(s[k]));
        }
    }

    /// <summary>原稿からブロックを取り出す。</summary>
    internal sealed class Scanner
    {
        private struct Fence
        {
            internal int Indent; // 行頭の空白の幅。タブは4と数える
            internal char Ch;
            internal int Count;
            internal int Info, End;
        }

        private readonly string s;

        internal Scanner(string source)
        {
            s = source;
        }

        internal void Run(List<XaseBlock> output)
        {
            int n = s.Length, pos = n > 0 && s[0] == '﻿' ? 1 : 0, line = 1;
            while (pos < n)
            {
                int next, e = Chars.LineEnd(s, n, pos, out next);
                Fence f;
                if (!ReadFence(pos, e, out f))
                {
                    pos = next;
                    line++;
                    continue;
                }
                bool xase = InfoIsXase(f);
                if (xase && (f.Indent > 0 || f.Ch != '`')) throw new XaseException(XaseError.FenceForm, line, -1);
                if (f.Indent > 3) // 字下げによるコードの一部
                {
                    pos = next;
                    line++;
                    continue;
                }

                // 終了行を探す
                int q = next, qline = line + 1, qnext;
                for (; ; q = qnext, qline++)
                {
                    if (q >= n) throw new XaseException(XaseError.FenceUnclosed, line, -1);
                    int qe = Chars.LineEnd(s, n, q, out qnext);
                    Fence c;
                    if (ReadFence(q, qe, out c) && Closes(c, f, xase)) break;
                }
                if (xase) output.Add(Block(f, next, q, line));
                pos = qnext;
                line = qline + 1;
            }
        }

        private XaseBlock Block(Fence f, int begin, int end, int line)
        {
            int k = f.Info + 4;
            while (k < f.End && Chars.IsWs(s[k])) k++;
            if (k == f.End) throw new XaseException(XaseError.Key, line, -1);
            for (int i = k; i < f.End; i++)
                if (!Chars.IsWs(s[i]) && !Chars.IsIdent(s[i])) throw new XaseException(XaseError.Key, line, -1);
            if (end > begin) end--;
            if (end > begin && s[end - 1] == '\r') end--;
            return new XaseBlock(NormalizeKey(s.Substring(k, f.End - k)), s.Substring(begin, end - begin), line);
        }

        internal static string NormalizeKey(string key) =>
            string.Join(" ", key.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries));

        private bool InfoIsXase(Fence f) =>
            f.End - f.Info >= 4 && string.CompareOrdinal(s, f.Info, "xase", 0, 4) == 0 &&
            (f.End - f.Info == 4 || Chars.IsWs(s[f.Info + 4]));

        /// <summary>[b, e) がコードブロックの区切りなら true。</summary>
        private bool ReadFence(int b, int e, out Fence f)
        {
            int i = b, k;
            f = default(Fence);
            for (; i < e && Chars.IsWs(s[i]); i++) f.Indent += s[i] == '\t' ? 4 : 1;
            if (i == e || (s[i] != '`' && s[i] != '~')) return false;
            f.Ch = s[i];
            for (k = i; k < e && s[k] == f.Ch; k++) { }
            f.Count = k - i;
            if (f.Count < 3) return false;
            while (k < e && Chars.IsWs(s[k])) k++;
            while (e > k && Chars.IsWs(s[e - 1])) e--;
            f.Info = k;
            f.End = e;
            // CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
            // 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
            if (f.Ch == '`' && !InfoIsXase(f))
                for (; k < e; k++)
                    if (s[k] == '`') return false;
            return true;
        }

        private static bool Closes(Fence f, Fence open, bool strict) =>
            f.Ch == open.Ch && f.Count >= open.Count && f.Info == f.End && f.Indent <= (strict ? 0 : 3);
    }

    /// <summary>1ページを解析する。1回目は検査だけ、2回目で要素を作る。</summary>
    internal sealed class Parser
    {
        private enum PlainContext { Ruby, Tcy }

        private enum ItemKind { End, Char, Var }

        /// <summary>原稿の1ページ、または記法として読む値ひとつ。</summary>
        private sealed class Frag
        {
            internal readonly string S;
            internal readonly int VarAt;     // 値なら変数の位置。ページなら -1
            internal readonly bool LineStart; // 先頭が行頭か
            internal readonly bool Em, Strong; // 外側で開いている強調

            // 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態
            internal int Done;   // ここより前の記号は調べ終えた
            internal int Depth;  // 閉じていない [ の数
            internal bool Label; // 直前の角括弧が、行頭で開いた [ か
            internal bool NoGt;  // Done より後ろに > がない

            internal Frag(string s, int varAt, bool lineStart, bool em, bool strong)
            {
                S = s;
                VarAt = varAt;
                LineStart = lineStart;
                Em = em;
                Strong = strong;
            }

            internal bool IsValue => VarAt >= 0;
        }

        /// <summary>変数の値に入りながら、ルビか縦中横の中を1文字ずつ取り出す。</summary>
        private struct PlainIter
        {
            internal string S;
            internal int I, End;
            internal PlainContext Context;
            internal bool Expand; // 変数の値を使うか
            internal bool InValue, Literal;
            internal string V;
            internal int Vi;
            internal bool Any, Joined; // 1文字でも読んだか、直前が ZWJ か

            // 取り出したもの
            internal string Src;
            internal int At, Len;
            internal bool Start; // ルビの文字数に数える文字か
        }

        private readonly XaseLookup lookup;
        private readonly List<XaseEvent> events;
        private readonly StringBuilder pend = new StringBuilder(); // まとめて知らせるために溜めた文字
        private int pendAt;
        private bool emitting;

        // 開いている範囲の名前。開いた順
        private readonly string[] rangeSrc = new string[XaseText.MaxRanges];
        private readonly int[] rangeAt = new int[XaseText.MaxRanges];
        private readonly int[] rangeLen = new int[XaseText.MaxRanges];
        private int ranges;

        internal Parser(XaseLookup lookup, List<XaseEvent> events)
        {
            this.lookup = lookup;
            this.events = events;
        }

        internal XaseError Run(string page, out int errorOffset)
        {
            var f = new Frag(page, -1, true, false, false);
            XaseError st = ParseFrag(f, out errorOffset);
            if (st != XaseError.None) return st;
            errorOffset = 0;
            if (events == null) return XaseError.None;
            emitting = true;
            int ignored;
            ParseFrag(f, out ignored);
            Flush();
            return XaseError.None;
        }

        // ---- 通知 ----

        private void Flush()
        {
            if (pend.Length == 0) return;
            events.Add(new XaseEvent(XaseEventType.Text, pend.ToString(), pendAt));
            pend.Length = 0;
        }

        private void Emit(XaseEventType type, int offset, string text = "")
        {
            if (!emitting) return;
            Flush();
            events.Add(new XaseEvent(type, text, offset));
        }

        private void EmitText(string s, int b, int n, int offset)
        {
            if (!emitting || n == 0) return;
            if (pend.Length == 0) pendAt = offset;
            pend.Append(s, b, n);
        }

        private void EmitLiteral(string v, int offset)
        {
            int i = 0, b = 0;
            while (i < v.Length)
            {
                int len = Chars.Newline(v, v.Length, i);
                if (len == 0)
                {
                    i++;
                    continue;
                }
                EmitText(v, b, i - b, offset);
                Emit(XaseEventType.Break, offset);
                i += len;
                b = i;
            }
            EmitText(v, b, v.Length - b, offset);
        }

        // ---- 記法の判定 ----

        private XaseValue GetValue(string name) => lookup == null ? XaseValue.Undefined : lookup(name);

        /// <summary>s[i] から識別子と } が続けば true。end は } の次。</summary>
        private static bool ReadName(string s, int n, int i, out int end)
        {
            int b = i;
            while (i < n && Chars.IsIdent(s[i])) i++;
            end = i + 1;
            return i > b && i < n && s[i] == '}';
        }

        /// <summary>行頭の予約記法なら true。</summary>
        private static bool ReservedLine(string s, int b)
        {
            int n = s.Length, next, e = Chars.LineEnd(s, n, b, out next), i = b, k, marks = 0;
            bool same = true, table = true, bar = false, dash = false;

            if (Chars.IsBlank(s, b, e)) return false;
            while (i < e && s[i] == ' ') i++;
            if (i - b > 3 || s[i] == '\t') return true;
            char c = s[i];
            if (c == '>' || c == '|') return true;
            if (Chars.IsHeading(s, b, e)) return true;
            if ((c == '-' || c == '+' || c == '*') && (i + 1 == e || Chars.IsWs(s[i + 1]))) return true;
            if (Chars.IsDigit(c))
            {
                for (k = i; k < e && Chars.IsDigit(s[k]); k++) { }
                if (k - i <= 9 && k < e && (s[k] == '.' || s[k] == ')') && (k + 1 == e || Chars.IsWs(s[k + 1])))
                    return true;
            }
            if (e - i >= 3 && c == '~' && s[i + 1] == '~' && s[i + 2] == '~') return true;

            while (e > i && Chars.IsWs(s[e - 1])) e--;
            for (k = i; k < e; k++)
            {
                if (s[k] == c) marks++;
                else if (!Chars.IsWs(s[k])) same = false;
                if (s[k] == '|') bar = true;
                else if (s[k] == '-') dash = true;
                else if (s[k] != ':' && !Chars.IsWs(s[k])) table = false;
            }
            if (same && marks == e - i && (c == '=' || c == '-')) return true;
            if (same && marks >= 3 && (c == '*' || c == '-')) return true;
            return table && bar && dash;
        }

        /// <summary>
        /// i で文中の予約記法だと分かれば true。リンクは ] で分かる。
        /// i は前から順に渡す。同じ場所を渡し直してもよい。
        /// </summary>
        private static bool ReservedInline(Frag f, int i)
        {
            string s = f.S;
            char c = s[i];
            if (c != '`' && c != '<' && c != '[' && c != ']') return false;
            if (i < f.Done) return false;
            f.Done = i + 1;
            char d = i + 1 < s.Length ? s[i + 1] : '\0';

            if (c == '`') return true;
            if (c == '<')
            {
                if (!Chars.IsAlpha(d) && d != '/' && d != '!' && d != '?' && d != '@') return false;
                if (!f.NoGt && s.IndexOf('>', i + 1) >= 0) return true;
                f.NoGt = true;
                return false;
            }
            if (c == '[')
            {
                if (d == '^') return true;
                int k = i;
                while (k > 0 && s[k - 1] == ' ') k--;
                f.Label = k == 0 || s[k - 1] == '\n';
                f.Depth++;
                return false;
            }
            if (f.Depth == 0) return false;
            if (d == '(' || d == '[' || (d == ':' && f.Label)) return true;
            f.Depth--;
            f.Label = false;
            return false;
        }

        /// <summary>開いている範囲のうち、同じ名前のものの番号。なければ ranges。</summary>
        private int FindRange(string s, int at, int len)
        {
            int k = 0;
            while (k < ranges && !(rangeLen[k] == len && string.CompareOrdinal(rangeSrc[k], rangeAt[k], s, at, len) == 0))
                k++;
            return k;
        }

        // ---- ルビと縦中横の中 ----

        /// <summary>
        /// 文字、エスケープ、変数だけを i から読み、区切りの位置を end に入れる。
        /// 区切りがなければ end は終わり。誤りなら end はその位置。
        /// </summary>
        private static XaseError ScanPlain(Frag f, int i, PlainContext context, out int end)
        {
            string s = f.S;
            int n = s.Length;
            while (i < n)
            {
                char c = s[i];
                if (context == PlainContext.Ruby ? c == '|' || c == '}' : c == '^') break;
                end = i;
                if (c == '\\')
                {
                    if (i + 1 < n && Chars.IsPunct(s[i + 1]))
                    {
                        i += 2;
                        continue;
                    }
                    return IsRangeMark(s, i) ? XaseError.Plain : XaseError.Escape;
                }
                if (c == '{')
                {
                    int k;
                    if (!ReadName(s, n, i + 1, out k)) return XaseError.Brace;
                    i = k;
                    continue;
                }
                if (c == '}') return XaseError.Brace;
                if (c == '*' || c == '^' || Chars.Newline(s, n, i) > 0) return XaseError.Plain;
                if (ReservedInline(f, i)) return XaseError.Reserved;
                i++;
            }
            end = i;
            return XaseError.None;
        }

        /// <summary>s[i] の \ から \s{ か \e{ が始まるか。</summary>
        private static bool IsRangeMark(string s, int i) =>
            i + 2 < s.Length && (s[i + 1] == 's' || s[i + 1] == 'e') && s[i + 2] == '{';

        /// <summary>記法として渡された値を、ルビか縦中横の中でそのまま使えるか。</summary>
        private static bool PlainValueOk(string v, PlainContext context)
        {
            int end;
            return ScanPlain(new Frag(v, 0, false, false, false), 0, context, out end) == XaseError.None && end == v.Length;
        }

        private static PlainIter Iterate(Frag f, int b, int e, PlainContext context) =>
            new PlainIter { S = f.S, I = b, End = e, Context = context, Expand = !f.IsValue };

        private ItemKind Next(ref PlainIter it)
        {
            for (; ; )
            {
                if (it.InValue && it.Vi >= it.V.Length) it.InValue = false;
                if (!it.InValue)
                {
                    if (it.I >= it.End) return ItemKind.End;
                    if (it.S[it.I] == '{')
                    {
                        int at = it.I + 1, k;
                        if (!ReadName(it.S, it.End, at, out k)) return ItemKind.End; // 検査済み
                        it.I = k;
                        XaseValue v = it.Expand ? GetValue(it.S.Substring(at, k - 1 - at)) : XaseValue.Undefined;
                        if (v.Kind == XaseValue.ValueKind.Undefined)
                        {
                            it.Any = true;
                            it.Joined = false;
                            it.Src = it.S;
                            it.At = at;
                            it.Len = k - 1 - at;
                            it.Start = true;
                            return ItemKind.Var;
                        }
                        it.Literal = v.Kind == XaseValue.ValueKind.Literal || !PlainValueOk(v.Text, it.Context);
                        it.V = v.Text;
                        it.Vi = 0;
                        it.InValue = true;
                        continue;
                    }
                }

                string s = it.InValue ? it.V : it.S;
                int n = it.InValue ? it.V.Length : it.End, i = it.InValue ? it.Vi : it.I;
                if (s[i] == '\\' && !(it.InValue && it.Literal) && i + 1 < n) i++;
                int len = Chars.Newline(s, n, i);
                if (len > 0)
                {
                    it.Src = " ";
                    it.At = 0;
                    it.Len = 1;
                    it.Start = true;
                    it.Joined = false;
                }
                else
                {
                    int cp = s[i];
                    len = 1;
                    if (char.IsHighSurrogate(s[i]) && i + 1 < n && char.IsLowSurrogate(s[i + 1]))
                    {
                        cp = char.ConvertToUtf32(s[i], s[i + 1]);
                        len = 2;
                    }
                    it.Src = s;
                    it.At = i;
                    it.Len = len;
                    it.Start = !it.Any || (!it.Joined && !Chars.IsExtender(cp));
                    it.Joined = cp == 0x200D;
                }
                it.Any = true;
                if (it.InValue) it.Vi = i + len;
                else it.I = i + len;
                return ItemKind.Char;
            }
        }

        private bool PlainEmpty(Frag f, int b, int e, PlainContext context)
        {
            PlainIter it = Iterate(f, b, e, context);
            return Next(ref it) == ItemKind.End;
        }

        private void EmitItem(ItemKind kind, ref PlainIter it, int offset)
        {
            if (kind == ItemKind.Var) Emit(XaseEventType.Var, offset, it.Src.Substring(it.At, it.Len));
            else EmitText(it.Src, it.At, it.Len, offset);
        }

        private void EmitPlain(Frag f, int b, int e, PlainContext context, int offset)
        {
            PlainIter it = Iterate(f, b, e, context);
            ItemKind k;
            while ((k = Next(ref it)) != ItemKind.End) EmitItem(k, ref it, offset);
        }

        /// <summary>[b, e) にある変数のうち、閉じていない値を警告する。</summary>
        private void WarnValues(Frag f, int b, int e, PlainContext context, int offset)
        {
            if (f.IsValue) return;
            while (b < e)
            {
                int next;
                if (f.S[b] == '\\')
                {
                    b += 2;
                }
                else if (f.S[b] == '{' && ReadName(f.S, e, b + 1, out next))
                {
                    string name = f.S.Substring(b + 1, next - b - 2);
                    XaseValue v = GetValue(name);
                    if (v.Kind == XaseValue.ValueKind.Markup && !PlainValueOk(v.Text, context))
                        Emit(XaseEventType.WarnValue, offset, name);
                    b = next;
                }
                else
                {
                    b++;
                }
            }
        }

        /// <summary>at の { から始まるルビ。値の中でも使えるが、その中の変数は展開しない。</summary>
        private XaseError ParseRuby(Frag f, int at, int offset, out int next, ref int error)
        {
            const PlainContext ruby = PlainContext.Ruby;
            string s = f.S;
            int n = s.Length, begin = at + 1, baseEnd, i, end = 0, readings = 0, count = 0;
            bool known = true, allEmpty = true;
            ItemKind k;

            next = 0;
            XaseError st = ScanPlain(f, begin, ruby, out baseEnd);
            if (st != XaseError.None)
            {
                error = baseEnd;
                return st;
            }
            error = at;
            if (baseEnd >= n || s[baseEnd] == '}') return XaseError.Brace;
            if (baseEnd == begin) return XaseError.RubyEmpty;

            for (i = baseEnd; i < n && s[i] == '|'; i = end)
            {
                st = ScanPlain(f, i + 1, ruby, out end);
                if (st != XaseError.None)
                {
                    error = end;
                    return st;
                }
                readings++;
                if (emitting && !PlainEmpty(f, i + 1, end, ruby)) allEmpty = false;
            }
            if (i >= n) return XaseError.Brace;
            next = end + 1;
            if (!emitting) return XaseError.None;

            WarnValues(f, begin, end, ruby, offset);
            PlainIter it = Iterate(f, begin, baseEnd, ruby);
            while ((k = Next(ref it)) != ItemKind.End)
            {
                if (k == ItemKind.Var) known = false;
                else if (it.Start) count++;
            }
            if (known && count == 0) return XaseError.None; // 値が空で親文字がなくなった
            if (readings > 1 && known && count != readings) Emit(XaseEventType.WarnRubyCount, offset);
            if (allEmpty)
            {
                EmitPlain(f, begin, baseEnd, ruby, offset);
                return XaseError.None;
            }

            Emit(XaseEventType.RubyBegin, offset);
            if (readings > 1 && known && count == readings)
            {
                int r = baseEnd;
                bool first = true;
                it = Iterate(f, begin, baseEnd, ruby);
                while ((k = Next(ref it)) != ItemKind.End)
                {
                    if (it.Start && !first)
                    {
                        r = EmitReading(f, r, offset);
                        Emit(XaseEventType.RubyNext, offset);
                    }
                    first = false;
                    EmitItem(k, ref it, offset);
                }
                EmitReading(f, r, offset);
            }
            else
            {
                EmitPlain(f, begin, baseEnd, ruby, offset);
                Emit(XaseEventType.RubyReading, offset);
                for (i = baseEnd; s[i] == '|'; i = end)
                {
                    ScanPlain(f, i + 1, ruby, out end);
                    EmitPlain(f, i + 1, end, ruby, offset);
                }
            }
            Emit(XaseEventType.RubyEnd, offset);
            return XaseError.None;
        }

        /// <summary>bar の | に続く読みを1つ知らせ、次の区切りの位置を返す。</summary>
        private int EmitReading(Frag f, int bar, int offset)
        {
            int end;
            ScanPlain(f, bar + 1, PlainContext.Ruby, out end);
            Emit(XaseEventType.RubyReading, offset);
            EmitPlain(f, bar + 1, end, PlainContext.Ruby, offset);
            return end;
        }

        private XaseError ParseTcy(Frag f, int at, int offset, out int next, ref int error)
        {
            const PlainContext tcy = PlainContext.Tcy;
            int end;
            XaseError st = ScanPlain(f, at + 1, tcy, out end);
            next = end + 1;
            if (st != XaseError.None)
            {
                error = end;
                return st;
            }
            if (end >= f.S.Length || end == at + 1)
            {
                error = at;
                return XaseError.Tcy;
            }
            if (!emitting) return XaseError.None;
            WarnValues(f, at + 1, end, tcy, offset);
            if (PlainEmpty(f, at + 1, end, tcy)) return XaseError.None;
            Emit(XaseEventType.TcyBegin, offset);
            EmitPlain(f, at + 1, end, tcy, offset);
            Emit(XaseEventType.TcyEnd, offset);
            return XaseError.None;
        }

        // ---- 全体 ----

        /// <summary>再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。</summary>
        private XaseError ParseFrag(Frag f, out int error)
        {
            string s = f.S;
            int n = s.Length, i = 0, next;
            // 開いている強調。e か s。外側が 0、内側が 1
            char open0 = '\0', open1 = '\0';
            int openAt0 = 0, openAt1 = 0, depth = 0;
            int outerRanges = ranges; // これより前は、値の外側で開いた範囲
            XaseError st;

            error = 0;
            if (n > 0 && f.LineStart && ReservedLine(s, 0)) return XaseError.Reserved;

            while (i < n)
            {
                int offset = f.IsValue ? f.VarAt : i;
                char c = s[i];

                error = i;
                int len = Chars.Newline(s, n, i);
                if (len > 0)
                {
                    int k = i + len, e = Chars.LineEnd(s, n, k, out next);
                    if ((next > e || (!f.IsValue && k < n)) && Chars.IsBlank(s, k, e)) return XaseError.Page;
                    Emit(XaseEventType.Break, offset);
                    i = k;
                    if (i < n && ReservedLine(s, i))
                    {
                        error = i;
                        return XaseError.Reserved;
                    }
                    continue;
                }

                switch (c)
                {
                    case '\\':
                        if (i + 1 < n && Chars.IsPunct(s[i + 1]))
                        {
                            EmitText(s, i + 1, 1, offset);
                            i += 2;
                            continue;
                        }
                        if (!IsRangeMark(s, i)) return XaseError.Escape;
                        if (!ReadName(s, n, i + 3, out next)) return XaseError.RangeForm;
                        st = s[i + 1] == 's'
                            ? OpenRange(s, i + 3, next - i - 4, outerRanges, offset, ref error)
                            : CloseRange(s, i + 3, next - i - 4, outerRanges, offset);
                        if (st != XaseError.None) return st;
                        i = next;
                        continue;

                    case '*':
                    {
                        int run = 1;
                        while (i + run < n && s[i + run] == '*') run++;
                        char inner = depth == 2 ? open1 : depth == 1 ? open0 : '\0';
                        char kind = run == 1 || (run > 2 && inner == 'e') ? 'e' : 's';
                        int w = kind == 'e' ? 1 : 2;
                        if (inner == kind)
                        {
                            if ((depth == 2 ? openAt1 : openAt0) + w == i) return XaseError.EmEmpty;
                            depth--;
                            Emit(kind == 'e' ? XaseEventType.EmEnd : XaseEventType.StrongEnd, offset);
                        }
                        else if (depth == 2 && open0 == kind)
                        {
                            return XaseError.EmCrossed;
                        }
                        else if (kind == 'e' ? f.Em : f.Strong)
                        {
                            return XaseError.EmNested;
                        }
                        else
                        {
                            if (depth == 0)
                            {
                                open0 = kind;
                                openAt0 = i;
                            }
                            else
                            {
                                open1 = kind;
                                openAt1 = i;
                            }
                            depth++;
                            Emit(kind == 'e' ? XaseEventType.EmBegin : XaseEventType.StrongBegin, offset);
                        }
                        i += w;
                        continue;
                    }

                    case '^':
                        st = ParseTcy(f, i, offset, out next, ref error);
                        if (st != XaseError.None) return st;
                        i = next;
                        continue;

                    case '{':
                        if (!ReadName(s, n, i + 1, out next))
                        {
                            st = ParseRuby(f, i, offset, out next, ref error);
                            if (st != XaseError.None) return st;
                        }
                        else if (emitting)
                        {
                            string name = s.Substring(i + 1, next - i - 2);
                            if (f.IsValue)
                                Emit(XaseEventType.Var, offset, name);
                            else
                                EmitVariable(name, i, i == 0 || s[i - 1] == '\n',
                                    (depth > 0 && open0 == 'e') || (depth > 1 && open1 == 'e'),
                                    (depth > 0 && open0 == 's') || (depth > 1 && open1 == 's'));
                        }
                        i = next;
                        continue;

                    case '}':
                        return XaseError.Brace;

                    default:
                        if (ReservedInline(f, i)) return XaseError.Reserved;
                        EmitText(s, i, 1, offset);
                        i++;
                        continue;
                }
            }
            if (depth > 0)
            {
                error = depth == 2 ? openAt1 : openAt0;
                return XaseError.EmUnclosed;
            }
            if (ranges > outerRanges)
            {
                error = rangeAt[outerRanges] - 3;
                return XaseError.RangeUnclosed;
            }
            return XaseError.None;
        }

        private XaseError OpenRange(string s, int at, int len, int outerRanges, int offset, ref int error)
        {
            int k = FindRange(s, at, len);
            if (k < ranges)
            {
                if (k >= outerRanges) error = rangeAt[k] - 3;
                return XaseError.RangeNested;
            }
            if (k == XaseText.MaxRanges) return XaseError.RangeLimit;
            rangeSrc[k] = s;
            rangeAt[k] = at;
            rangeLen[k] = len;
            ranges++;
            if (emitting) Emit(XaseEventType.RangeBegin, offset, s.Substring(at, len));
            return XaseError.None;
        }

        private XaseError CloseRange(string s, int at, int len, int outerRanges, int offset)
        {
            int k = FindRange(s, at, len);
            if (k < outerRanges || k == ranges) return XaseError.RangeUnopened;
            for (ranges--; k < ranges; k++)
            {
                rangeSrc[k] = rangeSrc[k + 1];
                rangeAt[k] = rangeAt[k + 1];
                rangeLen[k] = rangeLen[k + 1];
            }
            if (emitting) Emit(XaseEventType.RangeEnd, offset, s.Substring(at, len));
            return XaseError.None;
        }

        /// <summary>ページに直接置かれた変数。</summary>
        private void EmitVariable(string name, int at, bool lineStart, bool em, bool strong)
        {
            XaseValue v = GetValue(name);
            if (v.Kind == XaseValue.ValueKind.Undefined)
            {
                Emit(XaseEventType.Var, at, name);
                return;
            }
            if (v.Kind == XaseValue.ValueKind.Literal)
            {
                EmitLiteral(v.Text, at);
                return;
            }
            var g = new Frag(v.Text, at, lineStart, em, strong);
            int saved = ranges, ignored;
            emitting = false;
            XaseError st = ParseFrag(g, out ignored);
            emitting = true;
            ranges = saved;
            if (st == XaseError.None)
            {
                ParseFrag(g, out ignored);
            }
            else
            {
                Emit(XaseEventType.WarnValue, at, name);
                EmitLiteral(v.Text, at);
            }
        }
    }
}
