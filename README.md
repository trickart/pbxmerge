# pbxmerge

`.pbxproj` ファイルの 3-way マージツールです。
Git のカスタムマージドライバーとして登録することで、Xcode プロジェクトファイルのマージコンフリクトを自動解決・対話的に解決できます。

## インストール

```bash
git clone https://github.com/trickart/pbxmerge.git
cd pbxmerge
swift build -c release
cp .build/release/pbxmerge /usr/local/bin/
```

## 使い方

### 直接実行

```bash
pbxmerge <base> <local> <remote> [<merged>]
```

| 引数 | 説明 |
|------|------|
| `base` | 共通の祖先ファイル |
| `local` | 現在のブランチのファイル（`merged` 省略時は上書き出力先） |
| `remote` | マージ対象ブランチのファイル |
| `merged` | 出力先（省略時は `local` を上書き） |

コンフリクトが発生した場合は対話的に解決を求めます:

```
Conflict in AA01 (PBXGroup):
  reason: both modified
  [local]  path = Sources
  [remote] path = src

  (l) Use local  (r) Use remote  (b) Use both  (q) Abort:
```

`b`（Use both）は両辺が dict の場合に選択可能で、配列キーを 3-way マージしつつ取り込みます。

**終了コード:** `0` = 正常終了、`1` = ユーザーが中断、`2` = パース/書き込みエラー

### Git マージドライバーとして登録

```bash
pbxmerge config
```

上記コマンドが出力する設定スニペットを `~/.gitconfig` と `.gitattributes` に追記します:

```ini
# ~/.gitconfig
[merge "pbxproj"]
    name = Xcode project file merge
    driver = pbxmerge %O %A %B %A
    trustExitCode = true

[mergetool "pbxproj"]
    cmd = pbxmerge "$BASE" "$LOCAL" "$REMOTE" "$MERGED"
    trustExitCode = true
```

```
# .gitattributes
*.pbxproj merge=pbxproj
```

登録後は `git merge` / `git rebase` 時に自動でマージドライバーが呼ばれます。
残ったコンフリクトを手動解決する場合は `git mergetool --tool=pbxproj` を使います。

## マージの動作

- **自動解決:** 片方だけが変更したキー・削除・追加はコンフリクトなしで解決
- **配列の 3-way マージ:** `PBXGroup.children` などの配列は挿入位置を保存してマージ（両辺が異なる位置に挿入した場合も順序を維持）
- **UUID 単位の処理:** objects dict 内の各 UUID エントリを独立してマージ
- **出力形式:** Xcode 標準形式（`(isa, uuid)` 順ソート、セクションコメント付き）を維持

## ライセンス

MIT