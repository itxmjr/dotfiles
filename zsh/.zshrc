#zmodload zsh/zprof   # uncomment this (and `zprof` on the last line) to profile startup

# ===========================================
# PATH  (zsh `path` array: no newline/colon bugs, auto-dedupes)
# ===========================================
export ANDROID_HOME="$HOME/dev/tools/android-sdk"
export CHROME_EXECUTABLE=/usr/bin/google-chrome-stable
export ADB="$ANDROID_HOME/platform-tools/adb"
typeset -U path PATH
path=(
  $HOME/.local/bin
  $HOME/dev/tools/flutter/bin
  $HOME/.pub-cache/bin
  $HOME/.npm-global/bin
  $HOME/.opencode/bin
  $HOME/.openfang/bin
  $HOME/go/bin
  $HOME/.cargo/bin
  $ANDROID_HOME/cmdline-tools/latest/bin
  $ANDROID_HOME/platform-tools
  $path
)

# ===========================================
# EDITORS
# ===========================================
export EDITOR=nvim
export VISUAL=nvim

# ===========================================
# OH-MY-ZSH
# ===========================================
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="candy-kingdom"

# custom completions (uv, uvx) live here; must be in fpath BEFORE oh-my-zsh runs compinit
fpath=($HOME/.zfunc $fpath)

plugins=(
    git
    archlinux
    zsh-autosuggestions
    zsh-syntax-highlighting   # keep last
)

source $ZSH/oh-my-zsh.sh

# ===========================================
# HISTORY
# ===========================================
HISTFILE=~/.zsh_history
HISTSIZE=50000
SAVEHIST=50000
setopt appendhistory
setopt sharehistory
setopt hist_ignore_space
setopt hist_ignore_all_dups
setopt hist_save_no_dups
setopt hist_ignore_dups
setopt hist_find_no_dups

# ===========================================
# COMPLETION  (oh-my-zsh already ran compinit — don't run it twice)
# ===========================================
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' menu select

# ===========================================
# KEYBINDINGS
# ===========================================
# Vi mode
bindkey -v
KEYTIMEOUT=1   # Esc feels instant instead of 0.4s lag

# History search
bindkey '^k' history-search-backward
bindkey '^j' history-search-forward

# autosuggest-accept (Ctrl+Space)
bindkey '^ ' autosuggest-accept

# Expand history expressions (!! !$) on space
bindkey ' ' magic-space

# Open current command buffer in $EDITOR (Ctrl+X e  or  Ctrl+X Ctrl+E)
autoload -Uz edit-command-line
zle -N edit-command-line
bindkey '^Xe' edit-command-line
bindkey '^X^E' edit-command-line

# Clear screen + scrollback (Ctrl+X l)
function clear-screen-and-scrollback() {
  echoti civis >"$TTY"
  printf '%b' '\e[H\e[2J\e[3J' >"$TTY"
  echoti cnorm >"$TTY"
  zle redisplay
}
zle -N clear-screen-and-scrollback
bindkey '^Xl' clear-screen-and-scrollback

# Copy current command buffer to clipboard — Wayland, X11 fallback (Ctrl+X c)
function copy-buffer-to-clipboard() {
  if (( $+commands[wl-copy] )); then
    print -rn -- "$BUFFER" | wl-copy
  elif (( $+commands[xclip] )); then
    print -rn -- "$BUFFER" | xclip -selection clipboard
  else
    zle -M "No clipboard tool (install wl-clipboard or xclip)"
    return
  fi
  zle -M "Copied to clipboard"
}
zle -N copy-buffer-to-clipboard
bindkey '^Xc' copy-buffer-to-clipboard

# ===========================================
# ALIASES — FILE LISTING
# ===========================================
alias ls='eza --icons=auto'
alias la='eza -a --icons=auto'
alias ll='eza -la --icons=auto'
alias lt='eza -a --tree --level=1 --icons=auto'

# ===========================================
# ALIASES — GENERAL
# ===========================================
alias cat='bat'
alias c='clear'
alias icat='kitten icat'
alias kssh='kitten ssh'

# ===========================================
# ALIASES — GLOBAL (usable anywhere in a command)
# ===========================================
alias -g NE='2>/dev/null'           # suppress stderr
alias -g NO='>/dev/null'            # suppress stdout
alias -g NUL='>/dev/null 2>&1'      # suppress both
alias -g J='| jq'                   # pipe to jq
alias -g C='| wl-copy'              # copy to clipboard (Wayland)

# ===========================================
# ALIASES — SUFFIX (open files by extension)
# ===========================================
alias -s json=jless
alias -s md=bat
alias -s txt=bat
alias -s log=bat
alias -s py='$EDITOR'
alias -s js='$EDITOR'
alias -s ts='$EDITOR'
alias -s go='$EDITOR'
alias -s rs='$EDITOR'

