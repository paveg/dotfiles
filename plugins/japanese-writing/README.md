# japanese-writing

日本語の文章を書くとき、直すときに使う Agent Skill。英語の構文を写した直訳調と、AI が書いた文章に偏って出る型を避ける。直すときは、元の文の意味と確度を変えない。

An Agent Skill for writing and proofreading Japanese without literal-translation phrasing or AI tells, keeping meaning and certainty.

## 入れ方

Claude Code では、このリポジトリを marketplace として追加する。

```text
/plugin marketplace add paveg/dotfiles
/plugin install japanese-writing@dotfiles
```

ほかのエージェントでは、`skills/japanese-writing/` のフォルダをそのままスキルの置き場所に写す。フォルダの外には何も依存しない。

## 中身

| パス | 内容 |
| --- | --- |
| `skills/japanese-writing/SKILL.md` | 規則と、書く手順・直す手順 |
| `skills/japanese-writing/references/` | 直訳調の型、AI 臭の型、画面の文言、読み物の緩急、根拠と測定 |
| `skills/japanese-writing/scripts/jlint.py` | 標準ライブラリだけで動く検査。47規則 |
| `skills/japanese-writing/scripts/meaning_diff.py` | 直す前と後で、数値・否定・確度の語・識別子の増減を出す |
| `skills/japanese-writing/scripts/textlint.sh` | Node.js があるとき、版を固定した textlint を npx で動かす |
| `skills/japanese-writing/scripts/rule_rates.py` | 規則ごとに、文書群ごとの当たりの頻度を数える |

検査はどれも候補を出すだけで、直す理由にはならない。

## 規則を変えるとき

`assets/cases.tsv` に、当たるべき例と当たってはいけない例を一つずつ足し、自己テストを通す。`meaning_diff.py` の事例は `assets/meaning-cases.tsv` にある。

```bash
python3 skills/japanese-writing/scripts/jlint.py --selftest
python3 skills/japanese-writing/scripts/meaning_diff.py --selftest
```

人間が書いた文章と機械翻訳の文章を別々のディレクトリに置き、`rule_rates.py` で当たりの頻度を比べる。人間の文章にも同じくらい当たる規則は、不要な修正を増やすだけなので入れない。

## ライセンス

MIT。参考にしたプロジェクトと文献は、スキルのフォルダの `NOTICE.md` と `references/sources.md` に挙げた。
