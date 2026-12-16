# Xase

Xase(phase と読む)は、ゲームの台詞や地の文を Markdown の原稿に書き、キーで引けるようにする言語です。分岐や演出は持たず、本文だけを扱います。

- [マニュアル](manual.md): 書き方と使い方
- [仕様](spec.md): 規則(v0.2.0)
- `src/`: 参照実装の中核。C99、動的なメモリー確保なし
- `cli/`: `xase` コマンド

```sh
make
make test
```

`make test` には、AddressSanitizer を使える C コンパイラーと Python 3 が要ります。

## ライセンス

[MIT](LICENSE-MIT)、[Apache-2.0](LICENSE-APACHE)、[zlib](LICENSE-ZLIB) のうち、好きなものを選べます。

SPDX-License-Identifier: `MIT OR Apache-2.0 OR Zlib`
