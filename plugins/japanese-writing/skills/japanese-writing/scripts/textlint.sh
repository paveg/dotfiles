#!/usr/bin/env bash
# Run textlint on one Markdown file with this skill's config, through npx, with
# no package.json. Needs Node.js. Versions are pinned so results do not move.
# Usage: textlint.sh FILE [extra textlint flags, such as --format json]
# Exit status is textlint's: 0 clean, 1 findings, other values for errors.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
file=$1
shift
case $file in /*) ;; *) file="$PWD/$file" ;; esac
export npm_config_loglevel=error
exec npx -y \
	-p textlint@16.1.3 \
	-p textlint-rule-preset-ja-technical-writing@12.1.0 \
	-p @textlint-ja/textlint-rule-preset-ai-writing@1.7.2 \
	-p textlint-filter-rule-comments@1.3.0 \
	textlint --config "$here/assets/textlintrc.json" --format compact "$@" "$file"