# ===========================================
# HOOKS — AUTO VENV ON CD
# ===========================================
autoload -Uz add-zsh-hook

function auto_venv() {
  # Deactivate if we've left the venv's project dir
  if [[ -n "$VIRTUAL_ENV" && "$PWD" != *"${VIRTUAL_ENV:h}"* ]]; then
    deactivate
    return
  fi
  [[ -n "$VIRTUAL_ENV" ]] && return

  local dir="$PWD"
  while [[ "$dir" != "/" ]]; do
    if [[ -f "$dir/.venv/bin/activate" ]]; then
      source "$dir/.venv/bin/activate"
      return
    fi
    dir="${dir:h}"
  done
}

add-zsh-hook chpwd auto_venv
auto_venv   # also run once at shell start (chpwd only fires on cd)

# ===========================================
# TOOLS
# ===========================================
# FZF (Arch's fzf is new enough for --zsh)
(( $+commands[fzf] )) && source <(fzf --zsh)

# Zoxide: `j <dir>` jumps, `ji` is interactive. Builtin cd stays untouched.
(( $+commands[zoxide] )) && eval "$(zoxide init zsh --cmd j)"

# uv / uvx completions: static files in ~/.zfunc (generated by setup script, zero startup cost)
# regenerate after big uv upgrades:
#   uv generate-shell-completion zsh > ~/.zfunc/_uv
#   uvx --generate-shell-completion zsh > ~/.zfunc/_uvx

# ===========================================
# FASTFETCH (startup)
# ===========================================
# Skipped inside nvim's :terminal. Falls back to stock fastfetch if custom config/logo are missing.
if (( $+commands[fastfetch] )) && [[ -z "$NVIM" ]]; then
  _ff_cfg="$HOME/.config/fastfetch/config-pokemon.jsonc"
  _ff_logo="$HOME/.config/fastfetch/mjr.txt"
  if [[ -f "$_ff_cfg" && -f "$_ff_logo" ]]; then
    printf "\033[1;92m"
    fastfetch -c "$_ff_cfg" --logo-type file-raw --logo "$_ff_logo" --logo-height 6
    printf "\033[0m"
  else
    fastfetch
  fi
  unset _ff_cfg _ff_logo
fi

# ===========================================
# SECRETS (API keys etc.) — keep out of this file and out of git
# ===========================================
[[ -f ~/.secrets.zsh ]] && source ~/.secrets.zsh

#zprof
export GPG_TTY=$(tty)


# ===========================================
# CP (competitive programming)
# ===========================================

# cf <contest> <letter>  -> e.g. cf 4 A
cf() {
  local dir=~/dev/cp/cf/$1$2
  mkdir -p "$dir" && cd "$dir" || return
  [ -d test ] || oj d "https://codeforces.com/contest/$1/problem/$2"
  [ -f main.cpp ] || cp ~/dev/cp/cf/template_cf.cpp main.cpp
  zeditor main.cpp
}

# cses <task id>  -> e.g. cses 1068
cses() {
  local dir=~/dev/cp/cses/$1
  mkdir -p "$dir" && cd "$dir" || return
  [ -f test/sample-1.out ] || python3 ~/dev/cp/cses_fetch.py "$1"
  [ -f main.cpp ] || cp ~/dev/cp/cses/template_cses.cpp main.cpp
  zeditor main.cpp
}

# t [dir]  -> debug build (sanitizers + LOCAL dbg macros), runs all samples
t() {
  [ -n "$1" ] && cd ~/dev/cp/cf/"$1"
  g++ -std=c++20 -O2 -Wall -DLOCAL -fsanitize=address,undefined -o code main.cpp && oj t -N -c ./code
}

# tf [dir] -> release build (no sanitizers), real time and memory
tf() {
  [ -n "$1" ] && cd ~/dev/cp/cf/"$1"
  g++ -std=c++20 -O2 -o code_fast main.cpp && oj t -N -c ./code_fast
}
export DISABLE_TELEMETRY=1
export DISABLE_ERROR_REPORTING=1
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
export DO_NOT_TRACK=1   # standard opt-out (hyperframes and many other dev tools)

# Vercel: one CLI login per account
alias vme='vercel --global-config ~/.vercel-personal'
alias vwork='vercel --global-config ~/.vercel-inferacode'
nme()   { neonctl --config-dir ~/.config/neonctl-personal "$@"; }
nwork() { neonctl --config-dir ~/.config/neonctl-inferacode "$@"; }

# Added by flyctl installer
export FLYCTL_INSTALL="$HOME/.fly"
export PATH="$FLYCTL_INSTALL/bin:$PATH"

# pnpm
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in
  ":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac
# pnpm end

# Fly.io: personal / InferaCode accounts (separate login folders)
fme()   { FLY_CONFIG_DIR=~/.fly-personal   fly "$@"; }
fwork() { FLY_CONFIG_DIR=~/.fly-inferacode fly "$@"; }
