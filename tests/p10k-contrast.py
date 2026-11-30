# The text/background contrast of every segment in a p10k config, under a
# Ghostty palette: each segment in the left and right element lists, with each
# of its class and state variants, and for vcs each colour its Git formatter
# writes on each of vcs's state backgrounds. The ratio is WCAG's; colours 0-15
# come from the Ghostty config's palette lines, 16-255 are xterm's, and an
# empty colour is Ghostty's foreground or background. Prints one line per
# pair and exits 1 when a pair is under the minimum or a colour cannot be
# resolved.
# Usage: python3 -I tests/p10k-contrast.py <zsh> <p10k.zsh> <ghostty config> [minimum]
import re
import subprocess
import sys

zsh, config, ghostty = sys.argv[1:4]
minimum = float(sys.argv[4]) if len(sys.argv) > 4 else 4.5

# Sourced in a zsh with no startup files, then asked for its colours. The
# formatter runs on a branch with every count, then on a detached tag, so that
# each of its colours is written at least once.
DUMP = r'''
source "$1" || exit 1
print -r -- "LEFT=${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS}"
print -r -- "RIGHT=${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS}"
for k in ${(ok)parameters[(I)POWERLEVEL9K_*(_FOREGROUND|_BACKGROUND|_VISUAL_IDENTIFIER_COLOR)]}; do
  print -r -- "$k=${(P)k}"
done
(( $+functions[my_git_formatter] )) || exit 0
P9K_CONTENT= VCS_STATUS_LOCAL_BRANCH=main VCS_STATUS_REMOTE_BRANCH=other VCS_STATUS_COMMIT_SUMMARY=wip
VCS_STATUS_COMMITS_AHEAD=1 VCS_STATUS_COMMITS_BEHIND=1 VCS_STATUS_PUSH_COMMITS_AHEAD=1 VCS_STATUS_PUSH_COMMITS_BEHIND=1
VCS_STATUS_STASHES=1 VCS_STATUS_ACTION=merge VCS_STATUS_NUM_CONFLICTED=1 VCS_STATUS_NUM_STAGED=1
VCS_STATUS_NUM_UNSTAGED=1 VCS_STATUS_NUM_UNTRACKED=1 VCS_STATUS_HAS_UNSTAGED=1 VCS_STATUS_COMMIT=0123456789
my_git_formatter 1; print -r -- "VCSFMT=$my_git_format"
VCS_STATUS_LOCAL_BRANCH= VCS_STATUS_REMOTE_BRANCH= VCS_STATUS_TAG=v1
my_git_formatter 1; print -r -- "VCSFMT=$my_git_format"
VCS_STATUS_TAG=
my_git_formatter 1; print -r -- "VCSFMT=$my_git_format"
'''

palette, term = {}, {}
for line in open(ghostty):
    m = re.match(r'\s*palette\s*=\s*(\d+)\s*=\s*#?([0-9a-fA-F]{6})\s*$', line)
    if m:
        palette[int(m[1])] = m[2].lower()
    m = re.match(r'\s*(background|foreground)\s*=\s*#?([0-9a-fA-F]{6})\s*$', line)
    if m:
        term[m[1]] = m[2].lower()


def resolve(value, side):
    """A colour as rrggbb, or None when it cannot be resolved."""
    v = value.strip().strip('\'"')
    if v == '':
        return term.get(side)
    if re.fullmatch(r'#[0-9a-fA-F]{6}', v):
        return v[1:].lower()
    if not v.isdigit() or int(v) > 255:
        return None
    n = int(v)
    if n < 16:
        return palette.get(n)
    if n < 232:
        n -= 16
        steps = [0, 95, 135, 175, 215, 255]
        return '%02x%02x%02x' % (steps[n // 36], steps[n // 6 % 6], steps[n % 6])
    g = 8 + (n - 232) * 10
    return '%02x%02x%02x' % (g, g, g)


def luminance(rgb):
    def channel(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(int(rgb[i:i + 2], 16)) for i in (0, 2, 4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def ratio(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


out = subprocess.run([zsh, '-fc', DUMP, 'p10k-contrast', config],
                     capture_output=True, text=True)
if out.returncode != 0:
    print(f'cannot source {config}: {out.stderr.strip()}')
    sys.exit(1)
values, segments, formats = {}, [], []
for line in out.stdout.splitlines():
    key, _, value = line.partition('=')
    if key in ('LEFT', 'RIGHT'):
        segments += [s.upper() for s in value.split() if s != 'newline']
    elif key == 'VCSFMT':
        formats.append(value)
    elif key.startswith('POWERLEVEL9K_'):
        values[key[len('POWERLEVEL9K_'):]] = value
if not segments:
    print('no segments in the element lists')
    sys.exit(1)

# Each colour parameter belongs to the longest segment name it starts with,
# so AWS_EB_ENV_* is aws_eb_env's and not aws's.
by_length = sorted(set(segments), key=len, reverse=True)
variants = {s: set() for s in segments}
for key in values:
    m = re.fullmatch(r'(.*?)_(FOREGROUND|BACKGROUND|VISUAL_IDENTIFIER_COLOR)', key)
    stem = m[1]
    owner = next((s for s in by_length if stem == s or stem.startswith(s + '_')), None)
    if owner:
        variants[owner].add(stem[len(owner) + 1:])

pairs = []  # (segment, variant, what, fg value, bg value)
for seg in dict.fromkeys(segments):
    found = variants[seg]
    names = sorted(found - {''})
    # The plain colours are a state of their own unless every state names its
    # own text colour.
    if f'{seg}_FOREGROUND' in values or not names:
        names.insert(0, '')

    def get(variant, suffix):
        key = f'{seg}_{variant}_{suffix}' if variant else f'{seg}_{suffix}'
        return values.get(key, values.get(f'{seg}_{suffix}'))

    for variant in names:
        bg = get(variant, 'BACKGROUND')
        if seg == 'VCS':
            fgs = [('formatter', c) for c in dict.fromkeys(
                re.findall(r'%(\d+)F|%F\{([^}]*)\}|(%f)', ''.join(formats)))]
            fgs = [('formatter', a or b or None) for _, (a, b, c) in fgs]
            if variant == 'LOADING' or not fgs:
                fgs.append(('text', get(variant, 'FOREGROUND')))
        else:
            fgs = [('text', get(variant, 'FOREGROUND'))]
        icon = get(variant, 'VISUAL_IDENTIFIER_COLOR')
        if icon is not None:
            fgs.append(('icon', icon))
        for what, fg in fgs:
            pairs.append((seg.lower(), variant, what, fg, bg))

failed = 0
for seg, variant, what, fg, bg in pairs:
    name = f'{seg}{"/" + variant if variant else ""} {what}'
    f = resolve(fg, 'foreground') if fg is not None else None
    b = resolve(bg, 'background') if bg is not None else None
    if f is None or b is None:
        failed += 1
        print(f'unresolved {name}: fg={fg!r} bg={bg!r}')
        continue
    r = ratio(f, b)
    verdict = 'ok' if r >= minimum else 'low'
    failed += verdict == 'low'
    print(f'{verdict} {r:5.2f} {name}: fg={fg} #{f} bg={bg} #{b}')
print(f'{len(pairs)} pairs, {failed} under {minimum} or unresolved')
sys.exit(1 if failed else 0)
