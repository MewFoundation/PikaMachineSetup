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

cmd_rollback() { # restore latest backup per file + remove created tree files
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
  [ -f "$manifest" ] && { log "backups (oldest first):"; cat "$manifest"; }
  confirm "Restore backups and remove kernel-tree files pika created (unchanged ones only)?" || die "aborted"
  tree_rollback
  [ -f "$manifest" ] || return 0
  # last line per original path wins
  awk -F'\t' '{last[$2]=$3} END {for (k in last) print k "\t" last[k]}' "$manifest" \
    | while IFS="$(printf '\t')" read -r orig bak; do
        if [ -f "$bak" ]; then
          case "$orig" in
            /etc/*) run sudo cp -a "$bak" "$orig" ;;
            *) run cp -a "$bak" "$orig" ;;
          esac
          log "restored: $orig"
        else
          warn "backup missing, skipped: $bak"
        fi
      done
}
