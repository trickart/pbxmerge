# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## コマンド

```bash
# ビルド
swift build

# テスト（全件）
swift test

# テスト（スイート絞り込み）
swift test --filter MergeTests
swift test --filter PBXParser
swift test --filter RoundTrip

# CLI 実行
swift run pbxmerge <base> <local> <remote> [<merged>]
swift run pbxmerge config   # .gitconfig / .gitattributes 設定スニペットを表示
```

## アーキテクチャ

### レイヤー構成

```
CLI (Sources/pbxmerge/)
  └─ PBXProjKit (Sources/PBXProjKit/)
       ├─ Raw AST レイヤー  ← マージはここだけを使う
       │    PBXScanner → PBXParser → PBXDocument/PBXNode
       │    PBXEncoder: PBXDocument → String
       │    PBXProj: parse / encode / write の窓口
       └─ Merge/
            PBXMerge.swift  ← 3-way マージロジック
```

### 主要な型（PBXNode.swift）

- `PBXDocument` — ヘッダ文字列 + ルート `PBXDict`
- `PBXNode` — `.string(PBXString)` / `.array(PBXArray)` / `.dict(PBXDict)` の再帰 enum
- `PBXDict.entries: [PBXDictEntry]` — `.pair(key:value:)` / `.comment(String)` / `.blankLine` の混在列
- `PBXString` — `value` + `quoted` + `comment`（`/* ... */` アノテーション）
- `PBXArray.elements: [PBXArrayElement]` — 各要素は `PBXNode` のラッパー

### マージの仕組み（PBXMerge.swift）

公開 API は 2 つ:

```swift
mergePBX(base:local:remote:) -> MergeResult
buildFinalProj(autoMerged:resolutions:) -> PBXProj
```

処理フロー:
1. `objects` dict を UUID ごとに 3-way マージ（真理値表ベース）
2. 両辺が変更した dict エントリはキー単位で深くマージ (`tryDeepMergeDict`)
3. 両辺が変更した配列は `threeWayMergeArray` でアンカー位置を保存しながらマージ
4. 残ったコンフリクトは `MergeConflict` リストとして返す
5. CLI が対話的に解決後、`buildFinalProj` で最終ファイルを生成

`objects` dict の再構築時は `(isa, uuid)` でソートし、`/* Begin XYZ section */` コメントを挿入する。

**設計上の注意:**
- マージは Raw AST レイヤーのみで動作し、Typed レイヤーには依存しない
- `elementsMatch` は UUID の値だけで比較し、コメント（ファイル名）の差異を無視する
- `forceDeepMergeDict` は `tryDeepMergeDict` と異なり nil を返さず、非配列コンフリクトはローカル優先で解決する

### CLI（pbxmerge.swift）

ArgumentParser を使ったサブコマンド構成:
- `merge`（デフォルト）— parse → auto-merge → 対話的解決 → 書き込み
- `config` — git 統合用の設定スニペットを表示

終了コード: `0` = 正常終了（コンフリクトなし/解決済）、`1` = ユーザー中断、`2` = parse/write エラー

### テスト

- `MergeTests.swift` — `makeProj(_:)` ヘルパーで最小 PBXProj 文字列を組み立て、マージ挙動を検証
- `RoundTripTests.swift` — `Tests/Fixtures/OSS/` の 20 件の実ファイルで parse→encode の同一性を検証
- OSS フィクスチャの取得: `Scripts/fetch_fixtures.sh`（gh CLI + jq が必要）
