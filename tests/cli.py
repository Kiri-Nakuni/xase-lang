# SPDX-License-Identifier: MIT OR Apache-2.0 OR Zlib
"""CLI のテスト。仕様 5.1 の性質は、乱数で作った原稿でも確かめる。"""
import json, os, random, subprocess, sys, tempfile

XASE = os.path.abspath(sys.argv[1])
BOM = "﻿"
n = 0


def run(*args):
    p = subprocess.run([XASE, *args], capture_output=True,
                       env={**os.environ, "ASAN_OPTIONS": "detect_leaks=0"})  # 終了時の回収は OS に任せている
    assert p.returncode in (0, 1, 2), (args, p.returncode, p.stderr.decode())
    return p.returncode, p.stdout, p.stderr.decode()


def check(c, *info):
    global n
    n += 1
    if not c:
        print("失敗:", *info)
        sys.exit(1)


class Dir:
    def __init__(self, files):
        self.t = tempfile.TemporaryDirectory()
        self.paths = []
        for name, s in files.items():
            p = os.path.join(self.t.name, name)
            with open(p, "wb") as f:
                f.write(s.encode() if isinstance(s, str) else s)
            self.paths.append(p)

    def path(self, name):
        return os.path.join(self.t.name, name)


def block(key, body):
    return f"```xase {key}\n{body}{chr(10) if body else ''}```\n"


BASE = ("# 章\n\n## ここで友人が話す\n\n窓の方を向く。\n\n" + block("main E1", "鍵が開いている。\n\n{抽斗|ひきだし}と{date.C}")
        + "\n" + "C1のト書き。\n\n" + block("main C1", "はい"))

# --- tangle と JSON ---
d = Dir({"100-a.xase.md": BASE, "900-b.xase.md": block("main  C1", "いいえ") + block("new", "")})
c, out, err = run("tangle", *reversed(d.paths))
check(c == 0 and out.decode() == block("main E1", "鍵が開いている。\n\n{抽斗|ひきだし}と{date.C}") + "\n"
      + block("main C1", "いいえ") + "\n" + block("new", ""), out.decode(), err)
c, out, _ = run("tangle", "--json", *d.paths)
j = json.loads(out)
check([e["key"] for e in j["entries"]] == [["main", "E1"], ["main", "C1"], ["new"]], j)
check(j["entries"][0]["source"] == {"file": "100-a.xase.md", "line": 7}, j)
check(j["entries"][0]["body"] == "鍵が開いている。\n\n{抽斗|ひきだし}と{date.C}", j)

# --- 仕様 6.2 の例 ---
d = Dir({"1.xase.md": block("k", "鍵が開いている。\n\n{抽斗|ひきだし}のメモには {date.C} と\n書いて*あ\\s{q}る*\\e{q}^53^{u}") + block("e", ""),
         "v.txt": "# 注釈\ndate.C=1020\n"})
c, out, _ = run("parse", "--vars", d.paths[1], "k", d.paths[0])
check(json.loads(out) == [
    [{"type": "text", "value": "鍵が開いている。"}],
    [{"type": "ruby", "pairs": [["抽斗", "ひきだし"]]}, {"type": "text", "value": "のメモには 1020 と"},
     {"type": "break"}, {"type": "text", "value": "書いて"},
     {"type": "em", "children": [{"type": "text", "value": "あ"}, {"type": "start", "name": "q"},
                                 {"type": "text", "value": "る"}]},
     {"type": "end", "name": "q"}, {"type": "tcy", "value": "53"}, {"type": "var", "name": "u"}]], out.decode())
check(json.loads(run("parse", "e", d.paths[0])[1]) == [[]])

# --- check ---
d = Dir({"1.xase.md": block("a", "{x}\\s{slow}あ\\e{slow}\n\n{漢字|か|ん|じ}{y}") + block("b", ""),
         "v": "x=*sugo\n", "r": "fast\n", "k": "a\nc  d\n"})
args = ["--vars", d.path("v"), "--ranges", d.path("r"), "--keys", d.path("k"), d.paths[0]]
c, _, err = run("check", *args)
for w in (":2: 警告: 値が閉じていない", ":2: 警告: 一覧にない範囲: slow", ":4: 警告: 読みの数", ":4: 警告: 一覧にない変数: y",
          "未執筆: c  d", "未使用のキー: b", "エラー 0、警告 6"):
    check(w in err, w, err)
check(c == 0)
check(run("check", "--strict", *args)[0] == 1)
check(run("check", "--strict", d.paths[0])[0] == 1)  # ルビの数
d = Dir({"1.xase.md": block("a", ""), "k": "b\n", "k2": "# 空\n"})
check(run("check", "--strict", "--keys", d.path("k2"), d.paths[0])[0] == 0)  # 未使用だけなら成功
check(run("check", "--strict", "--keys", d.path("k"), d.paths[0])[0] == 1)

# --- 誤り ---
for s, line in ((block("a", "x\n\n*y"), 4), (block("a", "") + block("a", ""), 3), ("```text\nx\n", 1), (b"a\n\xff", 2)):
    d = Dir({"1.xase.md": s})
    for cmd in ("check", "tangle", "tie", "list"):
        c, out, err = run(cmd, d.paths[0])
        check(c == 1 and out == b"" and f"1.xase.md:{line}: エラー" in err, cmd, s, err)
