# shellcheck shell=bash
# Dotfiles: render templates from dotfiles/ with {{VAR}} substitution,
# back up anything that differs, record managed files for rollback.

# render_template SRC — substitute {{USER}} {{HOME}} {{GIT_NAME}} {{GIT_EMAIL}}
# {{EDITOR}} {{KERNEL_DIR}}; unknown {{...}} is an error (catch typos early).
render_template() {
  local src="$1" content
  content="$(cat "$src")"
  content="${content//\{\{USER\}\}/${USER:-$(id -un)}}"
  content="${content//\{\{HOME\}\}/$HOME}"
  content="${content//\{\{GIT_NAME\}\}/$(cfg GIT_NAME)}"
  content="${content//\{\{GIT_EMAIL\}\}/$(cfg GIT_EMAIL)}"
  content="${content//\{\{EDITOR\}\}/$(cfg EDITOR)}"
  content="${content//\{\{KERNEL_DIR\}\}/$(cfg KERNEL_DIR)}"
  case "$content" in
    *'{{'*'}}'*) die "unresolved template variable in $src" ;;
  esac
  printf '%s\n' "$content"
}

# dotfile_map — "template-name<TAB>destination" lines.
dotfile_map() {
  printf 'gitconfig\t%s\n' "$HOME/.gitconfig"
  printf 'zshrc\t%s\n' "$HOME/.zshrc"
  printf 'tmux.conf\t%s\n' "$HOME/.tmux.conf"
  printf 'cargo-config.toml\t%s\n' "$HOME/.cargo/config.toml"
  printf 'rustfmt.toml\t%s\n' "$HOME/.config/rustfmt/rustfmt.toml"
  printf 'fish-config.fish\t%s\n' "$HOME/.config/fish/config.fish"
}

cmd_dotfiles() {
  local sub="${1:-apply}" name dest tmp
  case "$sub" in
    list) dotfile_map ;;
    diff|apply)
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
      done <<EOF
$(dotfile_map)
EOF
      ;;
    *) die "usage: pika dotfiles list|diff|apply" ;;
  esac
}
