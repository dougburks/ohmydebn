#!/bin/bash

if [ ! -f ~/.local/state/ohmydebn ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring git"
  # Set common git aliases, keeping any of the same name the user already
  # has (OhMyDebn is often installed on a system that's been in use).
  while read -r GIT_ALIAS GIT_COMMAND; do
    git config --global --get "alias.$GIT_ALIAS" >/dev/null ||
      git config --global "alias.$GIT_ALIAS" "$GIT_COMMAND"
  done <<'EOF'
co checkout
br branch
ci commit
st status
EOF
fi
