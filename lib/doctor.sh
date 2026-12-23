# shellcheck shell=bash
# doctor / status / apply / rollback / init.

check_tool() { # name [version-cmd...]
  local name="$1"; shift
  if have "$name"; then
    local v=""
    [ $# -gt 0 ] && v="$("$@" 2>/dev/null | head -1 || true)"
    printf '  ok    %-16s %s\n' "$name" "$v"
  else
    printf '  MISS  %-16s\n' "$name"
  fi
}

cmd_doctor() {
  log "pika $PIKA_VERSION doctor"
  log "os: $(os_pretty) (id=$(os_id)) arch=$(uname -m) kernel=$(uname -r)"
  if is_pikaos; then log "PikaOS: yes"
  elif is_debian_family; then warn "not PikaOS, but Debian-family — apt paths should still work"
  else warn "not Debian-family — apt commands will not work here"; fi
  log "profile: $(cfg PROFILE)   config: $PIKA_CONFIG   state: $PIKA_STATE"
  if [ -z "$(cfg GIT_NAME)" ] || [ -z "$(cfg GIT_EMAIL)" ]; then
    warn "GIT_NAME/GIT_EMAIL unset — set them in $PIKA_CONFIG before committing"
  fi
  log "tools:"
  check_tool git git --version
  check_tool gh gh --version
  check_tool rustup rustup --version
  check_tool cargo cargo --version
  check_tool rustc rustc --version
  check_tool qemu-system-x86_64 qemu-system-x86_64 --version
  check_tool gdb gdb --version
  check_tool clang clang --version
  check_tool mold mold --version
  check_tool cmake cmake --version
  check_tool ninja ninja --version
  check_tool rg rg --version
  check_tool tmux tmux -V
  check_tool podman podman --version
  if have rustup; then
    log "rust targets installed:"
    rustup target list --installed 2>/dev/null | sed 's/^/  /' || true
    local t
    for t in $RUST_TARGETS; do
      rustup target list --installed 2>/dev/null | grep -qx "$t" \
        || warn "rust target missing: $t (pika rust install)"
    done
  fi
  log "disk (home):"; df -h "$HOME" | tail -1 | sed 's/^/  /'
  cmd_tree_status
  local missing; missing="$(profile_packages "$(cfg PROFILE)" | packages_missing | wc -l)"
  log "profile packages missing: $missing (pika packages missing)"
}

cmd_status() {
  log "profile: $(cfg PROFILE)"
  log "managed files: $(wc -l < "$PIKA_STATE/managed-files.txt" 2>/dev/null || echo 0)"
  log "backups: $(ls "$PIKA_STATE/backups" 2>/dev/null | grep -vc manifest || echo 0)"
  log "watch file: $(cfg WATCH_FILE)"
  cmd_tree_status
  cmd_rolling status
}

cmd_init() {
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] create config %s (if missing) + watch file\n' "$PIKA_CONFIG"
  else
    state_init
    mkdir -p "$(dirname "$PIKA_CONFIG")"
    if [ -f "$PIKA_CONFIG" ]; then
      log "config exists: $PIKA_CONFIG"
    else
      cp "$PIKA_ROOT/config/pika.conf.example" "$PIKA_CONFIG"
      log "created $PIKA_CONFIG — edit GIT_NAME/GIT_EMAIL/PROFILE, then: pika apply --dry-run"
      # pick up KERNEL_TREE_ROOT etc. from the config just created
      config_load
    fi
    cmd_monitor init
  fi
  cmd_tree_init
}

# apply: the whole setup, in safe order. Dry-run first run is the default
# recommendation; --yes skips prompts but never skips backups.
cmd_apply() {
  log "applying profile '$(cfg PROFILE)' (dry-run=$PIKA_DRY_RUN)"
  if [ -z "$(cfg GIT_NAME)" ] || [ -z "$(cfg GIT_EMAIL)" ]; then
    warn "GIT_NAME/GIT_EMAIL unset — gitconfig [user] will be omitted, existing identity kept"
  fi
  is_debian_family || warn "not Debian-family: apt steps will fail on this machine"
  cmd_tree_init
  cmd_packages install
  cmd_rust install
  cmd_dotfiles apply
  cmd_tuning apply
  cmd_rolling pin
  cmd_packages hold
  log "apply complete. Verify with: pika doctor"
}

cmd_rollback() { # undo first apply: remove created files, restore originals
  local manifest="$PIKA_STATE/backups/manifest.tsv"
  local tree_manifest_file; tree_manifest_file="$(tree_manifest)"
  if [ ! -f "$manifest" ] && [ ! -f "$tree_manifest_file" ]; then
    die "no backups or kernel-tree manifest recorded yet"
  fi
  if [ "${1:-}" = "--list" ]; then
    [ -f "$manifest" ] && cat "$manifest"
    [ -f "$tree_manifest_file" ] && { log "kernel tree manifest:"; cat "$tree_manifest_file"; }
    return 0
  fi
  [ -f "$manifest" ] && { log "managed-file records (oldest first):"; cat "$manifest"; }
  confirm "Undo pika changes: remove files pika created (unchanged ones) and restore pre-pika originals?" || die "aborted"
  tree_rollback
  [ -f "$manifest" ] || return 0
  # EARLIEST record per path decides created-vs-replaced and the original
  # backup; but a created file pika later updated itself is still pika's,
  # so collect every installed sha per path for the unchanged check.
  local -A first_kind=() first_bak=() installed_shas=()
  local ts orig bak kind sha
  while IFS="$(printf '\t')" read -r ts orig bak kind sha; do
    [ -n "$orig" ] || continue
    [ -n "$kind" ] || kind="replaced"   # old 3-field manifest lines
    if [ -z "${first_kind[$orig]:-}" ]; then
      first_kind["$orig"]="$kind"; first_bak["$orig"]="$bak"
    fi
    [ -n "$sha" ] && installed_shas["$orig"]="${installed_shas[$orig]:-} $sha"
  done < "$manifest"
  local cur
  for orig in "${!first_kind[@]}"; do
    kind="${first_kind[$orig]}"; bak="${first_bak[$orig]}"
    case "$kind" in
      created)
        if [ ! -e "$orig" ] && [ ! -L "$orig" ]; then
          log "already gone: $orig"
        else
          cur="$(file_sha "$orig")"
          if [ -n "${installed_shas[$orig]:-}" ] \
             && case " ${installed_shas[$orig]} " in *" $cur "*) false ;; *) true ;; esac; then
            warn "modified since pika created it, kept: $orig"
          else
            case "$orig" in
              /etc/*) run sudo rm -f "$orig" ;;
              *) run rm -f "$orig" ;;
            esac
            log "removed created file: $orig"
          fi
        fi
        ;;
      replaced)
        if [ -f "$bak" ] || [ -L "$bak" ]; then
          case "$orig" in
            /etc/*)
              # restore root-owned, never user-owned, under /etc
              run sudo install -d -m 0755 "$(dirname "$orig")"
              run sudo install -m "$(stat -c '%a' "$bak" 2>/dev/null || echo 644)" \
                -o root -g root "$bak" "$orig"
              ;;
            *)
              if [ "$PIKA_DRY_RUN" = "1" ]; then
                printf '[dry-run] restore %s -> %s\n' "$bak" "$orig"
              else
                mkdir -p "$(dirname "$orig")"
                rm -f "$orig"
                cp -a "$bak" "$orig"
              fi
              ;;
          esac
          log "restored original: $orig"
        else
          warn "backup missing, skipped: $bak"
        fi
        ;;
      *) warn "unknown manifest kind '$kind' for $orig, skipped" ;;
    esac
  done
}
