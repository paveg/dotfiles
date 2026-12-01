# nix-darwin's /etc/zshrc, read just before this file, runs `brew shellenv`
# (nix-homebrew's zsh integration), which puts /opt/homebrew/bin in front of
# the Nix directories, so Homebrew's git won over the profile's (measured).
# Put them back in front; Homebrew stays on PATH for the casks' commands.
path=($_dots_path $path)

# herdr takes over only the terminals this names: Orca and IDE terminals run
# their own panes, and a host reached over SSH is where agents attach.
# exec replaces the shell, so it has to come before the instant prompt below.
if [[ -o interactive && -z ${HERDR_ENV-}${HERDR_PANE_ID-}${TMUX-}${SSH_CONNECTION-}${SSH_TTY-}${CI-} ]] &&
  [[ ${TERM_PROGRAM-} == ghostty || -n ${WT_SESSION-} ]] && command -v herdr &>/dev/null; then
  exec herdr
fi

# A host reached over SSH may have no terminfo for the TERM it was handed:
# Ghostty's, or the one tmux sets inside a pane.
if [[ $TERM == xterm-ghostty ]] && ! infocmp xterm-ghostty &>/dev/null; then
  export TERM=xterm-256color
elif [[ -n ${TMUX-} ]] && ! infocmp $TERM &>/dev/null; then
  export TERM=screen-256color
fi

# powerlevel10k draws the prompt on a terminal, from the first profile on PATH
# that has it. Without a terminal, as under an agent or CI, nobody reads the
# prompt, so the plain one below stays and gitstatusd never starts.
dots_p10k_theme=()
if [[ -n $TTY ]]; then
  dots_p10k_theme=(${^_dots_path:h}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme(N))
