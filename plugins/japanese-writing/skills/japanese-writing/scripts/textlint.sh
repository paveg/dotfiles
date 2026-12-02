#!/usr/bin/env bash
# Run textlint on one file with this skill's config, through npx, with no
# package.json. Needs Node.js. Versions are pinned so results do not move.
# textlint picks a parser by extension and skips files it has none for, so a
# file that is not .md or .txt (a commit message, a PR body) goes through
# stdin as Markdown.
# Usage: textlint.sh FILE [extra textlint flags, such as --format json]
# Exit status: 0 clean, 1 findings, 2 usage or input error, other values from textlint.
set -euo pipefail
if [[ $# -lt 1 ]]; then
	echo "usage: textlint.sh FILE [textlint flags]" >&2
	exit 2
fi
file=$1
shift
if [[ ! -f $file ]]; then
	echo "textlint.sh: no such file: $file" >&2
	exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)
case $file in /*) ;; *) file="$PWD/$file" ;; esac
export npm_config_loglevel=error
textlint=(npx -y
	-p textlint@16.1.3
	-p textlint-rule-preset-ja-technical-writing@12.1.0
	-p @textlint-ja/textlint-rule-preset-ai-writing@1.7.2
	-p textlint-filter-rule-comments@1.3.0
	textlint --config "$here/assets/textlintrc.json" --format compact)
case $file in
*.md | *.markdown | *.txt) exec "${textlint[@]}" "$@" "$file" ;;
*) exec "${textlint[@]}" "$@" --stdin --stdin-filename "$(basename "$file").md" <"$file" ;;
esac
