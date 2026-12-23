# shellcheck shell=bash
# Dotfiles: render templates from dotfiles/ with {{VAR}} substitution,
# back up anything that differs, record managed files for rollback.

# effective_editor — don't point EDITOR at an editor the profile didn't install
effective_editor() {
  local ed; ed="$(cfg EDITOR)"
  if [ "$(cfg PROFILE)" = "minimal" ]; then
    case "$ed" in nvim|vim|emacs*) printf 'vi'; return 0 ;; esac
  fi
  printf '%s' "$ed"
}

# render_template SRC — substitute {{USER}} {{HOME}} {{GIT_NAME}} {{GIT_EMAIL}}
# {{EDITOR}} {{KERNEL_DIR}}; unknown {{...}} is an error (catch typos early).
# The gitconfig [user] section is omitted when GIT_NAME/GIT_EMAIL are unset,
# so an unconfigured identity never clobbers an existing one.
render_template() {
  local src="$1" content
  content="$(cat "$src")"
  if [ "$(basename "$src")" = "gitconfig" ] \
     && { [ -z "$(cfg GIT_NAME)" ] || [ -z "$(cfg GIT_EMAIL)" ]; }; then
    content="$(printf '%s\n' "$content" | grep -v -e '^\[user\]$' \
      -e 'name = {{GIT_NAME}}' -e 'email = {{GIT_EMAIL}}')"
  fi
  content="${content//\{\{USER\}\}/${USER:-$(id -un)}}"
  content="${content//\{\{HOME\}\}/$HOME}"
  content="${content//\{\{GIT_NAME\}\}/$(cfg GIT_NAME)}"
  content="${content//\{\{GIT_EMAIL\}\}/$(cfg GIT_EMAIL)}"
  content="${content//\{\{EDITOR\}\}/$(effective_editor)}"
  content="${content//\{\{KERNEL_DIR\}\}/$(cfg KERNEL_DIR)}"
  case "$content" in
    *'{{'*'}}'*) die "unresolved template variable in $src" ;;
  esac
  printf '%s\n' "$content"
}

# dotfile_map — "template-name<TAB>destination" lines, profile-aware:
# minimal gets only git/tmux; shell and cargo configs follow the sets
# that install the tools they configure.
dotfile_map() {
  printf 'gitconfig\t%s\n' "$HOME/.gitconfig"
  printf 'tmux.conf\t%s\n' "$HOME/.tmux.conf"
  if [ "$(cfg PROFILE)" != "minimal" ]; then
    printf 'zshrc\t%s\n' "$HOME/.zshrc"
    printf 'fish-config.fish\t%s\n' "$HOME/.config/fish/config.fish"
    printf 'cargo-config.toml\t%s\n' "$HOME/.cargo/config.toml"
    printf 'rustfmt.toml\t%s\n' "$HOME/.config/rustfmt/rustfmt.toml"
  fi
}

cmd_dotfiles() {
  local sub="${1:-apply}" name dest tmp
  case "$sub" in
    list) dotfile_map ;;
    diff|apply)
      if [ -z "$(cfg GIT_NAME)" ] || [ -z "$(cfg GIT_EMAIL)" ]; then
        warn "GIT_NAME/GIT_EMAIL unset in $PIKA_CONFIG — gitconfig will omit [user] (existing identity kept)"
      fi
      while IFS="$(printf '\t')" read -r name dest; do
        tmp="$(mktemp)"
        render_template "$PIKA_ROOT/dotfiles/$name" > "$tmp"
        if [ "$sub" = "diff" ]; then
          if [ -f "$dest" ]; then diff -u "$dest" "$tmp" || true
          else log "would create: $dest"; fi
        else
          install_file "$tmp" "$dest"
        fi
        rm -f "$tmp"
      done <<PIKA_EOF
$(dotfile_map)
PIKA_EOF
      ;;
    *) die "usage: pika dotfiles list|diff|apply" ;;
  esac
}