fi
# Its instant prompt draws the last session's prompt before the rest of this
# file runs, so it comes before anything that could print or read input.
if (( $#dots_p10k_theme )) && [[ -r $XDG_CACHE_HOME/p10k-instant-prompt-${(%):-%n}.zsh ]]; then
  source $XDG_CACHE_HOME/p10k-instant-prompt-${(%):-%n}.zsh
fi

# History stays in memory so that atuin is the only history on disk.
SAVEHIST=0
HISTSIZE=100000
unset HISTFILE

setopt INTERACTIVE_COMMENTS AUTO_CD AUTO_PUSHD PUSHD_IGNORE_DUPS NO_BEEP HIST_IGNORE_DUPS

# Before any other binding: EDITOR=nvim makes zsh start in the vi keymap, and a
# key bound before this line would land there.
bindkey -e

mkdir -p $XDG_CACHE_HOME/zsh

zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}'
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path $XDG_CACHE_HOME/zsh/zcompcache

# The prefix of each PATH entry .zshenv adds, which covers every Nix profile.
fpath=(${^_dots_path:h}/share/zsh/site-functions(N/) $fpath)

autoload -Uz compinit
# -i: never ask about insecure directories, which would read from stdin without a tty.
compinit -i -d $XDG_CACHE_HOME/zsh/zcompdump

if (( $#dots_p10k_theme )); then
  source $dots_p10k_theme[1]
  source $ZDOTDIR/.p10k.zsh
else
  PROMPT='%~ %# '
fi
unset dots_p10k_theme

# A program that died with mouse reporting on leaves the terminal printing
# escape sequences on scroll; turn it off once, at the first prompt.
autoload -Uz add-zsh-hook
dots-mouse-reporting-off() {
  if [[ -t 1 ]]; then
    printf '\e[?1000l\e[?1002l\e[?1003l\e[?1006l'
  fi
  add-zsh-hook -d precmd dots-mouse-reporting-off
}
add-zsh-hook precmd dots-mouse-reporting-off

if (( $+commands[ghq] && $+commands[fzf] )); then
  dots-ghq-cd() {
    local repo=$(ghq list --full-path | fzf)
    [[ -n $repo ]] || return
    BUFFER="cd ${(q)repo}"
    zle accept-line
  }
  zle -N dots-ghq-cd
  bindkey '^g' dots-ghq-cd
fi

if (( $+commands[fzf] )); then
  export FZF_DEFAULT_OPTS="--height 60% --layout=reverse --border=rounded --margin=1 --padding=1
    --color=bg+:#292e42,bg:#1a1b26,spinner:#9ece6a,hl:#7aa2f7
    --color=fg:#c0caf5,header:#7aa2f7,info:#7dcfff,pointer:#f7768e
    --color=marker:#9ece6a,fg+:#c0caf5,prompt:#7dcfff,hl+:#7aa2f7
    --color=selected-bg:#33467c
    --preview-window=right:50%:border-left
    --bind=ctrl-u:preview-half-page-up,ctrl-d:preview-half-page-down"
  export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
  FZF_CTRL_T_COMMAND=$FZF_DEFAULT_COMMAND
  FZF_CTRL_T_OPTS="--preview 'bat --color=always --style=numbers --line-range :300 {}'"
  FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
  FZF_ALT_C_OPTS="--preview 'eza --tree --icons --level=2 --color=always {} | head -n 50'"
  # Its script restores every option on the way out, zle included, which a
  # shell without a terminal ($TTY empty) refuses with an error. The zle option
  # itself still reads on while startup files run.
  if [[ -n $TTY ]]; then
    eval "$(fzf --zsh)"
  fi
fi

if (( $+commands[zoxide] )); then
  eval "$(zoxide init zsh)"
fi

# After fzf, whose init script binds Ctrl+r too.
if (( $+commands[atuin] )); then
  eval "$(atuin init zsh --disable-up-arrow)"
fi

# A switch from any directory, for the host the bootstrap recorded, with
# the commands its own switch runs: nix-darwin on a Mac, home-manager on wsl.
dots-switch() {
  local checkout=$HOME/repos/github.com/paveg/dotfiles
  local host_file=$XDG_CONFIG_HOME/dotfiles/host host user
  host=$(<$host_file) 2>/dev/null
  host=${host//[[:space:]]/}
  case $host in
  personal-mac | work-mac)
    sudo darwin-rebuild switch --flake "$checkout#$host" "$@" ;;
  wsl)
    user=$(nix eval --raw --file $checkout/hosts/wsl.nix user) || return
    nix run --inputs-from "$checkout" home-manager -- switch --flake "$checkout#$user@wsl" "$@" ;;
  *)
    print -ru2 -- "dots-switch: $host_file names no host (${host:-empty}), which the bootstrap records"
    return 2 ;;
  esac
}

# Abbreviations instead of aliases: Space or Enter expands one typed as the
# whole command line, at the primary prompt, so the full command is what runs
# and what atuin records. Only names that are not a command already.
typeset -A dots_abbreviations=(
  b bat
  dsw dots-switch
  g git
  ga 'git add'
  gaa 'git add --all'
  gb 'git branch'
  gc 'git commit'
  gcm 'git commit -m'
  gco 'git checkout'
  gcb 'git checkout -b'
  gd 'git diff'
  gds 'git diff --staged'
  gf 'git fetch'
  gl 'git log --oneline -20'
  gp 'git push'
  gpl 'git pull'
  gst 'git status'
  gsw 'git switch'
  gswc 'git switch -c'
  k kubectl
  la 'eza -la --git'
  lg lazygit
  ll 'eza -l --git'
  lt 'eza --tree --level=2'
  v nvim
)
dots-abbreviation-expand() {
  if [[ $CONTEXT == start && -z $PREBUFFER && -z $RBUFFER &&
    -n $LBUFFER && -n ${dots_abbreviations[$LBUFFER]-} ]]; then
    LBUFFER=${dots_abbreviations[$LBUFFER]}
  fi
}
dots-abbreviation-space() {
  dots-abbreviation-expand
  zle self-insert
}
dots-abbreviation-accept() {
  dots-abbreviation-expand
  zle accept-line
}
zle -N dots-abbreviation-space
zle -N dots-abbreviation-accept
bindkey ' ' dots-abbreviation-space
bindkey '^m' dots-abbreviation-accept

# The first profile on PATH that has each plugin.
for dots_plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  dots_plugin_files=(${^_dots_path:h}/share/$dots_plugin/$dots_plugin.zsh(N))
  if (( $#dots_plugin_files )); then
    source $dots_plugin_files[1]
  fi
done
unset dots_plugin dots_plugin_files
# zsh-autosuggestions would otherwise draw its suggestion again on the line the
# Enter widget has just accepted.
ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(dots-abbreviation-accept)

if [[ -r $ZDOTDIR/.zshrc.local ]]; then
  source $ZDOTDIR/.zshrc.local
fi
