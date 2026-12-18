# Xase マニュアル

Xase(phase と読む)は、ゲームの台詞や地の文を Markdown の原稿に書き、キーで引けるようにする言語です。細かな規則は[仕様](spec.md)にあります。

`make` を実行すると、`build/xase` にコマンドができます。以下では `xase` と書きます。

## 最初の原稿

`100-main.xase.md` というファイルを作ります。

`````md
# 第1章

友人は窓の方を向いたまま話す。

```xase ch1 friend 001
鍵が開いている。
君が開けたの?

……そう。
```
`````

- ` ```xase ` で始まるブロックだけがゲームに渡ります。見出しやト書きはメモなので、何を書いても構いません。
- 開始行の `ch1 friend 001` がキーです。
- 空行でページが変わり、普通の改行は同じページに残ります。この例は2ページです。

## キーの付け方

キーは、空白で区切った英数字の並びです。何語にするか、それぞれが何を指すかは、ゲームを作る側が決めます。

迷ったら、`<シーンID> <話者ID> <会話ID>` の3語にするのがおすすめです。上の例なら、シーン `ch1` で `friend` が話す `001` 番です。こうしておくと、ゲーム側で話者名やボイスをキーから引けます。ただし、これは付け方の一例で、Xase が語の意味を解釈することはありません。

## 文中の記法

| 書き方 | 意味 |
|---|---|
| `{抽斗\|ひきだし}` | ルビ |
| `{電子\|でん\|し}` | 1文字ごとのルビ |
| `*文字*` / `**文字**` | 強調 / 強い強調 |
| `^53^` | 縦中横 |
| `{name}` | 変数 |
| `\s{slow}文字\e{slow}` | 名前付き範囲 |

表の中の `\|` は表示の都合です。原稿では `|` と書きます。

記号をそのまま出したいときは、前に `\` を付けます(`\*`、`\{`)。見出しや箇条書きなど、ほかの Markdown は本文では使えず、書くとエラーになります。

### 文字の速さや揺れを変える

Xase には速度の記法がありません。代わりに、範囲に名前を付けます。

```
それは、\s{slow}本当に\e{slow}あなたの字ですか。
```

`slow` で何をするかは、ゲーム側で決めます。`\s{wait}\e{wait}` のように中身を空にすれば、文中でクリックを待つ位置を示す印としても使えます。

## 変数

`{name}` の値は、表示するときにゲームが渡します。値の中でも、ルビや強調を使えます。

ただし、値の中で始めた強調やルビは、同じ値の中で閉じる必要があります。`*sugo` のように閉じていない値は、記号も含めて文字どおりに表示され、ゲームに警告が返ります。値の前後にある本文の表示が崩れることはありません。

**プレイヤーが入力した文字列は、「文字どおり」と指定して渡してください。** 指定しないと、`*sugo*` という名前から `*` が消えて強調になります。

ルビ付きの名前は、次のように書けます。`name.ruby` が空なら、ルビなしで表示されます。

```
{{name}|{name.ruby}}は振り返った。
```

## 書いた台詞を直す

元の原稿を直接直しても、別のファイルに同じキーで書き直しても構いません。ファイルは名前の順に読まれ、同じキーがあれば、後から読まれたほうが使われます。

`````md
## 第1章の直し

窓ではなく、床を見ている。

```xase ch1 friend 001
鍵は閉まっている。
```
`````

これを `900-edit.xase.md` に書けば、`100-main.xase.md` の `ch1 friend 001` は、全ページがこの内容に置き換わります。

- **無言にする**: 同じキーで、中身のないブロックを書きます。
- **一時的に外す**: HTML コメントで囲んでも無効になりません。別のコードブロックで囲むか、開始行の `xase` を消します。
- **ト書きも差し替える**: 上の例のように、見出しを付けてその下に書きます。見出しがないと、後で tie したときに元のト書きのほうが残ります。

## 検査する

```sh
xase check scenario/*.xase.md
```

提出前には、使ってよい名前とキーの一覧も渡して、厳しく検査します。

```sh
xase check --strict --keys keys.txt --vars vars.txt --ranges ranges.txt scenario/*.xase.md
```

一覧は1行に1つ書きます。空行と `#` で始まる行は無視されます。

```
# vars.txt
name=太郎
name.ruby=たろう
date.C
```

`=` の後に値の例を書くと、その値を入れたときの誤りも調べます。`--keys` を渡すと、まだ書いていないキーと、使われていないキーが分かります。

## なぜ tangle と tie があるのか

シナリオは、書き手が読むものであると同時に、ゲームが読むデータでもあります。書き手はト書きや制作メモも残したいのに、ゲームに要るのは本文だけです。そこで、原稿から2種類の出力を作ります。

| | 読む相手 | 残すもの |
|---|---|---|
| tangle | ゲーム | 採用された本文だけ |
| tie | 人 | 採用された本文と、見出しやト書き |

**tangle があると、原稿を安心して消せます。** ゲームは tangle の出力しか見ないので、そこに出ないものには依存できません。「使っていないようだが、消すと何かが壊れるかもしれない」という理由で、古い文章を残し続ける必要がなくなります。

**tie があると、修正を別のファイルに気軽に書けます。** 後のファイルで上書きする仕組みだけでは、直すたびにファイルが増え、最新の全文を通して読めるファイルがなくなります。tie を使えばいつでも一つのファイルにまとめられるので、次のような書き方ができます。

- **全文を開かずに直す**: 台詞を一つ変えるために、長い原稿を読み返す必要はありません。キーと新しい本文だけを書いたファイルを追加します。
- **分担して書く**: 各自が自分のファイルに修正を書けば、同じファイルを同時に編集して衝突することがありません。区切りのよいところで tie します。
- **パッチとして渡す**: 修正は独立したファイルなので、それだけを送ったり、取り除いて元に戻したりできます。
- **翻訳を追加する**: 訳した本文を同じキーで書けば、元の原稿を書き換えずに差し替えられます。ゲームが追加のファイルを読むようにしておけば、有志も翻訳を作れます([方法](#翻訳やパッチを後から読ませる))。

分担するときは、2人が同じキーを直していないかに注意してください。編集の衝突としては検出されず、ファイル名の順で後のほうが警告なしに使われます。tie の前に `xase overrides` で、どのキーが重なっているかを確かめてください。

## ゲームに渡す: tangle

```sh
xase tangle -o build/scenario.xase.md scenario/*.xase.md
xase tangle --json -o build/scenario.json scenario/*.xase.md
```

上書きを解決し、本文だけを取り出します。**ゲームには、この出力だけを渡してください。** 原稿は製品に入れません。

原稿のどこかを消してよいか迷ったら、消す前と後の tangle の出力を比べてください。同じなら、ゲームには影響しません。

## 修正を一つにまとめる: tie

修正用のファイルが増えたら、一つにまとめます。

```sh
xase tie -o tied/100-main.xase.md scenario/*.xase.md
```

見出しとト書きは残り、上書きされた古い本文は取り除かれます。出力に残らなかったものは一覧で表示されます。内容を確かめてから、元の原稿をこのファイルに差し替えてください。tie の前後で、tangle の出力は変わりません。

使われなくなったキーは、tie では消えません。`check --keys` で見つけて、手で消してください。

## そのほかのコマンド

| コマンド | 内容 |
|---|---|
| `xase list ファイル...` | 採用されたキーと出典の一覧 |
| `xase show "ch1 friend 001" ファイル...` | 1つのキーの本文と出典 |
| `xase overrides ファイル...` | 上書き関係の一覧 |
| `xase parse "ch1 friend 001" ファイル...` | 解析結果を JSON で表示 |

終了コードは、成功が 0、検査や読み書きの失敗が 1、引数の誤りが 2 です。`-o` は既存のファイルを上書きしません。

## C から使う

ゲームに組み込むのは `c/xase.c` と `c/xase.h` だけです。動的なメモリー確保をしないので、マイコンにも組み込めるように作ってあります(実機では未確認)。

次の例は、tangle の出力からキーを探し、ページごとに表示します。

```c
#include <stdio.h>
#include <string.h>
#include "xase.h"

static xase_str str(const char *s)
{
    xase_str r;
    r.p = s;
    r.n = strlen(s);
    return r;
}

/* 変数の値を返す。プレイヤーの入力は XASE_LITERAL で渡す。 */
static xase_value lookup(void *user, xase_str name, xase_str *value)
{
    if (name.n == 4 && memcmp(name.p, "name", 4) == 0) {
        *value = str((const char *)user);
        return XASE_LITERAL;
    }
    return XASE_UNDEFINED;
}

/* 要素が順に渡される。ここで文字を描いたり、範囲に演出を付けたりする。 */
static bool draw(void *user, const xase_event *ev)
{
    (void)user;
    switch (ev->type) {
    case XASE_TEXT:         printf("%.*s", (int)ev->text.n, ev->text.p); break;
    case XASE_VAR:          printf("{%.*s}", (int)ev->text.n, ev->text.p); break;
    case XASE_BREAK:        printf("\n"); break;
    case XASE_RUBY_READING: printf("("); break;
    case XASE_RUBY_NEXT:
    case XASE_RUBY_END:     printf(")"); break;
    default: break;
    }
    return true;
}

int show(const char *scenario, const char *key, char *player)
{
    xase_block b;
    xase_pages pages;
    xase_str page;

    if (xase_find(str(scenario), str(key), &b) != XASE_OK) return 1;
    xase_pages_init(&pages, b.body);
    while (xase_page_next(&pages, &page)) {
        if (xase_parse_page(page, lookup, player, draw, NULL, NULL) != XASE_OK) return 1;
        printf("\n---\n");
    }
    return 0;
}
```

- `draw` に渡される文字列は NUL 終端ではなく、原稿や値の一部を指します。表示し終わるまで、元の文字列を解放したり書き換えたりしないでください。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 原稿に誤りがあるページでは、`draw` は一度も呼ばれません。
- `xase_find` は先頭から順に探します。キーが多いときは、起動時に `xase_scan_next` で全ブロックを読み、位置を控えておいてください。

### 翻訳やパッチを後から読ませる

発売後の翻訳やパッチは、ゲームに同梱した原稿と結合しなくても使えます。追加のファイルを先に探し、なければ同梱の原稿を探します。

```c
/* files は優先する順に並べる。例: 翻訳、同梱の原稿 */
xase_status find_text(const xase_str *files, size_t n, xase_str key, xase_block *out)
{
    size_t i;
    for (i = 0; i < n; i++)
        if (xase_find(files[i], key, out) == XASE_OK) return XASE_OK;
    return XASE_END;
}
```

訳していないキーは元の言語で表示されるので、途中まででも遊べます。

- 翻訳やパッチを作る人には、配布する前に `xase check` を実行し、`xase tangle` の出力を配布してもらってください。
- 検査していないファイルが使われることもあります。`xase_parse_page` がエラーを返したら、同梱の原稿の同じキーを表示すると安全です。
- 翻訳者には tangle の出力を渡してください。訳す本文とキーがそろっています。前後の状況も伝えたいなら tie の出力を渡します。ト書きや制作メモも見えるので、渡す前に内容を確かめてください。

## C# から使う

`csharp/Xase.cs` を、Unity なら `Assets` の下に、ほかの .NET ならプロジェクトに入れます。ほかのファイルやネイティブライブラリーは要りません。C# 7.2 以降と .NET Standard 2.1 でコンパイルできます(Unity の中での動作と IL2CPP は未確認)。

次の例は、tangle の出力を読み込み、TextMesh Pro のタグを付けた文字列をページごとに作ります。本文の `<` は、タグとして読まれないように `<noparse>` で囲みます。

```csharp
using System.Collections.Generic;
using System.Text;
using Xase;

public sealed class Dialogue
{
    private readonly XaseScenario scenario;
    private readonly string player;

    // source は tangle の出力。Unity なら TextAsset の text を渡す。
    public Dialogue(string source, string player)
    {
        scenario = XaseScenario.Load(source);
        this.player = player;
    }

    // 変数の値を返す。プレイヤーの入力は Literal で渡す。
    private XaseValue Lookup(string name) =>
        name == "name" ? XaseValue.Literal(player) : XaseValue.Undefined;

    public List<string> Pages(string key)
    {
        var pages = new List<string>();
        if (!scenario.TryGet(key, out string body)) return pages; // 未執筆
        foreach (string page in XaseText.SplitPages(body))
        {
            var sb = new StringBuilder();
            foreach (XaseEvent e in XaseText.ParsePage(page, Lookup))
            {
                switch (e.Type)
                {
                    case XaseEventType.Text:        sb.Append(e.Text.Replace("<", "<noparse><</noparse>")); break;
                    case XaseEventType.Var:         sb.Append('{').Append(e.Text).Append('}'); break;
                    case XaseEventType.Break:       sb.Append('\n'); break;
                    case XaseEventType.StrongBegin: sb.Append("<b>"); break;
                    case XaseEventType.StrongEnd:   sb.Append("</b>"); break;
                    case XaseEventType.RubyReading: sb.Append('('); break;
                    case XaseEventType.RubyNext:
                    case XaseEventType.RubyEnd:     sb.Append(')'); break;
                }
            }
            pages.Add(sb.ToString());
        }
        return pages;
    }
}
```

- 原稿や本文に誤りがあると `XaseException` が投げられます。例外を使いたくないときは、`XaseText.TryParsePage` で誤りの種類を受け取れます。
- Unity はファイル名の最後の拡張子で種類を決めるので、`.xase.md` のまま `TextAsset` として読み込めます。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 検査、tangle、tie はできません。`xase` コマンドを使ってください。

## TypeScript から使う

`ts/xase.ts` をプロジェクトに入れます。npm の依存パッケージは要りません。ブラウザーでも Node.js でも使えます。

次の例は、tangle の出力からキーを探し、ページごとに HTML の要素を作ります。

```ts
import { Scenario, parsePage, splitPages } from "./xase";
import type { Value } from "./xase";

export function render(source: string, key: string, player: string): HTMLElement[] {
  // 変数の値を返す。プレイヤーの入力は literal で渡す。
  const lookup = (name: string): Value => (name === "name" ? { literal: player } : undefined);

  const body = new Scenario(source).get(key);
  if (body === undefined) return []; // 未執筆
  return splitPages(body).map((page) => {
    const root = document.createElement("p");
    let at: HTMLElement = root;
    const open = (tag: string) => { at = at.appendChild(document.createElement(tag)); };
    const close = () => { at = at.parentElement!; };
    for (const e of parsePage(page, lookup)) {
      switch (e.type) {
        case "text": at.append(e.text); break;
        case "var": at.append(`{${e.text}}`); break;
        case "break": open("br"); close(); break;
        case "em-begin": open("em"); break;
        case "strong-begin": open("strong"); break;
        case "ruby-begin": open("ruby"); break;
        case "ruby-reading": open("rt"); break;
        case "ruby-next": close(); break;
        case "ruby-end": close(); close(); break;
        case "em-end":
        case "strong-end": close(); break;
      }
    }
    return root;
  });
}
```

- 原稿や本文に誤りがあると `XaseError` が投げられます。本文の誤りを例外にしたくないときは `tryParsePage` を使います。
- `Scenario` は読み込むたびに原稿全体を調べます。実際のゲームでは、一度作ったものを使い回してください。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 検査、tangle、tie はできません。`xase` コマンドを使ってください。

## Lua から使う

`lua/xase.lua` をプロジェクトに入れます。Lua 5.1 から 5.4、LuaJIT、Luau(Roblox)で動きます。Roblox では、中身を ModuleScript に貼り付けて `require` してください。

次の例は、tangle の出力からキーを探し、ページごとに文字列を作ります。ルビは括弧で表します。

```lua
local xase = require("xase")

-- source は tangle の出力
local function pages(source, key, player)
  local scenario, err, line = xase.load(source)
  if not scenario then error("原稿の誤り: " .. err .. "(" .. line .. "行目)") end
  local body = scenario:get(key)
  if body == nil then return {} end -- 未執筆

  -- 変数の値を返す。プレイヤーの入力は literal で渡す。
  local function lookup(name)
    if name == "name" then return { literal = player } end
    return nil
  end

  local result = {}
  for _, page in ipairs(xase.split_pages(body)) do
    local events, code, offset = xase.parse_page(page, lookup)
    if not events then error("本文の誤り: " .. code .. "(" .. offset .. "バイト目)") end
    local out = {}
    for _, e in ipairs(events) do
      if e.type == "text" then out[#out + 1] = e.text
      elseif e.type == "var" then out[#out + 1] = "{" .. e.text .. "}"
      elseif e.type == "break" then out[#out + 1] = "\n"
      elseif e.type == "ruby-reading" then out[#out + 1] = "("
      elseif e.type == "ruby-next" or e.type == "ruby-end" then out[#out + 1] = ")"
      end
    end
    result[#result + 1] = table.concat(out)
  end
  return result
end
```

- 誤りがあると、`xase.load` と `xase.parse_page` は `nil`、誤りの種類、位置を返します。例外は投げません。
- 位置はバイト単位で、1 から数えます。`string.sub` にそのまま使えます。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 検査、tangle、tie はできません。`xase` コマンドを使ってください。

## Java から使う

`java/Xase.java` をプロジェクトに入れます。Java 8 以降で動くので、Android や libGDX でも使えます。パッケージは `io.github.kirinakuni.xase` です。別のパッケージに置くときは、ファイル先頭の `package` を書き換えてください。

次の例は、tangle の出力からキーを探し、ページごとに文字列を作ります。ルビは括弧で表します。

```java
import io.github.kirinakuni.xase.Xase;
import java.util.ArrayList;
import java.util.List;

public final class Dialogue {
    private final Xase.Scenario scenario;
    private final String player;

    // source は tangle の出力
    public Dialogue(String source, String player) {
        this.scenario = Xase.Scenario.load(source);
        this.player = player;
    }

    // 変数の値を返す。プレイヤーの入力は literal で渡す。
    private Xase.Value lookup(String name) {
        return name.equals("name") ? Xase.Value.literal(player) : null;
    }

    public List<String> pages(String key) {
        List<String> pages = new ArrayList<>();
        String body = scenario.get(key);
        if (body == null) return pages; // 未執筆
        for (String page : Xase.splitPages(body)) {
            StringBuilder sb = new StringBuilder();
            for (Xase.Event e : Xase.parsePage(page, this::lookup)) {
                switch (e.type()) {
                    case TEXT: sb.append(e.text()); break;
                    case VAR: sb.append('{').append(e.text()).append('}'); break;
                    case BREAK: sb.append('\n'); break;
                    case RUBY_READING: sb.append('('); break;
                    case RUBY_NEXT:
                    case RUBY_END: sb.append(')'); break;
                    default: break;
                }
            }
            pages.add(sb.toString());
        }
        return pages;
    }
}
```

- 原稿や本文に誤りがあると `Xase.XaseException` が投げられます。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 検査、tangle、tie はできません。`xase` コマンドを使ってください。

## Gleam から使う

`gleam/` が Gleam のパッケージです。依存は `gleam_stdlib` だけです。Erlang(BEAM)と JavaScript のどちらにも出力できるように書いてありますが、確かめたのは JavaScript への出力だけです。

次の例は、tangle の出力からキーを探し、ページごとに文字列を作ります。ルビは括弧で表します。

```gleam
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import xase

/// source は tangle の出力
pub fn pages(source: String, key: String, player: String) -> List(String) {
  // 変数の値を返す。プレイヤーの入力は Literal で渡す。
  let lookup = fn(name) -> Option(xase.Value) {
    case name {
      "name" -> Some(xase.Literal(player))
      _ -> None
    }
  }
  let body = {
    use scenario <- result.try(result.replace_error(xase.load(source), Nil))
    xase.get(scenario, key)
  }
  case body {
    Error(Nil) -> []
    Ok(body) -> {
      use page <- list.map(xase.split_pages(body))
      case xase.parse_page(page, lookup) {
        Error(_) -> ""
        Ok(events) ->
          events
          |> list.map(fn(e) {
            case e.kind {
              xase.Text -> e.text
              xase.Var -> "{" <> e.text <> "}"
              xase.Break -> "\n"
              xase.RubyReading -> "("
              xase.RubyNext | xase.RubyEnd -> ")"
              _ -> ""
            }
          })
          |> string.concat
      }
    }
  }
}
```

- 誤りは `Result` で返します。原稿の誤りは `SourceError`(行番号つき)、本文の誤りは `PageError`(バイト単位の位置つき)です。
- 位置は、出力先によらずバイト単位で、0 から数えます。
- 1ページを解析している間、同じ変数には同じ値を返してください。
- 2行ほどのページの解析に、JavaScript への出力で約 0.4 ミリ秒かかります。ほかの言語の実装より遅いので、1フレームに何ページも解析する使い方には向きません。
- 検査、tangle、tie はできません。`xase` コマンドを使ってください。
