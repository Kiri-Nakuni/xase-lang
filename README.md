# Xase

Xase(phase と読む)は、ゲームの台詞や地の文を Markdown の原稿に書き、キーで引けるようにする言語です。分岐や演出は持たず、本文だけを扱います。

- [マニュアル](docs/manual.md): 書き方と使い方
- [仕様](docs/spec.md): 規則(v0.2.0)
- `c/`: 参照実装の中核。C99、動的なメモリー確保なし
- `csharp/`: C# の実装。Unity でも使えるよう、1ファイルにまとめてある
- `ts/`: TypeScript の実装。依存パッケージなしの1ファイル
- `lua/`: Lua の実装。Lua 5.1〜5.4、LuaJIT、Luau で動く1ファイル
- `java/`: Java の実装。Java 8 以降で動く1ファイル
- `gleam/`: Gleam の実装。JavaScript への出力でだけ確かめてあり、Erlang(BEAM)では未確認
- `asm/`: 中核を x86-64 のアセンブリで手書きしたもの。`c/xase.c` の代わりにリンクして使う。Linux(System V 呼び出し規約)専用
- `cli/`: `xase` コマンド
- `tests/vectors.txt`: 照合用のベクトル。移植した実装が参照実装と同じ結果を返すかを、これで確かめる。形式は[仕様](docs/spec.md)の付録 B、文法は付録 A

```sh
make
make test
```

`make test` には、AddressSanitizer を使える C コンパイラーと Python 3 が要ります。ほかの言語の実装は、`tests/vectors.txt` と同じ結果になるかを調べます。`make test-csharp` には .NET SDK 10、`make test-ts` には Node.js 22.18 以降、`make test-lua` には Lua の処理系(入っているものすべてで調べます)、`make test-java` には JDK、`make test-gleam` には Gleam と Node.js が要ります。`make test-asm` は、x86-64 の Linux で、アセンブリ版に C と CLI のテストを回し、照合用の出力が C 版と同じことと、入力の外を読まないことを調べます。

参照実装の解析結果を変えたら、`make vectors` で `tests/vectors.txt` を作り直します。`make test` は、このファイルが古くなっていないかも調べます。

## ライセンス

商用のゲームでも無料で使えます。[MIT](LICENSE-MIT)、[Apache-2.0](LICENSE-APACHE)、[zlib](LICENSE-ZLIB) のうち、どれか1つを選び、その条件に従ってください。3つすべてに従う必要はありません。

迷ったら zlib を選んでください。ゲームに組み込むときの条件は次のとおりです。

- ゲーム内や説明書へのクレジット表記は不要です(書いてもらえるとうれしいです)。
- 自分が Xase を作ったと偽らないでください。
- Xase のソースコードを配るときは、ライセンスの告知を残し、書き換えた場合はそのことを明記してください。

これは要約です。正確な条件は各ライセンスの本文を見てください。

SPDX-License-Identifier: `MIT OR Apache-2.0 OR Zlib`
