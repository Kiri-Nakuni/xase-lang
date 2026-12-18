# SPDX-License-Identifier: MIT OR Apache-2.0 OR Zlib
# Copyright (c) 2026 The Xase contributors
# https://github.com/Kiri-Nakuni/xase-lang
#
# LICENSE NOTICE
# [English] Free to use, including in commercial games. Choose any one of the MIT,
#   Apache-2.0, or zlib licenses and follow its terms. If unsure, choose zlib: no
#   credit is required in your game. Do not remove this notice from the source.
# [日本語] 商用のゲームでも無料で使えます。MIT、Apache-2.0、zlib のどれか1つを選び、
#   その条件に従ってください。迷ったら zlib を選べば、ゲーム内のクレジット表記は不要です。
#   ソースコードからこの告知を消さないでください。
# [简体中文] 可免费使用，包括用于商业游戏。请从 MIT、Apache-2.0、zlib 中任选一个许可证，
#   并遵守其条款。如果不确定，可选择 zlib：无需在游戏中署名。请勿从源代码中删除本声明。
# [한국어] 상업용 게임에서도 무료로 사용할 수 있습니다. MIT, Apache-2.0, zlib 중 하나를 골라
#   그 조건을 따라 주세요. 잘 모르겠다면 zlib을 고르세요. 게임 안에 크레딧을 표시하지 않아도
#   됩니다. 소스 코드에서 이 고지를 삭제하지 마세요.
#
# The full license texts prevail over this summary: LICENSE-MIT, LICENSE-APACHE, LICENSE-ZLIB.

"""tests/vectors.txt を作る。

使い方: python3 tests/vectors.py 単体テスト分 残す件数 < 全体 > tests/vectors.txt

「全体」は build/test --vectors 回数 の出力、「単体テスト分」は build/test --vectors 0 の
出力とする。単体テストの入力はすべて残す。乱数の入力は、先頭から「残す件数」だけ残し、
その後ろからは、まだ出ていない結果の形を1つでも含むものだけを残す。
結果の形は、要素の種類の並び(隣り合う2つの組)、状態、エラーの直前の要素などで表す。
"""
import sys


def features(case):
    out, mode, prev, nb, ng, values = set(), None, None, 0, 0, ""
    for line in case:
        t = line.split("\t")
        if t[0] == "V":
            if t[3]:
                values += t[1]
        elif t[0] == "P":
            mode, prev = "P", "start"
        elif t[0] == "S":
            mode, nb, ng = "S", 0, 0
        elif t[0] == "E":
            out.add(("pair", prev, t[1]))
            prev = t[1]
        elif t[0] == "B":
            nb += 1
        elif t[0] == "G":
            ng += 1
        elif t[0] == "R" and mode == "P":
            out.add(("pair", prev, "end"))
            out.add(("page", t[1]))
            out.add(("values", t[1], values))
            if t[1] != "0":
                out.add(("before error", prev, t[1]))
        elif t[0] == "R":
            out.add(("source", t[1], min(nb, 3), min(ng, 4)))
    return out


def main():
    head = open(sys.argv[1], encoding="utf-8", newline="\n").read()
    keep = int(sys.argv[2])
    data = sys.stdin.buffer.read().decode("utf-8")
    if not data.startswith(head):
        sys.exit("vectors.py: 全体の先頭が単体テスト分と一致しない")
    out = sys.stdout.buffer
    out.write(head.encode("utf-8"))

    # 乱数の入力は、どれも変数 x の行から始まる
    seen, case, count = set(), [], 0

    def flush():
        nonlocal count
        if not case:
            return
        f = features(case)
        if count < keep or not f <= seen:
            out.write(("\n".join(case) + "\n").encode("utf-8"))
        seen.update(f)
        count += 1

    for line in data[len(head):].split("\n"):
        if line.startswith("V\tx\t"):
            flush()
            case = []
        if line:
            case.append(line)
    flush()


main()
