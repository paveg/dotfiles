#!/usr/bin/env python3
"""Flag literal-translation (直訳調) and AI-smell candidates in Japanese prose.

Standard library only. A hit is a candidate for a reader to judge, not an
order to rewrite. Exit status is 0 whether or not anything is found, unless
--fail-on asks otherwise.

Usage:
  jlint.py [--json] [--fail-on warn|info] FILE|-
  jlint.py --selftest
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

KANJI = "一-鿿々〆ヶ"


@dataclass(frozen=True)
class Rule:
    id: str
    layer: str  # calque | slop | load
    severity: str  # warn: usually worth fixing; info: look, then decide
    pattern: re.Pattern[str]
    message: str


def rule(id: str, layer: str, severity: str, pattern: str, message: str) -> Rule:
    return Rule(id, layer, severity, re.compile(pattern), message)


RULES: tuple[Rule, ...] = (
    # 直訳調: English constructions carried over word by word.
    rule("ten-de", "calque", "info",
         r"という(?:点|観点)(?:で|から|において|では)",
         "「〜では」「〜で見ると」で足りないか"),
    rule("niyotte", "calque", "warn",
         r"(?:する|した)ことに(?:よって|より)",
         "by doing の直訳。「〜して」「〜すると」にする"),
    rule("hoka-naranai", "calque", "warn",
         r"に(?:他|ほか)ならない|であることは間違いない|であることに変わりはない",
         "回りくどい断定。「〜だ」と言い切る"),
    rule("motsu", "calque", "info",
         r"(?:重要性|意味|役割|影響力?|価値|特徴|利点|欠点|課題|可能性)を持(?:つ|ち|って)",
         "have の直訳。「〜がある」にする"),
    rule("inanimate-subject", "calque", "info",
         r"(?:これ|それ|この(?:結果|変更|事実|データ|数字|仕組み))(?:は|が)[^。\n]{0,30}?"
         r"(?:もたら|示唆し|示唆す|意味する|意味して|浮き彫りに|物語っ|証明し)",
         "無生物主語。人を主語にするか「〜から分かる」にする"),
    rule("kanou", "calque", "info",
         r"を可能に(?:する|します|した|して)|が可能(?:です|だ|である|となる|になる|となります|になります)",
         "「〜できる」で言えないか"),
    rule("jitsugen", "calque", "warn",
         r"(?:向上|改善|効率化|高速化|最適化|削減|短縮|自動化|安定化|両立|体験|UX|起動|レスポンス)(?:を|の)実現",
         "名詞化して「実現」で受けている。動詞で書く(速くする、減らす)"),
    rule("ni-totte", "calque", "info",
         r"にとって(?:重要|不可欠|必要不可欠|欠かせない|大切)",
         "「〜には〜が要る」で言えないか"),
    rule("anata", "calque", "info",
         r"あなた(?:は|が|の|に|を|も)",
         "you の直訳。主語を省くか、利用者・管理者など役割で呼ぶ"),
    rule("pronoun", "calque", "info",
         r"彼(?:女|ら|等)(?:は|が|の|に|を|も)",
         "翻訳に偏って多い代名詞。名前か役割で呼ぶか、主語を省く"),
    rule("semicolon", "calque", "warn",
         r"[；;](?=\s*[\u3040-\u30ff\u4e00-\u9fff])",
         "日本語の文にセミコロンは使わない。文を分ける"),
    rule("bungo", "load", "info",
         r"のごとく|[かさたなまらがばわ]んとする|大いなる|べからざる|べく[、。努]|べし[。、]|するべき|べき。|しつつ|とみなし",
         "文語の名残。「のように」「しながら」「すべきである」などにする"),
    rule("jyuugen", "load", "info",
         r"各[^、。\n]{1,8}ごと|(?<![\u4e00-\u9fff])約[0-9０-９一二三四五六七八九十百千万]+[^、。\n]{0,4}(?:くらい|ほど|程度)|第[0-9０-９一二三四五六七八九十]+[日回]目|諸[^、。\n]{1,4}方",
         "重言。どちらか一方を削る(各〜ごと、約〜くらい)"),
    rule("yori-start", "load", "info",
         r"より(?:始|開始|開催|実施|受付|施行)",
         "起点は「から」。「より」は比較にだけ使う"),
    rule("dash", "calque", "warn",
         r"——|──|―|—",
         "ダッシュの挿入句は英語の書き方。読点か助詞でつなぐか、文を分ける"),
    rule("colon-predicate", "calque", "warn",
         r"(?:ます|です|する|した|ません|ください)[:：]\s*$",
         "述語のあとのコロンは英語の構文。「次のとおりです。」などで文を閉じる"),
    rule("by-passive", "calque", "info",
         r"(?:により|によって)、?[^。、]{0,25}?(?:され|られ)(?:ます|る|た|て)",
         "by の受け身。動作主を主語にして能動で書く(「Lambda が管理する」)"),
    rule("koto-ga-adj", "calque", "info",
         r"ことが(?:重要|不可欠|大切|肝要|必要|推奨され|ベストプラクティス)(?:です|だ|である|となる|になる|とされ)",
         "it is ~ to の直訳。「〜する」と指示するか、理由を書く"),
    rule("recommend", "calque", "info",
         r"ことを(?:お勧め|おすすめ|推奨)(?:します|する|いたします)",
         "we recommend の直訳。「〜してください」「〜するとよい」にする"),
    rule("hitsuyou", "calque", "info",
         r"(?:する|である|となる|にする|しておく)必要があります",
         "should / need to の直訳。手順なら「〜します」「〜してください」と書く"),
    rule("matawa-start", "calque", "info",
         r"(?:^|。)\s*または、",
         "Alternatively の直訳。「〜こともできる」で前の文に続ける"),
    rule("on-behalf", "calque", "info",
         r"(?:ユーザー|お客様|あなた|利用者)に代わって",
         "on your behalf の直訳。誰が何をするかだけ書く"),
    rule("is-called", "calque", "info",
         r"(?:これ|それ)は[^。]{1,25}と呼ばれ(?:ます|る|ています)",
         "this is called の直訳。「〜を…という」と前から名付ける"),
    rule("superlative", "calque", "info",
         r"最も(?:人気のある|簡単な|一般的な|効果的な|重要な|簡単に|迅速)",
         "the most の直訳。比べる相手がないなら「よく使われる」「手早い」などにする"),
    rule("there-are", "calque", "info",
         r"いくつかの[^。、]{1,15}が(?:あります|ある|存在します)",
         "there are several の直訳。中身を挙げるか「〜には次のものがある」にする"),
    rule("digit-space", "calque", "warn",
         rf"(?:(?<=[0-9０-９])|(?<=[0-9０-９][%％]))(?<![A-Za-z][0-9０-９])(?<![A-Za-z][0-9０-９]{{2}})(?<![A-Za-z] [0-9０-９])(?<![A-Za-z] [0-9０-９]{{2}})[ \t]+(?=[぀-ヿ{KANJI}〜～])"
         rf"|(?<=[぀-ヿ{KANJI}、。〜～])[ \t]+(?=[0-9０-９])",
         "数字と日本語の間に空白を入れない。英語の書き方の持ち込み"),
    rule("ja-space", "calque", "info",
         rf"(?<=[ぁ-ゖ])[ \t]+(?=[぀-ヿ{KANJI}])|(?<=[ァ-ヺー])[ \t]+(?=[ァ-ヺ])",
         "日本語どうしの間の空白。英語の分かち書きか、太字や記号を外した跡。詰める"),
    # AI臭: stock phrases, inflation, and decoration.
    rule("preamble", "slop", "info",
         r"(?:本|この|次の)(?:記事|稿|ドキュメント|資料|章|節|セクション|ページ|ガイド|トピック)では[^。\n]*?(?:紹介|解説|説明)(?:します|していきます|する)"
         r"|見ていきましょう|解説していきます|深掘り(?:して|します|していきます)",
         "前置き。章の冒頭で一度なら人も書くが、続くなら本題から書く"),
    rule("closer", "slop", "warn",
         r"いかがでしたで?しょうか|いかがでしたか|参考になれば幸いです|お役に立てれば幸いです|ぜひ(?:お試しください|試してみてください)"
         r"|まとめると、|総じて、",
         "定型の締め。次の行動か具体的な結論で終える。なければ削る"),
    rule("push", "slop", "info",
         r"と言えるでしょう|と言っても過言では(?:ない|ありません)|結論から(?:言うと|いうと|書くと|申し上げると)",
         "押しつけの決まり文句。確度を変えずに言い切るか削る"),
    rule("emphasis", "slop", "info",
         r"(?:非常に|極めて|きわめて)(?:重要|大切)|言うまでもなく|重要なのは|大切なのは|(?:鍵|カギ)(?:と|に)なる",
         "強調の決まり文句。人も使うので、1文書に何度も出るときだけ直す"),
    rule("hype", "slop", "info",
         rf"(?<![{KANJI}])(?:革新的|画期的|飛躍的|劇的|圧倒的|包括的|多角的|本質的|不可欠)|シームレス|ゲームチェンジ",
         "中身のない評価語。数字や事実に置き換えるか削る"),
    rule("vague-word", "slop", "info",
         r"解像度を(?:上げ|高め)|腹落ち|言語化(?:する|して|した|でき)|落とし込(?:む|み|ん)|紐解(?:く|い)|肌感|温度感",
         "具体に見えて中身がない語。何をどうするかを書く"),
    rule("personify", "slop", "warn",
         r"(?:静かに|黙って|ひっそりと|そっと)(?:壊れ|消え|失敗|捨て|落ち|止ま)",
         "擬人化。何が起き、誰が気づかないのかを書く"),
    rule("grand-metaphor", "slop", "info",
         r"諸刃の剣|致命傷|核心",
         "大げさな比喩。何が困るのか、何が一番変わったのかを書く"),
    rule("slang", "slop", "info",
         r"ログを吐|(?:サーバー?|プロセス|ジョブ|ワーカー)が死(?:ぬ|ん)",
         "仲間内の言い方。「出力する」「止まる」にする"),
    rule("count-frame", "slop", "info",
         r"(?:ポイント|理由|メリット|ステップ|要素|観点)は(?:[2-9２-９]|[二三四五六七])つ(?:あります|です|ある|だ)",
         "個数の予告。続く項目と数が合うときだけ残す"),
    rule("wago-noun", "slop", "info",
         r"確かめ(?:を|が|は|の)",
         "和語の名詞化。名詞なら「確認」、動詞なら「確かめる」"),
    rule("bold-label", "slop", "info",
         r"^\s*(?:[-*+]|\d+\.)\s+\*\*[^*]+\*\*\s*[:：]",
         "太字ラベルとコロンの箇条書き。ラベルを外して文で書く"),
    rule("emoji-bullet", "slop", "info",
         r"^\s*(?:[-*+]|\d+\.)\s+[\U0001F300-\U0001FAFF☀-➿]",
         "絵文字の行頭記号。外す"),
    # 読む負担: sentence-level load, independent of who wrote it.
    rule("kanji-run", "load", "info",
         rf"[{KANJI}]{{7,}}",
         "漢字が7字以上続く。助詞を入れてほどく"),
    rule("double-negative", "load", "info",
         r"な(?:い(?:わけ|こと)(?:では|は|も)な|くはな|くもな)",
         "二重否定。肯定で言い直す"),
)

LONG_SENTENCE = 100
CHAIN = re.compile(r"(?<=[たるいだすな])が、|(?:であり|ており|でおり|せず)、")
CONTRAST = re.compile(r"ではなく|じゃなく|だけでなく|のみならず")
NEG_ENDING = re.compile(r"(?:ではない|ではありません|わけではない|わけではありません|じゃない)$")
BOLD = re.compile(r"\*\*[^*\n]+\*\*")
JAPANESE = re.compile(r"[぀-ヿ" + KANJI + r"]")


# Masked text becomes this character, so rules neither match across it nor
# count it: a space would read as a gap between words and add to lengths.
MASK = "\x00"
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
FRONT_KEY = re.compile(r"^[A-Za-z0-9_-]+\s*:")
LIST_ITEM = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+")
MARKER = re.compile(r"^\s*textlint-(disable|enable)\s*$")
LINK_DEFINITION = re.compile(r"^ {0,3}\[(?!\^)[^\]]+\]:\s*\S")


def front_matter_end(lines: list[str]) -> int:
    """Index of the closing `---` of YAML front matter, or 0 when there is none."""
    if len(lines) < 3 or lines[0].strip() != "---" or not FRONT_KEY.match(lines[1]):
        return 0
    for i in range(1, len(lines)):
        if lines[i].strip() in ("---", "..."):
            return i
    return 0


def mask_code_spans(line: str) -> str:
    """Mask inline code: a run of n backticks closes only at the next run of exactly n."""
    out = list(line)
    i = 0
    while i < len(line):
        if line[i] != "`":
            i += 1
            continue
        j = i
        while j < len(line) and line[j] == "`":
            j += 1
        run = line[i:j]
        k = j
        close = -1
        while (k := line.find(run, k)) != -1:
            if k + len(run) < len(line) and line[k + len(run)] == "`":
                k += len(run)
                while k < len(line) and line[k] == "`":
                    k += 1
                continue
            close = k
            break
        if close == -1:
            i = j
            continue
        out[i:close + len(run)] = MASK * (close + len(run) - i)
        i = close + len(run)
    return "".join(out)


def mask(text: str) -> list[str]:
    """Mask what is not prose, keeping line numbers and columns.

    Masked: YAML front matter, fenced and indented code, inline code, HTML
    comments, block quotes, URLs, link targets and link reference definitions,
    and everything between
    `<!-- textlint-disable -->` and `<!-- textlint-enable -->`, which is
    textlint's comment filter.
    """
    lines = text.split("\n")
    out: list[str] = []
    front = front_matter_end(lines)
    fence: tuple[str, int] | None = None
    in_comment = False
    comment = ""
    off = False
    prev_blank = True
    prev_code = False
    in_list = False
    for i, line in enumerate(lines):
        masked_line = MASK * len(line)
        if i <= front and front:
            out.append(masked_line)
            continue
        if fence:
            out.append(masked_line)
            m = FENCE.match(line)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= fence[1] and not m.group(2).strip():
                fence = None
            prev_blank = False
            continue
        m = FENCE.match(line)
        if m and not in_comment and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = (m.group(1)[0], len(m.group(1)))
            out.append(masked_line)
            prev_blank = False
            continue
        if LINK_DEFINITION.match(line) and not in_comment:
            out.append(masked_line)
            prev_blank = False
            continue
        blank = not line.strip()
        indented = line.startswith(("    ", "\t"))
        if indented and not blank and not in_comment and (prev_blank or prev_code) and not in_list:
            out.append(masked_line)
            prev_code, prev_blank = True, False
            continue
        prev_code = False
        if not blank:
            if LIST_ITEM.match(line):
                in_list = True
            elif not indented:
                in_list = False
        prev_blank = blank

        chars = list(mask_code_spans(line))
        pos = 0
        segments: list[tuple[int, int]] = []  # prose spans outside comments
        text_line = "".join(chars)
        while pos <= len(text_line):
            if in_comment:
                end = text_line.find("-->", pos)
                if end == -1:
                    comment += text_line[pos:]
                    chars[pos:] = MASK * (len(chars) - pos)
                    break
                comment += text_line[pos:end]
                chars[pos:end + 3] = MASK * (end + 3 - pos)
                marker = MARKER.match(comment)
                if marker:
                    off = marker.group(1) == "disable"
                in_comment, comment, pos = False, "", end + 3
                continue
            start = text_line.find("<!--", pos)
            stop = len(text_line) if start == -1 else start
            segments.append((pos, stop))
            if start == -1:
                break
            in_comment, pos = True, start + 4
            chars[start:start + 4] = MASK * 4
        if off:
            for a, b in segments:
                chars[a:b] = MASK * (b - a)
        masked = "".join(chars)
        if masked.lstrip().startswith(">"):
            masked = MASK * len(masked)
        masked = re.sub(r"\]\([^)]*\)", lambda m: "]" + MASK * (len(m.group()) - 1), masked)
        masked = re.sub(r"https?://[^\s\x00]+", lambda m: MASK * len(m.group()), masked)
        out.append(masked)
    return out


def sentences(lines: list[str]) -> list[tuple[int, str]]:
    """(line number where it starts, sentence) for every prose sentence.

    A paragraph or list item that wraps over several lines is joined first, so
    a sentence is found whole. Headings are skipped; each table row stands alone.
    """
    found: list[tuple[int, str]] = []
    para: list[tuple[int, str]] = []

    def flush() -> None:
        text = ""
        starts: list[tuple[int, int]] = []
        for n, part in para:
            starts.append((len(text), n))
            text += part.strip()
        para.clear()
        offset = 0
        for piece in re.split(r"(?<=[。！？!?])", text):
            line_no = max((n for at, n in starts if at <= offset), default=starts[0][1] if starts else 0)
            offset += len(piece)
            clean = piece.replace(MASK, "").strip()
            if JAPANESE.search(clean):
                found.append((line_no, clean))

    for n, line in enumerate(lines, 1):
        body = line.replace(MASK, " ")
        stripped = body.strip()
        if not stripped:
            flush()
            continue
        if stripped.startswith("#"):
            flush()
            continue
        if stripped.startswith("|"):
            flush()
            para.append((n, line))
            flush()
            continue
        item = LIST_ITEM.match(line)
        if item:
            flush()
            para.append((n, line[item.end():]))
            continue
        para.append((n, line))
    flush()
    return found


def finding(n: int, col: int, rule_id: str, layer: str, severity: str, excerpt: str, message: str) -> dict:
    return {"line": n, "col": col, "rule": rule_id, "layer": layer,
            "severity": severity, "excerpt": excerpt, "message": message}


def lint(text: str) -> list[dict]:
    original = text.split("\n")
    lines = mask(text)
    found: list[dict] = []
    for n, line in enumerate(lines, 1):
        if not JAPANESE.search(line):
            continue
        for r in RULES:
            for m in r.pattern.finditer(line):
                raw = original[n - 1]
                excerpt = raw[m.start():m.end()]
                if not excerpt.strip():
                    excerpt = raw[max(0, m.start() - 4):m.end() + 4].strip()
                found.append(finding(n, m.start() + 1, r.id, r.layer, r.severity, excerpt, r.message))

    sents = sentences(lines)
    for n, s in sents:
        if len(s) > LONG_SENTENCE:
            found.append(finding(n, 1, "long-sentence", "load", "info", s[:30] + "…",
                                 f"{len(s)}字。一文に二つ以上の主張があれば分ける"))

    for n, s in sents:
        links = len(CHAIN.findall(s))
        if links >= 2:
            found.append(finding(n, 1, "clause-chain", "load", "info", s[:30] + "…",
                                 f"「が、」や「であり、」で{links}回つないでいる。そこで文を分ける"))

    contrast = [(n, s) for n, s in sents if CONTRAST.search(s)]
    if len(contrast) >= 3 and len(contrast) / max(len(sents), 1) >= 0.03:
        found.append(finding(contrast[0][0], 1, "contrast-density", "slop", "warn",
                             f"{len(contrast)}/{len(sents)}文 (行 {', '.join(str(n) for n, _ in contrast)})",
                             "「AではなくB」が多い。誰も言っていないAを打ち消していないか。Bだけ書けば足りる箇所は削る"))

    negs = [(n, s) for n, s in sents if NEG_ENDING.search(s.rstrip("。"))]
    if len(negs) >= 4:
        found.append(finding(negs[0][0], 1, "negation-ending", "slop", "warn",
                             f"{len(negs)}文 (行 {', '.join(str(n) for n, _ in negs)})",
                             "否定で終わる文が多い。言いたいことを肯定で書く"))

    prose = sum(len(JAPANESE.findall(line)) for line in lines)
    bold = sum(len(BOLD.findall(line)) for line in lines)
    if prose and bold >= 3 and bold * 1000 / prose > 3:
        found.append(finding(1, 1, "bold-density", "slop", "info", f"太字 {bold} 箇所 / {prose} 字",
                             "太字が多い。本当に見落とされると困る1〜2箇所に絞る"))

    found.sort(key=lambda f: (f["line"], f["col"]))
    return found


SEVERITY_RANK = {"info": 0, "warn": 1}


def selftest(cases: Path) -> int:
    """Each case is `<expect>\\t<text>`: a rule id must fire, `!id` must not fire, `!` nothing may fire."""
    failures = 0
    total = 0
    for n, raw in enumerate(cases.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.startswith("#"):
            continue
        expect, text = raw.split("\t", 1)
        text = text.replace("\\n", "\n")
        fired = {f["rule"] for f in lint(text)}
        total += 1
        if expect == "!":
            ok = not fired
        elif expect.startswith("!"):
            ok = expect[1:] not in fired
        else:
            ok = expect in fired
        if not ok:
            failures += 1
            print(f"FAIL {cases.name}:{n} expect={expect} fired={sorted(fired)} text={text!r}")
    known = {r.id for r in RULES} | {"long-sentence", "clause-chain", "contrast-density", "negation-ending", "bold-density"}
    covered = {line.split("\t", 1)[0] for line in cases.read_text(encoding="utf-8").splitlines() if "\t" in line}
    for rid in sorted(known):
        if rid not in covered:
            failures += 1
            print(f"FAIL no must-hit case for {rid}")
        if f"!{rid}" not in covered:
            failures += 1
            print(f"FAIL no must-not-hit case for {rid}")
    print(f"{total} cases, {len(known)} rules, {failures} failures")
    return 1 if failures else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", nargs="?", help="Markdown or text file, or - for stdin")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--fail-on", choices=["warn", "info"], help="exit 1 when a hit at or above this severity exists")
    ap.add_argument("--selftest", action="store_true", help="run assets/cases.tsv")
    args = ap.parse_args()

    if args.selftest:
        return selftest(Path(__file__).resolve().parent.parent / "assets" / "cases.tsv")
    if not args.file:
        ap.error("FILE is required")
    text = sys.stdin.read() if args.file == "-" else Path(args.file).read_text(encoding="utf-8")
    found = lint(text)

    if args.json:
        print(json.dumps({"file": args.file, "findings": found}, ensure_ascii=False, indent=1))
    else:
        for f in found:
            print(f"{args.file}:{f['line']}:{f['col']} {f['severity']} {f['rule']} 「{f['excerpt']}」 {f['message']}")
        counts = {s: sum(f["severity"] == s for f in found) for s in ("warn", "info")}
        print(f"{len(found)} candidates (warn {counts['warn']}, info {counts['info']})")

    if args.fail_on and any(SEVERITY_RANK[f["severity"]] >= SEVERITY_RANK[args.fail_on] for f in found):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
