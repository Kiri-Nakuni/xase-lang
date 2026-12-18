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

import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CoderResult;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Xase の Java 実装。このファイルだけをプロジェクトに入れれば使える。Java 8 以降で動く。
 * 規則は docs/spec.md、書き方は C の参照実装(c/xase.c)に合わせてある。
 */
public final class Xase {
    /** この実装が従う仕様(docs/spec.md)の版 */
    public static final String SPEC_VERSION = "0.2.0";

    /** 同時に開ける名前付き範囲の数 */
    public static final int MAX_RANGES = 16;

    private Xase() {
    }

    /** 誤りの種類。 */
    public enum ErrorCode {
        // 原稿の構造の誤り
        /** 文字コードとして不正、または NUL を含む */
        ENCODING,
        /** コードブロックの閉じ忘れ(メモの中も含む) */
        FENCE_UNCLOSED,
        /** xase ブロックが字下げされている、または ~~~ */
        FENCE_FORM,
        /** キーがない、または使えない文字がある */
        KEY,
        /** 同じキーのブロックが2つある */
        DUPLICATE_KEY,

        // 本文の誤り
        /** 使えないエスケープ */
        ESCAPE,
        /** { } が変数にもルビにもならない */
        BRACE,
        /** ルビの親文字が空 */
        RUBY_EMPTY,
        /** ルビか縦中横の中に、文字と変数以外がある */
        PLAIN,
        /** 縦中横が空、または閉じ忘れ */
        TCY,
        /** 強調の中が空 */
        EM_EMPTY,
        /** 強調の閉じ忘れ */
        EM_UNCLOSED,
        /** 強調どうしの交差 */
        EM_CROSSED,
        /** 同じ種類の強調の入れ子 */
        EM_NESTED,
        /** \s{name} \e{name} の書き方 */
        RANGE_FORM,
        /** 範囲に終了がない */
        RANGE_UNCLOSED,
        /** 範囲に開始がない */
        RANGE_UNOPENED,
        /** 同じ名前の範囲の重なり */
        RANGE_NESTED,
        /** 予約された Markdown 記法 */
        RESERVED,
        /** ページの中に空行がある */
        PAGE,
        /** 同時に開いた範囲が MAX_RANGES 個を超えた */
        RANGE_LIMIT,
    }

    public static final class XaseException extends RuntimeException {
        private static final long serialVersionUID = 1L;
        private final ErrorCode code;
        private final int line;
        private final int offset;

        XaseException(ErrorCode code, int line, int offset) {
            super("Xase: " + code + (line > 0 ? " (line " + line + ")" : " (offset " + offset + ")"));
            this.code = code;
            this.line = line;
            this.offset = offset;
        }

        public ErrorCode code() {
            return code;
        }

        /** 原稿の誤りなら行番号(1 から)。本文の誤りなら 0。 */
        public int line() {
            return line;
        }

        /** 本文の誤りなら、ページ先頭からの位置(UTF-16)。原稿の誤りなら -1。 */
        public int offset() {
            return offset;
        }
    }

    // ---- 文字 ----

    private static boolean isWs(int c) {
        return c == ' ' || c == '\t';
    }

    private static boolean isDigit(int c) {
        return c >= '0' && c <= '9';
    }

    private static boolean isAlpha(int c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    }

    private static boolean isIdent(int c) {
        return isAlpha(c) || isDigit(c) || c == '_' || c == '.' || c == '-';
    }

    private static boolean isPunct(int c) {
        return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');
    }

    /** 直前の文字に付き、ルビの文字数に数えないもの。 */
    private static boolean isExtender(int c) {
        return (c >= 0x0300 && c <= 0x036F) || (c >= 0x1AB0 && c <= 0x1AFF)
                || (c >= 0x1DC0 && c <= 0x1DFF) || c == 0x200D
                || (c >= 0x20D0 && c <= 0x20FF) || c == 0x3099 || c == 0x309A
                || (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFE20 && c <= 0xFE2F)
                || (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F)
                || (c >= 0xE0100 && c <= 0xE01EF);
    }

    /** s の i 番目の文字。範囲外なら -1。 */
    private static int at(String s, int i) {
        return i < s.length() ? s.charAt(i) : -1;
    }

    /** pos から始まる行の、改行を除いた終わり。 */
    private static int lineEnd(String s, int pos) {
        int lf = s.indexOf('\n', pos);
        if (lf < 0) return s.length();
        return lf > pos && s.charAt(lf - 1) == '\r' ? lf - 1 : lf;
    }

