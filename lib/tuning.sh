# shellcheck shell=bash
# System tuning for kernel development + PikaOS rolling-release safety.
# Every system file is backed up first; nothing applies without confirm.

cmd_tuning() {
  local sub="${1:-apply}" tmp
  case "$sub" in
    show)
      cat "$PIKA_ROOT/config/sysctl-kernel-dev.conf"
      ;;
    apply)
      tmp="$(mktemp)"; cp "$PIKA_ROOT/config/sysctl-kernel-dev.conf" "$tmp"
      log "sysctl: inotify watches, ptrace_scope=0 (gdb), perf paranoia, swappiness"
      if confirm "Install /etc/sysctl.d/99-pika-kernel-dev.conf and apply?"; then
        install_system_file "$tmp" /etc/sysctl.d/99-pika-kernel-dev.conf
        # apply only pika's file, not every sysctl file on the machine
        run sudo sysctl -p /etc/sysctl.d/99-pika-kernel-dev.conf
      else
        warn "sysctl step skipped"
      fi
      rm -f "$tmp"

      if [ "$(cfg ZRAM_ENABLE)" = "1" ]; then
        tmp="$(mktemp)"; cp "$PIKA_ROOT/config/zram-generator.conf" "$tmp"
        if confirm "Install zram config (needs systemd-zram-generator)?"; then
          install_system_file "$tmp" /etc/systemd/zram-generator.conf
          warn "zram takes effect after reboot (or: sudo systemctl start systemd-zram-setup@zram0)"
        fi
        rm -f "$tmp"
      fi

      log "build tmpfs: mount -t tmpfs -o size=$(cfg BUILD_TMPFS_SIZE) tmpfs $(cfg KERNEL_DIR)/target-tmpfs"
      log "(not added to fstab automatically — see docs/tuning.md; a full tmpfs target dir can OOM a small machine)"
      log "CPU governor: for consistent kernel build/bench times use 'performance' while plugged in:"
      log "  sudo cpupower frequency-set -g performance   (linux-cpupower; reversible, not persisted by pika)"
      ;;
    *) die "usage: pika tuning show|apply" ;;
  esac
}

# Rolling-release safety for Debian unstable: pinning, listbugs, snapshots.
cmd_rolling() {
  local sub="${1:-status}" tmp
  case "$sub" in
    status)
      log "os: $(os_pretty) ($(os_id))"
      is_pikaos && log "PikaOS detected (Debian unstable based, rolling)"
      log "apt sources:"
      grep -rh '^deb' /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | head -10 || true
      grep -rh -e '^URIs:' -e '^Suites:' /etc/apt/sources.list.d/*.sources 2>/dev/null | head -10 || true
      log "held packages:"; apt-mark showhold 2>/dev/null || true
      if have timeshift; then log "timeshift: present"; else warn "timeshift not found"; fi
      if have btrfs && findmnt -no FSTYPE / 2>/dev/null | grep -q btrfs; then
        log "root filesystem: btrfs (snapshots possible)"
      fi
      ;;
    pin)
      tmp="$(mktemp)"; cp "$PIKA_ROOT/config/apt-preferences-pika" "$tmp"
      log "pinning: keep PikaOS/Debian unstable primary; experimental only on explicit -t experimental"
      if confirm "Install /etc/apt/preferences.d/pika?"; then
        install_system_file "$tmp" /etc/apt/preferences.d/pika
      else
        warn "apt pinning skipped"
      fi
      rm -f "$tmp"
      ;;
    snapshot)
      snapshot_now
      ;;
    upgrade)
      # Never a silent full upgrade: snapshot first, show, confirm, then upgrade.
      if ! snapshot_now; then
        confirm "No snapshot taken. Upgrade anyway?" || die "aborted — snapshot first (install timeshift or snapper)"
      fi
      run sudo apt-get update
      log "upgradable packages:"
      apt list --upgradable 2>/dev/null | head -50 || true
      confirm "Proceed with apt-get upgrade (listbugs/listchanges will gate serious bugs)?" || die "aborted"
      run sudo apt-get upgrade
      warn "check for new kernels / reboot need: needrestart; keep previous kernel until the new one boots"
      ;;
    *) die "usage: pika rolling status|pin|snapshot|upgrade" ;;
  esac
}

snapshot_now() { # returns 1 when no snapshot was taken
  [ "$PIKA_DRY_RUN" = "1" ] && { printf '[dry-run] snapshot before upgrade\n'; return 0; }
  local tool; tool="$(cfg SNAPSHOT_TOOL)"
  if [ "$tool" = "auto" ]; then
    if have timeshift; then tool="timeshift"
    elif have snapper; then tool="snapper"
    else tool="none"; fi
  fi
  case "$tool" in
    timeshift)
      confirm "Create a timeshift snapshot now?" || { warn "snapshot skipped"; return 1; }
      run sudo timeshift --create --comments "pika pre-upgrade $(date +%F-%H%M)" --tags O
      ;;
    snapper)
      confirm "Create a snapper snapshot now?" || { warn "snapshot skipped"; return 1; }
      run sudo snapper create --description "pika pre-upgrade $(date +%F-%H%M)"
      ;;
    none)
      warn "no snapshot tool found (timeshift/snapper) — install one before big upgrades on unstable"
      return 1
      ;;
    *) die "unknown SNAPSHOT_TOOL '$tool' (auto|timeshift|snapper|none)" ;;
  esac
}
