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

"""Luau の CLI は標準入力を読めないので、照合用の入力を Luau のモジュールにする。"""
import sys

data = sys.stdin.read()
level = 1
while "]" + "=" * level + "]" in data:
    level += 1
sys.stdout.write(f"return [{'=' * level}[\n{data}]{'=' * level}]\n")