    /** pos から始まる行の、次の行の位置。 */
    private static int lineNext(String s, int pos) {
        int lf = s.indexOf('\n', pos);
        return lf < 0 ? s.length() : lf + 1;
    }

    private static boolean isBlank(String s, int b, int e) {
        for (; b < e; b++)
            if (!isWs(s.charAt(b))) return false;
        return true;
    }

    /** 改行の文字数。改行でなければ 0。 */
    private static int newline(String s, int n, int i) {
        char c = s.charAt(i);
        if (c == '\n') return 1;
        return c == '\r' && i + 1 < n && s.charAt(i + 1) == '\n' ? 2 : 0;
    }

    /** 見出しの行なら true。 */
    private static boolean isHeading(String s, int b, int e) {
        int i = b;
        while (i < e && s.charAt(i) == ' ') i++;
        if (i - b > 3) return false;
        int k = i;
        while (k < e && s.charAt(k) == '#') k++;
        return k - i >= 1 && k - i <= 6 && (k == e || isWs(s.charAt(k)));
    }

    // ---- 原稿 ----

    public static final class Block {
        private final String key;
        private final String body;
        private final int line;

        Block(String key, String body, int line) {
            this.key = key;
            this.body = body;
            this.line = line;
        }

        /** キー。語の間は半角空白1個にそろえてある。 */
        public String key() {
            return key;
        }

        /** 本文。最後の改行は含まない。 */
        public String body() {
            return body;
        }

        /** 開始行の行番号。1 から数える。 */
        public int line() {
            return line;
        }
    }

    private static String normalizeKey(String key) {
        StringBuilder sb = new StringBuilder();
        for (String w : key.split("[ \t]+")) {
            if (w.isEmpty()) continue;
            if (sb.length() > 0) sb.append(' ');
            sb.append(w);
        }
        return sb.toString();
    }

    private static final class Fence {
        int indent; // 行頭の空白の幅。タブは4と数える
        char ch;
        int count;
        String info;
    }

    private static boolean isXaseInfo(String info) {
        return info.startsWith("xase") && (info.length() == 4 || isWs(info.charAt(4)));
    }

    /** [b, e) がコードブロックの区切りなら、その内容を返す。 */
    private static Fence readFence(String s, int b, int e) {
        Fence f = new Fence();
        int i = b;
        for (; i < e && isWs(s.charAt(i)); i++) f.indent += s.charAt(i) == '\t' ? 4 : 1;
        if (i == e || (s.charAt(i) != '`' && s.charAt(i) != '~')) return null;
        f.ch = s.charAt(i);
        int k = i;
        while (k < e && s.charAt(k) == f.ch) k++;
        f.count = k - i;
        if (f.count < 3) return null;
        while (k < e && isWs(s.charAt(k))) k++;
        while (e > k && isWs(s.charAt(e - 1))) e--;
        f.info = s.substring(k, e);
        // CommonMark では、後ろに ` があればコードブロックではない。ただし xase なら、
        // 本文が黙って消えないよう、開始行とみなしてキーの誤りにする。
        if (f.ch == '`' && !isXaseInfo(f.info) && f.info.indexOf('`') >= 0) return null;
        return f;
    }

    private static List<Block> scan(String s) {
        List<Block> blocks = new ArrayList<Block>();
        int n = s.length(), pos = n > 0 && s.charAt(0) == '\uFEFF' ? 1 : 0, line = 1;
        while (pos < n) {
            int next = lineNext(s, pos);
            Fence open = readFence(s, pos, lineEnd(s, pos));
            boolean xase = open != null && isXaseInfo(open.info);
            if (xase && (open.indent > 0 || open.ch != '`')) throw new XaseException(ErrorCode.FENCE_FORM, line, -1);
            if (open == null || open.indent > 3) { // 字下げが深いものは、字下げによるコードの一部
                pos = next;
                line++;
                continue;
            }

            // 終了行を探す
            int q = next, lines = 1;
            for (;;) {
                if (q >= n) throw new XaseException(ErrorCode.FENCE_UNCLOSED, line, -1);
                Fence c = readFence(s, q, lineEnd(s, q));
                lines++;
                if (c != null && c.ch == open.ch && c.count >= open.count && c.info.isEmpty()
                        && c.indent <= (xase ? 0 : 3)) break;
                q = lineNext(s, q);
            }
            pos = lineNext(s, q);
            if (xase) {
                String key = normalizeKey(open.info.substring(4));
                if (!key.matches("[A-Za-z0-9_. -]+")) throw new XaseException(ErrorCode.KEY, line, -1);
                if (q > next) q--;
                if (q > next && s.charAt(q - 1) == '\r') q--;
                blocks.add(new Block(key, s.substring(next, q), line));
            }
            line += lines;
        }
        return blocks;
    }