d = Dir({"1.md": ""})
check(run("check", d.paths[0])[0] == 1)
check(run("check", d.path("none.xase.md"))[0] == 1)
for a in ([], ["x"], ["tangle"], ["tangle", "-z", "a"], ["tie", "-o"], ["show", "a"]):
    check(run(*a)[0] == 2, a)

# --- -o は上書きしない ---
d = Dir({"1.xase.md": BASE})
check(run("tie", "-o", d.path("o.xase.md"), d.paths[0])[0] == 0)
check(open(d.path("o.xase.md"), encoding="utf-8").read() == BASE)
check(run("tie", "-o", d.paths[0], d.paths[0])[0] == 1)
check(open(d.paths[0], encoding="utf-8").read() == BASE)

# --- show, list, overrides ---
d = Dir({"1.xase.md": BASE, "2.xase.md": block("main C1", "二")})
check(run("show", "main   C1", *d.paths)[1].decode() == "二\n")
check(run("show", "none", *d.paths)[0] == 1)
check("main C1\t" + d.paths[1] + ":1\n" in run("list", *d.paths)[1].decode())
check("main C1\n  旧稿  " in run("overrides", *d.paths)[1].decode())

# --- tie: レビューで見つかった問題 ---
d = Dir({"1.xase.md": BASE, "2.xase.md": BOM + block("main E1", "直し") + "\nなぜ直したか。\n\n" + block("main C1", "直しC")})
c, out, err = run("tie", *d.paths)
out = out.decode()
check("C1のト書き。" in out and "窓の方を向く。" in out and "なぜ直したか" not in out and BOM not in out, out)
check("2.xase.md:5: 出力に残りません: 付記" in err and "1.xase.md:7: 出力に残りません: 旧稿" in err, err)
d = Dir({"1.xase.md": BASE, "2.xase.md": "# 別\n\nメモ\n\n### 話す\n\n床を見る。\n\n" + block("main E1", "直し")})
c, out, err = run("tie", *d.paths)
out = out.decode()
check("## ここで友人が話す\n\n床を見る。\n\n```xase main E1\n直し\n" in out and "窓" not in out, out)
for w in ("2.xase.md:1: 出力に残りません: 見出しより前のメモ", "2.xase.md:5: 出力に残りません: 見出し", "1.xase.md:5: 出力に残りません: 付記"):
    check(w in err, w, err)


# --- tie: 仕様 5.1 の性質 ---
def memo(r, tag):
    return r.choice(["", "\n", f"{tag}\n", f"\n{tag}\n\n", f"# {tag}\n", f"\n## {tag}\n\n{tag}の付記\n\n", f"\n### {tag}\n",
                     f"```text\n# {tag}\n```xase no\n```\n", f"~~~\n{tag}\n~~~\n", f"  {tag}\n  \n"])


def source(r, tag):
    s, used = "", set()
    for i in range(r.randrange(5)):
        s += "".join(memo(r, f"{tag}m{i}{k}") for k in range(r.randrange(3)))
        key = r.choice(["a", "b", "c  1", "c 1", "d"])
        if " ".join(key.split()) in used:
            continue
        used.add(" ".join(key.split()))
        s += block(key, r.choice(["", "\n", f"{tag}{i}", f"{tag}{i}\n\n{{漢|かん}}", "\n\nx\n\n"]))
    s += r.choice(["", memo(r, tag + "t")])
    if r.random() < .3 and s.endswith("\n"):
        s = s[:-1]
    if r.random() < .2:
        s = s.replace("\n", "\r\n")
    return (BOM if r.random() < .2 else "") + s


r = random.Random(1)
for i in range(600):
    files = {f"{k}00.xase.md": source(r, f"{k}_") for k in range(1, 1 + r.randrange(1, 5))}
    d = Dir(files)
    c, tied, err = run("tie", *d.paths)
    check(c == 0, files, err)
    if len(files) == 1:
        check(tied == list(files.values())[0].encode(), files, tied)
    t = Dir({"1.xase.md": tied})
    a, b = run("tangle", *d.paths), run("tangle", *t.paths)
    check(a[0] == b[0] == 0 and a[1] == b[1], files, tied.decode(), b[2])
    g = Dir({"1.xase.md": a[1]})
    check(run("tangle", *g.paths)[1] == a[1], "tangle の再適用")
    z = run("tie", *t.paths)
    check(z[1] == tied, "tie の再適用", files, tied, z)
    # 消えたメモは報告される。消えた行数と、残ったか報告されたかを行ごとに見る
    reported = {}
    for l in err.splitlines():
        p, line = l.split(": ")[0].rsplit(":", 1)
        reported.setdefault(os.path.basename(p), []).append(int(line))
    for name, s in files.items():
        for m, l in enumerate(s.splitlines(), 1):
            if name[0] + "_m" in l and l.strip(BOM).strip() not in tied.decode():
                check(any(x <= m for x in reported.get(name, [])), "報告漏れ", name, m, l, err)

print(f"cli: {n} 件成功")
