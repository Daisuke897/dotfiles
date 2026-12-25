---
name: mac-storage-cleanup
description: この Mac の空き容量を調査して安全に減らす手順。「ストレージ / ディスクの空きが少ない」「容量を空けたい」「掃除したい」「No space left on device」などの相談では、ツール名が出ていなくても必ず使う。Docker/Colima、Claude ジョブ、Copilot CLI、uv、Homebrew が主な対象。
---

# Mac のストレージ掃除

流れは「測る → 中身を確かめる → 分類して提示 → 承認されたものだけ削除 → 実測で報告」。
大きいフォルダがそのまま不要とは限らないので、調査の段階では何も消さない。

## 1. 測る

```sh
df -h /System/Volumes/Data
du -xhd1 ~ 2>/dev/null | sort -rh | head -30
```

上位は `du -xhd2` で掘り下げる。

## 2. よく溜まる場所

| 場所 | 確認方法 | 削除方法 | 注意 |
|---|---|---|---|
| `~/.colima` | `docker system df`、`docker images` | `docker image prune -af`、`docker builder prune -af`、続けて `colima ssh -- sudo fstrim -av` | fstrim をしないと Mac 側の空きが増えない。ローカルで作ったイメージは Dockerfile がないと作り直せない |
| `~/.claude/jobs/*/tmp` | 各 `state.json` の `state`、`name`、`updatedAt` | `tmp` 内を削除 | 完了していないジョブは対象外。大きなデータは取得元が残っているか確認する |
| `~/.copilot/pkg` | バージョン別に `du -sh` | 最新以外を削除 | |
| `~/.copilot/session-state` | 各 `workspace.yaml` と `files/` | セッションを削除 | 会話履歴と出力が消えて戻せない。内容を示して判断してもらう |
| `~/.cache/uv` | `du -sh` | `uv cache clean` | 下記参照 |
| Homebrew | `du -sh ~/Library/Caches/Homebrew` | `brew cleanup --prune=all` | |
| `~/Downloads` | 大きいものを列挙 | 利用者が選んだものだけ | 利用者のファイル |

ほかの候補（未調査を含む）: `~/Library/Caches`、`~/Library/Application Support/Code`、`~/develop` の `.venv` や worktree。

## 3. 提示する

次の3つに分けて、サイズと失うものを添える。

- **A**: 再取得や再ビルドで戻せるもの（Docker、各種キャッシュ、旧バージョン）
- **B**: 完了したジョブの作業ファイル
- **C**: 中身を見て判断が必要なもの（会話履歴、ダウンロードしたデータ）

承認は対象ごとに受ける。「A と B」と言われたら、挙がっていないものは消さない。

## 4. 削除するときの注意

- **`rm -rf` が権限設定で禁止されている場合**: `rm -r` や `find -delete` などで代わりに消さない。禁止の意図を回避することになる。実行するコマンドをまとめて渡し、利用者に実行してもらう。`sudo` を含むコマンドも同じ扱いにする。
- **uv のキャッシュがロックされる場合**: Claude Code などが起動した MCP サーバー（`uvx`）が使っている。`--force` やプロセス停止はせず、それらのアプリをすべて終了してから `uv cache clean` を実行してもらう。最初から別ターミナルでの作業として案内すると、300秒のタイムアウト待ちを避けられる。

## 5. 報告する

`du` や `docker system df` の数字は、実際に空く量と一致しないことがある（APFS のファイル共有、イメージのレイヤー共有、仮想ディスク）。削除の前後で `df` を取り、実測値で報告する。実行できなかった項目は、成功した項目と分けて伝える。

## 参考: 2026-12-24 の実績

空きは 7GB から 65GB になった（228GB 中）。

| 場所 | 前 | 後 |
|---|---|---|
| `~/.colima` | 28GB | 3.8GB |
| `~/.claude/jobs` | 21GB | 0.2GB |
| `~/.copilot` の pkg と session-state | 約15GB | 約0.5GB |
| `~/.cache/uv` | 7.9GB | 7.9GB（ロックのため未削除） |

ジョブでは、入力や中間データの大きなファイルを置いた `tmp` だけで 15GB あった。