    private static void checkEncoding(String s) {
        int line = 1;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\n') line++;
            if (c != 0 && !Character.isSurrogate(c)) continue;
            if (Character.isHighSurrogate(c) && i + 1 < s.length() && Character.isLowSurrogate(s.charAt(i + 1))) i++;
            else throw new XaseException(ErrorCode.ENCODING, line, -1);
        }
    }

    private static String decodeUtf8(byte[] bytes) {
        CharsetDecoder d = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT);
        ByteBuffer in = ByteBuffer.wrap(bytes);
        CharBuffer out = CharBuffer.allocate(bytes.length);
        CoderResult r = d.decode(in, out, true);
        if (!r.isError()) r = d.flush(out);
        if (r.isError()) {
            int line = 1;
            for (int i = 0; i < in.position(); i++)
                if (bytes[i] == '\n') line++;
            throw new XaseException(ErrorCode.ENCODING, line, -1);
        }
        out.flip();
        return out.toString();
    }

    /** 読み込んだ原稿。tangle の出力を渡す。読み込んだ後は変わらない。 */
    public static final class Scenario {
        private final List<Block> blocks;
        private final Map<String, String> bodies = new HashMap<String, String>();

        private Scenario(String s) {
            checkEncoding(s);
            blocks = Collections.unmodifiableList(scan(s));
            for (Block b : blocks) {
                if (bodies.containsKey(b.key)) throw new XaseException(ErrorCode.DUPLICATE_KEY, b.line, -1);
                bodies.put(b.key, b.body);
            }
        }

        /** 原稿を読み込む。誤りがあれば XaseException を投げる。 */
        public static Scenario load(String source) {
            if (source == null) throw new NullPointerException("source");
            return new Scenario(source);
        }

        /** UTF-8 の原稿を読み込む。誤りがあれば XaseException を投げる。 */
        public static Scenario load(byte[] utf8) {
            if (utf8 == null) throw new NullPointerException("utf8");
            return new Scenario(decodeUtf8(utf8));
        }

        /** すべてのブロック。書かれた順。 */
        public List<Block> blocks() {
            return blocks;
        }

        /** キーの本文を返す。なければ null。空のブロックは "" になる。キーの空白の数は問わない。 */
        public String get(String key) {
            String body = bodies.get(key);
            return body != null ? body : bodies.get(normalizeKey(key));
        }
    }

    // ---- ページ ----

    /** 本文を空行で区切る。空の本文は空の1ページになる。 */
    public static List<String> splitPages(String body) {
        List<String> pages = new ArrayList<String>();
        int begin = -1, last = 0;
        for (int pos = 0; pos < body.length(); ) {
            int end = lineEnd(body, pos), next = lineNext(body, pos);
            if (isBlank(body, pos, end)) {
                if (begin >= 0) pages.add(body.substring(begin, last));
                begin = -1;
            } else {
                if (begin < 0) begin = pos;
                last = end;
            }
            pos = next;
        }
        if (begin >= 0) pages.add(body.substring(begin, last));
        if (pages.isEmpty()) pages.add("");
        return pages;
    }

    // ---- 本文 ----

    /** 変数の値。null は「値がない」を表し、{name} と表示する。 */
    public static final class Value {
        final String text;
        final boolean literal;

        private Value(String text, boolean literal) {
            this.text = text == null ? "" : text;
            this.literal = literal;
        }

        /** 記法として読む値。 */
        public static Value markup(String text) {
            return new Value(text, false);
        }

        /** 文字どおりに表示する値。プレイヤーの入力にはこれを使う。 */
        public static Value literal(String text) {
            return new Value(text, true);
        }
    }

    /** 変数の値を返す。値がなければ null。1ページの解析中に何度も呼ばれるので、同じ名前には同じ値を返すこと。 */
    public interface Lookup {
        Value get(String name);
    }

    public enum EventType {
        /** text: 文字。続けて2つ来ることはない */
        TEXT,
        /** 改行 */
        BREAK,
        /** text: 値のない変数の名前 */
        VAR,
        EM_BEGIN,
        EM_END,
        STRONG_BEGIN,
        STRONG_END,
        TCY_BEGIN,
        TCY_END,
        /** text: 範囲の名前 */
        RANGE_BEGIN,
        /** text: 範囲の名前 */
        RANGE_END,
        /**
         * ルビは RUBY_BEGIN 親文字 RUBY_READING 読み (RUBY_NEXT 親文字 RUBY_READING 読み)* RUBY_END の順。
         * 親文字と読みは TEXT と VAR で来る。
         */
        RUBY_BEGIN,
        RUBY_READING,
        RUBY_NEXT,
        RUBY_END,
        /** 警告。読みの数が親文字数と合わず、グループルビにした */
        WARN_RUBY_COUNT,
        /** 警告。text: 閉じていない値を文字どおりにした変数の名前 */
        WARN_VALUE,
    }

    public static final class Event {
        private final EventType type;
        private final String text;
        private final int offset;

        Event(EventType type, String text, int offset) {
            this.type = type;
            this.text = text;
            this.offset = offset;
        }

        public EventType type() {
            return type;
        }

        /** 文字や名前。なければ ""。 */
        public String text() {
            return text;
        }

        /** ページ先頭からの位置(UTF-16)。値の中なら変数の位置。 */
        public int offset() {
            return offset;
        }

        @Override
        public String toString() {
            return text.isEmpty() ? type.toString() : type + " \"" + text + "\"";
        }
    }

    /** 1ページを解析する。誤りがあれば XaseException を投げる。lookup は null でもよい。 */
    public static List<Event> parsePage(String page, Lookup lookup) {
        if (page == null) throw new NullPointerException("page");
        try {
            return new Parser(lookup).run(page);
        } catch (Fail e) {
            throw new XaseException(e.code, 0, e.at);
        }
    }

    /** すべての変数を値なしとして、1ページを解析する。 */
    public static List<Event> parsePage(String page) {
        return parsePage(page, null);
    }

    /** 解析中に見つけた誤り。at は、調べている文字列の中の位置。 */
    private static final class Fail extends RuntimeException {
        private static final long serialVersionUID = 1L;
        final ErrorCode code;
        final int at;

        Fail(ErrorCode code, int at) {
            super(null, null, false, false);
            this.code = code;
            this.at = at;
        }
    }

    /** 原稿の1ページ、または記法として読む値ひとつ。 */
    private static final class Frag {
        final String s;
        final int n;
        final int varAt; // 値なら変数の位置。ページなら -1
        final boolean lineStart; // 先頭が行頭か
        final boolean em, strong; // 外側で開いている強調

        // 文中の予約記法を、後ろを何度も読み直さずに見つけるための状態
        int done; // ここより前の記号は調べ終えた
        int depth; // 閉じていない [ の数
        boolean label; // 直前の角括弧が、行頭で開いた [ か
        final int lastGt; // 最後の > の位置

        Frag(String s, int varAt, boolean lineStart, boolean em, boolean strong) {
            this.s = s;
            this.n = s.length();
            this.varAt = varAt;
            this.lineStart = lineStart;
            this.em = em;
            this.strong = strong;
            this.lastGt = s.lastIndexOf('>');
        }

        boolean isValue() {
            return varAt >= 0;
        }

        boolean emOuter(boolean em) {
            return em ? this.em : strong;
        }
    }

    /** s[i] から識別子と } が続けば } の次の位置、違えば 0。 */
    private static int nameEnd(String s, int n, int i) {
        int b = i;
        while (i < n && isIdent(s.charAt(i))) i++;
        return i > b && i < n && s.charAt(i) == '}' ? i + 1 : 0;
    }

    /** s[i] の \ から \s{ か \e{ が始まるか。 */
    private static boolean isRangeMark(String s, int i) {
        int c = at(s, i + 1);
        return (c == 's' || c == 'e') && at(s, i + 2) == '{';
    }

    /** 行頭の予約記法なら true。 */
    private static boolean reservedLine(String s, int b) {
        int e = lineEnd(s, b);
        if (isBlank(s, b, e)) return false;
        int i = b;
        while (i < e && s.charAt(i) == ' ') i++;
        if (i - b > 3 || s.charAt(i) == '\t') return true;
        char c = s.charAt(i);
        if (c == '>' || c == '|') return true;
        if (isHeading(s, b, e)) return true;
        if ((c == '-' || c == '+' || c == '*') && (i + 1 == e || isWs(s.charAt(i + 1)))) return true;
        int k = i;
        while (k < e && isDigit(s.charAt(k))) k++;
        if (k > i && k - i <= 9 && k < e && (s.charAt(k) == '.' || s.charAt(k) == ')')
                && (k + 1 == e || isWs(s.charAt(k + 1)))) return true;
        if (e - i >= 3 && s.startsWith("~~~", i)) return true;

        while (e > i && isWs(s.charAt(e - 1))) e--;
        int marks = 0;
        boolean same = true, table = true, bar = false, dash = false;
        for (k = i; k < e; k++) {
            char d = s.charAt(k);
            boolean ws = isWs(d);
            if (d == c) marks++;
            else if (!ws) same = false;
            if (d == '|') bar = true;
            else if (d == '-') dash = true;
            else if (d != ':' && !ws) table = false;
        }
        if (same && marks == e - i && (c == '=' || c == '-')) return true;
        if (same && marks >= 3 && (c == '*' || c == '-')) return true;
        return table && bar && dash;
    }

    /**
     * i で文中の予約記法だと分かれば true。リンクは ] で分かる。
     * i は前から順に渡す。同じ場所を渡し直してもよい。
     */
    private static boolean reservedInline(Frag f, int i) {
        String s = f.s;
        char c = s.charAt(i);
        if (c != '`' && c != '<' && c != '[' && c != ']') return false;
        if (i < f.done) return false;
        f.done = i + 1;
        if (c == '`') return true;
        int d = at(s, i + 1);
        if (c == '<') return (isAlpha(d) || d == '/' || d == '!' || d == '?' || d == '@') && f.lastGt > i;
        if (c == '[') {
            if (d == '^') return true;
            int k = i;
            while (k > 0 && s.charAt(k - 1) == ' ') k--;
            f.label = k == 0 || s.charAt(k - 1) == '\n';
            f.depth++;
            return false;
        }
        if (f.depth == 0) return false;
        if (d == '(' || d == '[' || (d == ':' && f.label)) return true;
        f.depth--;
        f.label = false;
        return false;
    }

    // ---- ルビと縦中横の中 ----

    /**
     * 文字、エスケープ、変数だけを i から読み、区切りの位置を返す。ruby が偽なら縦中横。
     * 区切りがなければ終わりの位置を返す。ほかのものがあれば Fail を投げる。
     */
    private static int scanPlain(Frag f, int i, boolean ruby) {
        String s = f.s;
        int n = f.n;
        while (i < n) {
            char c = s.charAt(i);
            if (ruby ? c == '|' || c == '}' : c == '^') break;
            if (c == '\\') {
                if (!isPunct(at(s, i + 1))) throw new Fail(isRangeMark(s, i) ? ErrorCode.PLAIN : ErrorCode.ESCAPE, i);
                i += 2;
            } else if (c == '{') {
                int k = nameEnd(s, n, i + 1);
                if (k == 0) throw new Fail(ErrorCode.BRACE, i);
                i = k;
            } else if (c == '}') {
                throw new Fail(ErrorCode.BRACE, i);
            } else if (c == '*' || c == '^' || newline(s, n, i) > 0) {
                throw new Fail(ErrorCode.PLAIN, i);
            } else if (reservedInline(f, i)) {
                throw new Fail(ErrorCode.RESERVED, i);
            } else {
                i++;
            }
        }
        return i;
    }

    /** 記法として渡された値を、ルビか縦中横の中でそのまま使えるか。 */
    private static boolean plainValueOk(String v, boolean ruby) {
        try {
            return scanPlain(new Frag(v, 0, false, false, false), 0, ruby) == v.length();
        } catch (Fail e) {
            return false;
        }
    }

    /** ルビか縦中横の中の、文字か変数ひとつ。 */
    private static final class Item {
        final String text;
        final boolean isVar;
        final boolean start; // ルビの文字数に数える文字か

        Item(String text, boolean isVar, boolean start) {
            this.text = text;
            this.isVar = isVar;
            this.start = start;
        }
    }

    /** ルビか縦中横の中を1文字ずつに分ける。 */
    private static final class Items {
        final List<Item> list = new ArrayList<Item>();
        boolean any; // 1文字でも読んだか
        boolean joined; // 直前が ZWJ か

        void chars(String s, int i, int n, boolean literal) {
            while (i < n) {
                if (!literal && s.charAt(i) == '\\' && i + 1 < n) i++;
                int len = newline(s, n, i);
                if (len > 0) {
                    list.add(new Item(" ", false, true));
                    joined = false;
                } else {
                    int cp = s.charAt(i);
                    len = 1;
                    if (Character.isHighSurrogate(s.charAt(i)) && i + 1 < n && Character.isLowSurrogate(s.charAt(i + 1))) {
                        cp = Character.toCodePoint(s.charAt(i), s.charAt(i + 1));
                        len = 2;
                    }
                    list.add(new Item(s.substring(i, i + len), false, !any || (!joined && !isExtender(cp))));
                    joined = cp == 0x200D;
                }
                any = true;
                i += len;
            }
        }
    }

    // ---- 全体 ----

    /** 1ページを解析する。1回目は検査だけ、2回目で要素を作る。 */
    private static final class Parser {
        private final Lookup lookup;
        private final List<Event> events = new ArrayList<Event>();
        private boolean emitting;
        private final StringBuilder pend = new StringBuilder(); // まとめて知らせるために溜めた文字
        private int pendAt;
        // 開いている範囲。開いた順
        private final List<String> rangeNames = new ArrayList<String>();
        private final List<Integer> rangeAts = new ArrayList<Integer>();

        Parser(Lookup lookup) {
            this.lookup = lookup;
        }

        List<Event> run(String page) {
            Frag f = new Frag(page, -1, true, false, false);
            frag(f);
            emitting = true;
            frag(f);
            flush();
            return events;
        }

        private void flush() {
            if (pend.length() == 0) return;
            events.add(new Event(EventType.TEXT, pend.toString(), pendAt));
            pend.setLength(0);
        }

        private void emit(EventType type, int offset, String text) {
            if (!emitting) return;
            flush();
            events.add(new Event(type, text, offset));
        }

        private void emit(EventType type, int offset) {
            emit(type, offset, "");
        }

        private void text(CharSequence s, int b, int e, int offset) {
            if (!emitting || b == e) return;
            if (pend.length() == 0) pendAt = offset;
            pend.append(s, b, e);
        }

        private void literal(String v, int offset) {
            int n = v.length(), i = 0, b = 0;
            while (i < n) {
                int len = newline(v, n, i);
                if (len == 0) {
                    i++;
                    continue;
                }
                text(v, b, i, offset);
                emit(EventType.BREAK, offset);
                i += len;
                b = i;
            }
            text(v, b, n, offset);
        }

        private Value value(String name) {
            return lookup == null ? null : lookup.get(name);
        }

        /** [b, e) を、変数の値に入りながら1文字ずつ読む。 */
        private List<Item> items(Frag f, int b, int e, boolean ruby) {
            Items r = new Items();
            String s = f.s;
            while (b < e) {
                if (s.charAt(b) != '{') {
                    int k = b;
                    while (k < e && s.charAt(k) != '{') k += s.charAt(k) == '\\' ? 2 : 1;
                    r.chars(s, b, k, false);
                    b = k;
                    continue;
                }
                int k = nameEnd(s, e, b + 1);
                String name = s.substring(b + 1, k - 1);
                b = k;
                Value v = f.isValue() ? null : value(name);
                if (v == null) {
                    r.list.add(new Item(name, true, true));
                    r.any = true;
                    r.joined = false;
                } else {
                    r.chars(v.text, 0, v.text.length(), v.literal || !plainValueOk(v.text, ruby));
                }
            }
            return r.list;
        }

        private void emitItems(List<Item> list, int offset) {
            for (Item it : list) {
                if (it.isVar) emit(EventType.VAR, offset, it.text);
                else text(it.text, 0, it.text.length(), offset);
            }
        }

        /** [b, e) にある変数のうち、閉じていない値を警告する。 */
        private void warnValues(Frag f, int b, int e, boolean ruby, int offset) {
            if (f.isValue()) return;
            String s = f.s;
            while (b < e) {
                char c = s.charAt(b);
                int k = c == '{' ? nameEnd(s, e, b + 1) : 0;
                if (k == 0) {
                    b += c == '\\' ? 2 : 1;
                    continue;
                }
                String name = s.substring(b + 1, k - 1);
                Value v = value(name);
                if (v != null && !v.literal && !plainValueOk(v.text, ruby)) emit(EventType.WARN_VALUE, offset, name);
                b = k;
            }
        }

        /** at の { から始まるルビを読み、次の位置を返す。値の中でも使えるが、その中の変数は展開しない。 */
        private int ruby(Frag f, int at, int offset) {
            String s = f.s;
            int begin = at + 1, baseEnd = scanPlain(f, begin, true);
            if (baseEnd >= f.n || s.charAt(baseEnd) == '}') throw new Fail(ErrorCode.BRACE, at);
            if (baseEnd == begin) throw new Fail(ErrorCode.RUBY_EMPTY, at);

            List<int[]> readings = new ArrayList<int[]>();
            int end = baseEnd;
            while (end < f.n && s.charAt(end) == '|') {
                int b = end + 1;
                end = scanPlain(f, b, true);
                readings.add(new int[] {b, end});
            }
            if (end >= f.n) throw new Fail(ErrorCode.BRACE, at);
            int next = end + 1;
            if (!emitting) return next;

            warnValues(f, begin, end, true, offset);
            List<Item> base = items(f, begin, baseEnd, true);
            if (base.isEmpty()) return next; // 値が空で親文字がなくなった
            boolean known = true;
            int count = 0;
            for (Item it : base) {
                if (it.isVar) known = false;
                if (it.start) count++;
            }
            boolean mono = readings.size() > 1 && known && count == readings.size();
            if (readings.size() > 1 && known && !mono) emit(EventType.WARN_RUBY_COUNT, offset);
            boolean allEmpty = true;
            for (int[] r : readings)
                if (!items(f, r[0], r[1], true).isEmpty()) allEmpty = false;
            if (allEmpty) {
                emitItems(base, offset);
                return next;
            }

            emit(EventType.RUBY_BEGIN, offset);
            int r = 0;
            for (int i = 0; i < base.size(); i++) {
                Item it = base.get(i);
                if (mono && it.start && i > 0) {
                    emit(EventType.RUBY_READING, offset);
                    emitItems(items(f, readings.get(r)[0], readings.get(r)[1], true), offset);
                    emit(EventType.RUBY_NEXT, offset);
                    r++;
                }
                emitItems(Collections.singletonList(it), offset);
            }
            emit(EventType.RUBY_READING, offset);
            for (; r < readings.size(); r++) emitItems(items(f, readings.get(r)[0], readings.get(r)[1], true), offset);
            emit(EventType.RUBY_END, offset);
            return next;
        }

        /** at の ^ から始まる縦中横を読み、次の位置を返す。 */
        private int tcy(Frag f, int at, int offset) {
            int end = scanPlain(f, at + 1, false);
            if (end >= f.n || end == at + 1) throw new Fail(ErrorCode.TCY, at);
            if (!emitting) return end + 1;
            warnValues(f, at + 1, end, false, offset);
            List<Item> list = items(f, at + 1, end, false);
            if (!list.isEmpty()) {
                emit(EventType.TCY_BEGIN, offset);
                emitItems(list, offset);
                emit(EventType.TCY_END, offset);
            }
            return end + 1;
        }

        /** i の \s{name} か \e{name} を読み、次の位置を返す。outer 個目までは、値の外側で開いた範囲。 */
        private int range(Frag f, int i, int outer, int offset) {
            int next = nameEnd(f.s, f.n, i + 3);
            if (next == 0) throw new Fail(ErrorCode.RANGE_FORM, i);
            String name = f.s.substring(i + 3, next - 1);
            int k = rangeNames.indexOf(name);
            if (f.s.charAt(i + 1) == 's') {
                if (k >= 0) throw new Fail(ErrorCode.RANGE_NESTED, k >= outer ? rangeAts.get(k) : i);
                if (rangeNames.size() == MAX_RANGES) throw new Fail(ErrorCode.RANGE_LIMIT, i);
                rangeNames.add(name);
                rangeAts.add(i);
                emit(EventType.RANGE_BEGIN, offset, name);
            } else {
                if (k < outer) throw new Fail(ErrorCode.RANGE_UNOPENED, i); // 見つからない場合も含む
                rangeNames.remove(k);
                rangeAts.remove(k);
                emit(EventType.RANGE_END, offset, name);
            }
            return next;
        }

        /** ページに直接置かれた変数。 */
        private void variable(String name, int at, boolean lineStart, boolean em, boolean strong) {
            Value v = value(name);
            if (v == null) {
                emit(EventType.VAR, at, name);
                return;
            }
            if (v.literal) {
                literal(v.text, at);
                return;
            }
            Frag g = new Frag(v.text, at, lineStart, em, strong);
            List<String> names = new ArrayList<String>(rangeNames);
            List<Integer> ats = new ArrayList<Integer>(rangeAts);
            boolean ok = true;
            emitting = false;
            try {
                frag(g);
            } catch (Fail e) {
                ok = false;
            }
            emitting = true;
            rangeNames.clear();
            rangeNames.addAll(names);
            rangeAts.clear();
            rangeAts.addAll(ats);
            if (ok) {
                frag(g);
            } else {
                emit(EventType.WARN_VALUE, at, name);
                literal(v.text, at);
            }
        }

        /** 再帰は「ページの中の値」の1段だけ。値の中の変数は展開しない。 */
        private void frag(Frag f) {
            String s = f.s;
            int n = f.n, outer = rangeNames.size();
            // 開いている強調。外側が 0、内側が 1。em なら true
            boolean[] openEm = new boolean[2];
            int[] openAt = new int[2];
            int depth = 0;

            if (f.lineStart && reservedLine(s, 0)) throw new Fail(ErrorCode.RESERVED, 0);

            int i = 0;
            while (i < n) {
                int offset = f.isValue() ? f.varAt : i;
                int len = newline(s, n, i);
                if (len > 0) {
                    int k = i + len, end = lineEnd(s, k), next = lineNext(s, k);
                    if ((next > end || (!f.isValue() && k < n)) && isBlank(s, k, end)) throw new Fail(ErrorCode.PAGE, i);
                    emit(EventType.BREAK, offset);
                    i = k;
                    if (reservedLine(s, i)) throw new Fail(ErrorCode.RESERVED, i);
                    continue;
                }

                char c = s.charAt(i);
                switch (c) {
                    case '\\':
                        if (isPunct(at(s, i + 1))) {
                            text(s, i + 1, i + 2, offset);
                            i += 2;
                        } else if (isRangeMark(s, i)) {
                            i = range(f, i, outer, offset);
                        } else {
                            throw new Fail(ErrorCode.ESCAPE, i);
                        }
                        break;

                    case '*': {
                        int run = 1;
                        while (at(s, i + run) == '*') run++;
                        boolean innerEm = depth > 0 && openEm[depth - 1];
                        boolean em = run == 1 || (run > 2 && innerEm);
                        int width = em ? 1 : 2;
                        if (depth > 0 && innerEm == em) {
                            if (openAt[depth - 1] + width == i) throw new Fail(ErrorCode.EM_EMPTY, i);
                            depth--;
                            emit(em ? EventType.EM_END : EventType.STRONG_END, offset);
                        } else if (depth == 2 && openEm[0] == em) {
                            throw new Fail(ErrorCode.EM_CROSSED, i);
                        } else if (f.emOuter(em)) {
                            throw new Fail(ErrorCode.EM_NESTED, i);
                        } else {
                            openEm[depth] = em;
                            openAt[depth] = i;
                            depth++;
                            emit(em ? EventType.EM_BEGIN : EventType.STRONG_BEGIN, offset);
                        }
                        i += width;
                        break;
                    }

                    case '^':
                        i = tcy(f, i, offset);
                        break;

                    case '{': {
                        int next = nameEnd(s, n, i + 1);
                        if (next == 0) {
                            i = ruby(f, i, offset);
                            break;
                        }
                        if (emitting) {
                            String name = s.substring(i + 1, next - 1);
                            if (f.isValue()) {
                                emit(EventType.VAR, offset, name);
                            } else {
                                boolean em = (depth > 0 && openEm[0]) || (depth > 1 && openEm[1]);
                                boolean strong = (depth > 0 && !openEm[0]) || (depth > 1 && !openEm[1]);
                                variable(name, i, i == 0 || s.charAt(i - 1) == '\n', em, strong);
                            }
                        }
                        i = next;
                        break;
                    }

                    case '}':
                        throw new Fail(ErrorCode.BRACE, i);

                    default:
                        if (reservedInline(f, i)) throw new Fail(ErrorCode.RESERVED, i);
                        text(s, i, i + 1, offset);
                        i++;
                }
            }
            if (depth > 0) throw new Fail(ErrorCode.EM_UNCLOSED, openAt[depth - 1]);
            if (rangeNames.size() > outer) throw new Fail(ErrorCode.RANGE_UNCLOSED, rangeAts.get(outer));
        }
    }
}
