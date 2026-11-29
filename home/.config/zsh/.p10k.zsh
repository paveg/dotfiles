# powerlevel10k configuration, written by hand rather than by `p10k configure`,
# so that only the segments below exist. .zshrc sources it after the theme.
# Reference: share/zsh-powerlevel10k/config/p10k-lean.zsh in the package.
#
# The lean style with Nerd Font icons: no backgrounds or separators, and an
# icon before each segment. The icons need a Nerd Font, which Ghostty's
# UDEV Gothic NF is. Colours are the Tokyo Night values of the Ghostty theme
# as 24-bit hex: a terminal palette overrides only colours 0-15, so the
# indexed colours 16-255 p10k's own configs use would ignore the theme.

() {
  emulate -L zsh -o extended_glob
  unset -m '(POWERLEVEL9K_*|DEFAULT_USER)~POWERLEVEL9K_GITSTATUS_DIR'

  # Line one: directory and git on the left; on the right, the exit code of a
  # failed command, how long a slow one took, background jobs, an active
  # direnv or Python virtual environment, and the Kubernetes context and AWS
  # profile. Line two: the prompt character, with user@host over SSH or as
  # root and the time on the right. p10k drops a line's whole right side when
  # it does not fit, so user@host and the time sit on line two, where they
  # cannot push the production warning off line one. Every segment reads state
  # the shell already has or files p10k caches; none runs a command per prompt.
  typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(dir vcs newline prompt_char)
  typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(
    status command_execution_time background_jobs direnv virtualenv
    kubecontext aws newline context time
  )

  typeset -g POWERLEVEL9K_MODE=nerdfont-v3
  typeset -g POWERLEVEL9K_ICON_PADDING=none
  typeset -g POWERLEVEL9K_ICON_BEFORE_CONTENT=true
  typeset -g POWERLEVEL9K_BACKGROUND=
  typeset -g POWERLEVEL9K_{LEFT,RIGHT}_{LEFT,RIGHT}_WHITESPACE=
  typeset -g POWERLEVEL9K_{LEFT,RIGHT}_SUBSEGMENT_SEPARATOR=' '
  typeset -g POWERLEVEL9K_{LEFT,RIGHT}_SEGMENT_SEPARATOR=
  typeset -g POWERLEVEL9K_PROMPT_ADD_NEWLINE=false
  typeset -g POWERLEVEL9K_MULTILINE_{FIRST,NEWLINE,LAST}_PROMPT_PREFIX=
  typeset -g POWERLEVEL9K_MULTILINE_{FIRST,NEWLINE,LAST}_PROMPT_SUFFIX=

  typeset -g POWERLEVEL9K_PROMPT_CHAR_OK_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND='#9ece6a'
  typeset -g POWERLEVEL9K_PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND='#f7768e'
  typeset -g POWERLEVEL9K_PROMPT_CHAR_{OK,ERROR}_VIINS_CONTENT_EXPANSION='❯'
  typeset -g POWERLEVEL9K_PROMPT_CHAR_LEFT_PROMPT_LAST_SEGMENT_END_SYMBOL=''
  typeset -g POWERLEVEL9K_PROMPT_CHAR_LEFT_PROMPT_FIRST_SEGMENT_START_SYMBOL=

  # Inside a repository the path starts at its root. A path longer than 40
  # columns has its middle directories cut to their shortest unique prefix,
  # which still tab-completes; the last directory is always whole.
  typeset -g POWERLEVEL9K_DIR_FOREGROUND='#7aa2f7'
  typeset -g POWERLEVEL9K_DIR_SHORTENED_FOREGROUND='#565f89'
  typeset -g POWERLEVEL9K_DIR_ANCHOR_FOREGROUND='#7dcfff'
  typeset -g POWERLEVEL9K_DIR_ANCHOR_BOLD=true
  typeset -g POWERLEVEL9K_SHORTEN_FOLDER_MARKER='(.git)'
  typeset -g POWERLEVEL9K_DIR_TRUNCATE_BEFORE_MARKER=first
  typeset -g POWERLEVEL9K_SHORTEN_STRATEGY=truncate_to_unique
  typeset -g POWERLEVEL9K_SHORTEN_DELIMITER=
  typeset -g POWERLEVEL9K_SHORTEN_DIR_LENGTH=1
  typeset -g POWERLEVEL9K_DIR_MAX_LENGTH=40

  # Git through gitstatusd, which answers asynchronously: the branch, then
  # *N staged, !N unstaged, ?N untracked, ⇡N/⇣N ahead and behind, ≡N
  # stashes, @<hash> on a detached HEAD, and an action such as a rebase. In a
  # large repository the prompt is drawn at once and the status fills in when
  # gitstatusd answers.
  typeset -g POWERLEVEL9K_VCS_BACKENDS=(git)
  typeset -g POWERLEVEL9K_VCS_CLEAN_FOREGROUND='#9ece6a'
  typeset -g POWERLEVEL9K_VCS_MODIFIED_FOREGROUND='#e0af68'
  typeset -g POWERLEVEL9K_VCS_UNTRACKED_FOREGROUND='#7dcfff'
  typeset -g POWERLEVEL9K_VCS_CONFLICTED_FOREGROUND='#ff9e64'
  typeset -g POWERLEVEL9K_VCS_LOADING_FOREGROUND='#565f89'
  # The branch icon alone, not git's logo as well.
  typeset -g POWERLEVEL9K_VCS_VISUAL_IDENTIFIER_EXPANSION=
  typeset -g POWERLEVEL9K_VCS_STAGED_ICON='*'
  typeset -g POWERLEVEL9K_VCS_UNSTAGED_ICON='!'
  typeset -g POWERLEVEL9K_VCS_UNTRACKED_ICON='?'
  typeset -g POWERLEVEL9K_VCS_INCOMING_CHANGES_ICON='⇣'
  typeset -g POWERLEVEL9K_VCS_OUTGOING_CHANGES_ICON='⇡'
  typeset -g POWERLEVEL9K_VCS_STASH_ICON='≡'
  typeset -g POWERLEVEL9K_VCS_COMMIT_ICON='@'
  # Each mark with its count, not the mark alone.
  typeset -g POWERLEVEL9K_VCS_{STAGED,UNSTAGED,UNTRACKED,CONFLICTED,COMMITS_AHEAD,COMMITS_BEHIND}_MAX_NUM=-1
  # Count dirty files in a repository of any size (-1: no index size limit).
  typeset -g POWERLEVEL9K_VCS_MAX_INDEX_SIZE_DIRTY=-1

  typeset -g POWERLEVEL9K_STATUS_OK=false
  typeset -g POWERLEVEL9K_STATUS_ERROR=true
  typeset -g POWERLEVEL9K_STATUS_ERROR_FOREGROUND='#f7768e'
  # A command that took 3 s or more, as 1m 5s.
  typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_THRESHOLD=3
  typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_PRECISION=0
  typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_FORMAT='d h m s'
  typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_FOREGROUND='#e0af68'
  typeset -g POWERLEVEL9K_BACKGROUND_JOBS_FOREGROUND='#9ece6a'

  typeset -g POWERLEVEL9K_DIRENV_FOREGROUND='#e0af68'
  typeset -g POWERLEVEL9K_VIRTUALENV_FOREGROUND='#73daca'
  typeset -g POWERLEVEL9K_VIRTUALENV_SHOW_PYTHON_VERSION=false
  typeset -g POWERLEVEL9K_VIRTUALENV_{LEFT,RIGHT}_DELIMITER=

  # Always shown, not only while typing kubectl or aws: the context and the
  # profile are what a command will act on. kubecontext reads the files
  # KUBECONFIG names and caches the result until one of them changes; aws reads
  # AWS_VAULT, AWSUME_PROFILE, AWS_PROFILE and AWS_REGION, and runs nothing.
  # A name with "prod" in it turns red and bold, as in the previous setup.
  typeset -g POWERLEVEL9K_KUBECONTEXT_CLASSES=('*prod*' PROD '*' DEFAULT)
  typeset -g POWERLEVEL9K_KUBECONTEXT_DEFAULT_FOREGROUND='#bb9af7'
  typeset -g POWERLEVEL9K_KUBECONTEXT_PROD_FOREGROUND='#f7768e'
  typeset -g POWERLEVEL9K_KUBECONTEXT_{DEFAULT,PROD}_CONTENT_EXPANSION='${P9K_KUBECONTEXT_CLOUD_CLUSTER:-${P9K_KUBECONTEXT_NAME}}${${:-/$P9K_KUBECONTEXT_NAMESPACE}:#/default}'
  typeset -g POWERLEVEL9K_KUBECONTEXT_PROD_CONTENT_EXPANSION="%B$POWERLEVEL9K_KUBECONTEXT_PROD_CONTENT_EXPANSION"
  typeset -g POWERLEVEL9K_AWS_CLASSES=('*prod*' PROD '*' DEFAULT)
  typeset -g POWERLEVEL9K_AWS_DEFAULT_FOREGROUND='#ff9e64'
  typeset -g POWERLEVEL9K_AWS_PROD_FOREGROUND='#f7768e'
  typeset -g POWERLEVEL9K_AWS_CONTENT_EXPANSION='${P9K_AWS_PROFILE//\%/%%}${P9K_AWS_REGION:+ ${P9K_AWS_REGION//\%/%%}}'
  typeset -g POWERLEVEL9K_AWS_PROD_CONTENT_EXPANSION="%B$POWERLEVEL9K_AWS_CONTENT_EXPANSION"

  # user@host only over SSH or as root, where it says which machine a command
  # runs on; on the local desk it is left out.
  typeset -g POWERLEVEL9K_CONTEXT_ROOT_FOREGROUND='#f7768e'
  typeset -g POWERLEVEL9K_CONTEXT_{REMOTE,REMOTE_SUDO}_FOREGROUND='#e0af68'
  typeset -g POWERLEVEL9K_CONTEXT_ROOT_TEMPLATE='%B%n@%m'
  typeset -g POWERLEVEL9K_CONTEXT_{REMOTE,REMOTE_SUDO}_TEMPLATE='%n@%m'
  typeset -g POWERLEVEL9K_CONTEXT_{DEFAULT,SUDO}_{CONTENT,VISUAL_IDENTIFIER}_EXPANSION=

  typeset -g POWERLEVEL9K_TIME_FOREGROUND='#565f89'
  typeset -g POWERLEVEL9K_TIME_FORMAT='%D{%H:%M:%S}'
  # The time a command started stays on its line instead of ticking.
  typeset -g POWERLEVEL9K_TIME_UPDATE_ON_COMMAND=false

  # The prompt from the last session is drawn while .zshrc still runs. verbose
  # warns when something prints during start-up, which instant prompt would
  # otherwise garble.
  typeset -g POWERLEVEL9K_INSTANT_PROMPT=verbose
  typeset -g POWERLEVEL9K_TRANSIENT_PROMPT=off
  typeset -g POWERLEVEL9K_DISABLE_HOT_RELOAD=true
}
