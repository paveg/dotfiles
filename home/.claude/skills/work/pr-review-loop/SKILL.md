---
name: pr-review-loop
description: Recurring first-pass review of pull requests where the user is directly requested as a reviewer in one GitHub org. Each run finds new or re-requested reviews, measures infra changes with the read-only tools listed in a local tool map, falsifies the verdict with an independent checker, then comments, approves, or asks the user, according to the loop's autonomy stage. Use when started by a schedule (CronCreate, /loop, launchd) with `org=<org>`, or on 「レビューループを回して」「アサインされた PR を一次レビューして」.
---

# PR review loop

ユーザー個人に直接レビュー依頼が来た PR を、一次レビューする。1 回の起動で 1 回分を回して終わる。定期的に起動するのは呼び出し側（CronCreate・`/loop`・launchd）の役目である。

## 引数

| 引数 | 意味 | 既定 |
|---|---|---|
| `org` | 対象の GitHub org。必須 | なし |
| `state` | 状態のディレクトリ。`LOOP.md`・`STATE.md`・`tools.md` を置く | `~/.local/state/pr-review-loop` |
| `stage` | `report-only` / `verify` / `unattended` | `STATE.md` の値 |
| `until` | この日時を過ぎたら、自分を止める（スケジュールを消す） | なし |
| `mode` | `review`（通常）/ `digest`（その日にした投稿と approve の一覧を出す） | `review` |

org 名・リポジトリ名・社内のツールの名前は、この skill に書かない。どれも引数か `state` のファイルから読む。

## 1 回分の流れ

1. `state/LOOP.md`・`state/STATE.md`・`state/tools.md` を読む。`until` を過ぎていれば、スケジュールを消して終わる
2. **対象を探す。** チームへの依頼は含めない
   ```bash
   gh api -X GET search/issues -f q="is:pr is:open archived:false org:${org} user-review-requested:@me" --jq '.items[].html_url'
   ```
3. **やり直すかを決める。** PR の timeline で、自分宛ての最後の `review_requested` が、自分の最後のレビューより後のときだけレビューする。同じ依頼に対して 2 回レビューしない
4. **head を固定する。** 今の head の SHA を記録し、以降はその SHA の差分だけを読む
5. **レビューする**（新しい subagent に任せる。下の「役割」）
6. **反証させる**（別の subagent。下の「役割」）
7. **関門を通す**（下の「関門」）。通ったものだけ、段階に応じて投稿・approve・判断待ちにする
8. 投稿・approve の直前に head をもう一度取る。記録した SHA と違えば、何もせずに次の回へ回す
9. `STATE.md` に 1 行ずつ書き、判断待ちを `tools.md` の通知先に送る

## 役割

- **レビュー役:** 差分・PR の説明・CI・描画の差分（argocd の diff、terraform の plan など）を読み、実測する。判定（approve 候補 / コメント / 判断待ち / 見送り）と、コメントの案を返す
- **反証役:** レビュー役とは別の subagent。できれば別のモデルにする。レビュー役の結論ではなく、差分そのものと意図を渡し、「壊せるところ」を探させる。差分が大きい・削除を含む・説明に無いリソースが動く場合は、pstack の `interrogate` を使う
- 判定を書いた役が、自分の判定を採点しない

## 実測を優先する

- インフラの変更は、`tools.md` にある読み取りの道具で実物を見てから判定する。描画の差分と実物の状態を突き合わせる
- 推測で指摘しない。実測で確かめられなかったことは「確かめられなかったこと」に分けて書くか、出さない
- 試して分かった権限の制約や、代わりの手段は、`STATE.md` の「分かったこと」に足す

## 関門（すべて満たしたときだけ approve 候補にする）

1. required の CI がすべて通っている。pending か失敗が 1 つでもあれば approve しない
2. 差分の種類と大きさ。純粋な追加・タグや image の tag の変更は approve しやすい。説明に無いリソースが消える・作られる、大きな変更、削除は慎重にする（approve せず、反証とコメント）
3. 反証役が、壊せるところを見つけなかった
4. production の破壊的な変更（削除・置き換え・immutable なフィールドの変更）は、自動で approve しない。問題が無いと判断したら、サマリと判断の材料を添えて、ユーザーに approve するかを聞く
5. レビューした head と、approve する時点の head が同じ

### 環境の重み

変更したパス・描画の差分の対象の名前に、次の言葉を含むかで環境を決める。複数に当たるときは、重いほうを採る。

| 環境 | 判定の言葉の例 | 重み |
|---|---|---|
| production | `production`・`prod`・`prd` | 重い |
| staging | `staging`・`stg` | 中 |
| integration・開発 | `integration`・`intg`・`itg`・`sandbox`・`dev` | 軽い |

## 段階

| 段階 | コメント | approve |
|---|---|---|
| `report-only` | 投稿しない。案を `STATE.md` と出力に残す | しない |
| `verify` | 実測で確かめた指摘だけを投稿する | integration・staging の、関門 1〜5 を満たすものだけ。production はすべて判断待ち |
| `unattended` | 同上 | 関門 1〜5 を満たせば、production の破壊的でない変更も approve する。破壊的な変更は判断待ちのまま |

段階を上げるのは、下の段階の関門が実際の誤りを止めた実績があるときだけにする。上げた理由は `STATE.md` の Decisions に書く。

## コメントの書き方

- 言語は PR の説明に合わせる。判別できなければ日本語にする
- 冒頭に `must:` / `nits:` を付ける。must は「直さないと壊れる、または意図を満たさない」ものだけにする
- 指摘には、起こる問題・根拠（実行したコマンドと出力、ファイルと行）・直し方を書く。トレードオフと副作用があれば必ず書く
- 理解しやすくするために、できる限り mermaid の図を添える。ラベルは `"..."` で囲む
- 投稿の前に、pstack の `unslop` で文を整える
- インラインのコメントは、1 本の review にまとめて出す。approve と request changes は、段階と関門に従う

## 判断待ちの知らせ方

`tools.md` に書いた通知先に、PR ごとに 1 通送る。内容はサマリ・環境・差分の種類・関門の結果・反証の結果・判断に要る材料（リンク）。

## digest

`mode=digest` では、その日に投稿したコメント・付けた approve・判断待ちを一覧にして通知先に送る。ユーザーはこれを読んで、説明できないものがあればループを止める。

## 止める条件

- `until` を過ぎた
- 同じ PR で、2 回続けて道具の失敗や判定の失敗が起きた（判断待ちとして知らせて、その PR は外す）
- ユーザーが digest を読んで止めた
