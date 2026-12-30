#!/bin/bash

if ! /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "zsh"; then
  return 0
fi

ZSHRC_STATE=~/.local/state/ohmydebn-config/zshrc-20260116
if [ ! -f $ZSHRC_STATE ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring Zsh"
  ZSHRC=~/.zshrc
  if [ -f $ZSHRC ]; then
    mv "$ZSHRC" "$ZSHRC-backup-$(date +%Y%m%d-%H%M%S)"
  fi
  mkdir -p ~/.config
  cp -av /usr/share/ohmydebn/config/.zshrc $ZSHRC
  mkdir -p ~/.local/state/ohmydebn-config
  touch $ZSHRC_STATE
fi

for FILE in ~/.bashrc ~/.xsessionrc ~/.zshrc; do
  # ~/.xsessionrc is sourced by /etc/X11/Xsession under /bin/sh (dash on
  # Debian), for every X login and for XRDP sessions alike. The PATH block
  # OhMyDebn used to append was Bash syntax (`[[ ... ]]`), which dash
  # reports as "[[: not found" in ~/.xsession-errors on every login. Not
  # fatal - it sits in an `if` condition, so Xsession's `set -e` doesn't
  # trip, and the negated not-found status still exports PATH - but noise
  # with a real error's shape. Convert an old block in place (once: the
  # grep keeps untouched files untouched) to the POSIX form appended below.
  if grep -Fq 'if ! [[ "$PATH" =~ "/usr/share/ohmydebn/bin:" ]]; then' "$FILE" 2>/dev/null; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Updating PATH block in $FILE to POSIX sh syntax"
    sed -i '\#^if ! \[\[ "\$PATH" =~ "/usr/share/ohmydebn/bin:" \]\]; then$#,/^fi$/c\
case ":$PATH:" in\
  *:/usr/share/ohmydebn/bin:*) ;;\
  *) export PATH="/usr/share/ohmydebn/bin:$PATH" ;;\
esac' "$FILE"
  fi

  if ! grep -F '# Update PATH to include OhMyDebn binaries' "$FILE" >/dev/null 2>&1; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Updating PATH in $FILE"
    cat <<'EOF' >>"$FILE"

# Update PATH to include OhMyDebn binaries
case ":$PATH:" in
  *:/usr/share/ohmydebn/bin:*) ;;
  *) export PATH="/usr/share/ohmydebn/bin:$PATH" ;;
esac
EOF
  fi
done

GRC_STATE=~/.local/state/ohmydebn-config/grc
if [ ! -f $GRC_STATE ]; then
  cat <<EOF >>~/.zshrc

# Use grc to colorize some standard commands
[[ -s "/etc/grc.zsh" ]] && source /etc/grc.zsh
EOF
  touch $GRC_STATE
fi

COLOR_MAN_STATE=~/.local/state/ohmydebn-config/color-man
if [ ! -f $COLOR_MAN_STATE ]; then
  cat <<EOF >>~/.zshrc

# Color man pages with bat
export MANROFFOPT="-c"
export MANPAGER="sh -c 'col -bx | bat -l man -p'"
EOF
  touch $COLOR_MAN_STATE
fi

PI_ALIAS_STATE=~/.local/state/ohmydebn-config/pi-alias
if [ ! -f $PI_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Pi CLI coding agent, run in the current terminal
alias pi='/usr/share/ohmydebn/bin/ohmydebn-pi-cli'
EOF
  touch $PI_ALIAS_STATE
fi

CODEX_ALIAS_STATE=~/.local/state/ohmydebn-config/codex-alias
if [ ! -f $CODEX_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Codex (OpenAI) CLI coding agent, run in the current terminal
alias codex='/usr/share/ohmydebn/bin/ohmydebn-codex-cli'
EOF
  touch $CODEX_ALIAS_STATE
fi

GROK_ALIAS_STATE=~/.local/state/ohmydebn-config/grok-alias
if [ ! -f $GROK_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Grok Build (xAI) CLI coding agent, run in the current terminal
alias grok='/usr/share/ohmydebn/bin/ohmydebn-grok-cli'
EOF
  touch $GROK_ALIAS_STATE
fi

CRUSH_ALIAS_STATE=~/.local/state/ohmydebn-config/crush-alias
if [ ! -f $CRUSH_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Crush (Charm) CLI coding agent, run in the current terminal
alias crush='/usr/share/ohmydebn/bin/ohmydebn-crush-cli'
EOF
  touch $CRUSH_ALIAS_STATE
fi

OMP_ALIAS_STATE=~/.local/state/ohmydebn-config/omp-alias
if [ ! -f $OMP_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Oh My Pi (Stencil Labs) CLI coding agent, run in the current terminal
alias omp='/usr/share/ohmydebn/bin/ohmydebn-omp-cli'
EOF
  touch $OMP_ALIAS_STATE
fi

OPENCODE_CLI_ALIAS_STATE=~/.local/state/ohmydebn-config/opencode-cli-alias
if [ ! -f $OPENCODE_CLI_ALIAS_STATE ]; then
  sed -i "s#^alias c='/usr/bin/opencode-cli'\$#alias c='/usr/share/ohmydebn/bin/ohmydebn-opencode-cli'#" ~/.zshrc
  touch $OPENCODE_CLI_ALIAS_STATE
fi

CLAUDE_ALIAS_STATE=~/.local/state/ohmydebn-config/claude-alias
if [ ! -f $CLAUDE_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Claude Code CLI, run in the current terminal
alias claude='/usr/share/ohmydebn/bin/ohmydebn-claude-code-cli'
EOF
  touch $CLAUDE_ALIAS_STATE
fi

# herdr is on PATH already; the alias runs it through ohmydebn-herdr-cli,
# which installs it first when it isn't there, like the other AI aliases.
HERDR_ALIAS_STATE=~/.local/state/ohmydebn-config/herdr-alias
if [ ! -f $HERDR_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# herdr, terminal workspace for AI coding agents, run in the current terminal
alias herdr='/usr/share/ohmydebn/bin/ohmydebn-herdr-cli'
EOF
  touch $HERDR_ALIAS_STATE
fi

AI_CLI_ALIAS_STATE=~/.local/state/ohmydebn-config/ai-cli-alias
if [ ! -f $AI_CLI_ALIAS_STATE ]; then
  cat <<EOF >>~/.zshrc

# Default AI assistant, run in the current terminal (or opened on \$PWD for
# GUI defaults like VS Code/ChatGPT)
alias a='/usr/share/ohmydebn/bin/ohmydebn-ai-cli'
EOF
  touch $AI_CLI_ALIAS_STATE
fi

# Faster prompts, enough that holding Enter no longer lags: zsh-autosuggestions
# binds its widgets once rather than before every prompt, and Starship's right
# prompt is switched off - empty in OhMyDebn's config, it still ran Starship a
# second time for every prompt. A config that sets right_format keeps it.
# Appended, so it comes after `starship init`, which sets RPROMPT.
PROMPT_SPEED_STATE=~/.local/state/ohmydebn-config/prompt-speed-20261018
if [ ! -f $PROMPT_SPEED_STATE ]; then
  cat <<'EOF' >>~/.zshrc

# Faster prompts: autosuggestions binds its widgets once, and Starship's right
# prompt (empty unless starship.toml sets right_format) isn't drawn
ZSH_AUTOSUGGEST_MANUAL_REBIND=1
() {
  local config=${STARSHIP_CONFIG:-$HOME/.config/starship.toml}
  [[ -r $config && "$(<$config)" == *right_format* ]] || RPROMPT=''
}
EOF
  touch $PROMPT_SPEED_STATE
fi
