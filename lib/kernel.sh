# shellcheck shell=bash
# Kernel workspace scaffolding + build/run/debug wrappers (Rust no_std).

cmd_new_kernel() { # pika new-kernel [DIR] [NAME] — default DIR is <tree>/kernel
  local dir="${1:-}" name="${2:-}"
  if [ -z "$dir" ]; then
    dir="$(tree_root)/kernel"
    [ -n "$name" ] || name="oblique"
    # make sure the tree exists first (idempotent, never overwrites)
    cmd_tree_init
  fi
  [ -n "$name" ] || name="$(basename "$dir")"
  case "$name" in *[!a-z0-9_-]*) die "kernel name must be lowercase [a-z0-9_-]: $name" ;; esac
  # Refuse to overwrite a real project; merging into a tree-init placeholder
  # dir (only README.md/.gitkeep) is fine and never overwrites existing files.
  if [ -e "$dir/Cargo.toml" ]; then
    die "$dir already contains a Cargo project — refusing to overwrite"
  fi
  if [ -d "$dir" ]; then
    local extra
    extra="$(find "$dir" -mindepth 1 -maxdepth 1 ! -name README.md ! -name .gitkeep -print -quit)"
    [ -z "$extra" ] || die "$dir already exists and is not empty ($extra) — refusing to overwrite"
  fi
  log "scaffolding Rust kernel '$name' in $dir"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] copy templates/kernel -> %s (name=%s, no overwrite)\n' "$dir" "$name"
    return 0
  fi
  mkdir -p "$dir"
  # copy template files only where they do not already exist
  ( cd "$PIKA_ROOT/templates/kernel" && find . -type f -print0 ) | \
  while IFS= read -r -d '' f; do
    if [ -e "$dir/$f" ] && [ "$f" = "./README.md" ] \
       && grep -qx '# kernel — main kernel crate (scaffold with: pika new-kernel)' "$dir/$f"; then
      # replace only pika's own tree-init placeholder README
      cp -a "$PIKA_ROOT/templates/kernel/$f" "$dir/$f"
      log "replaced tree placeholder: $dir/$f"
    elif [ -e "$dir/$f" ]; then
      log "exists, left untouched: $dir/$f"
    else
      mkdir -p "$dir/$(dirname "$f")"
      cp -a "$PIKA_ROOT/templates/kernel/$f" "$dir/$f"
    fi
  done
  # substitute kernel name in scaffold files
  grep -rl '__KERNEL_NAME__' "$dir" | while IFS= read -r f; do
    sed -i "s/__KERNEL_NAME__/$name/g" "$f"
  done
  if [ ! -d "$dir/.git" ]; then
    ( cd "$dir" && git init -q && git add -A )
  fi
  log "done. Next:"
  log "  cd $dir && pika kernel build && pika kernel run"
  log "  (bootloader: 'bootloader' crate by default; Limine/GRUB notes in README.md)"
}

cmd_kernel() {
  local sub="${1:-build}"; shift || true
  local target="x86_64-unknown-none"
  case "$sub" in
    build)
      run cargo build --target "$target" "$@"
      ;;
    run)
      log "building then booting in QEMU (serial on stdio, Ctrl-A X to quit)"
      run cargo build --target "$target"
      local elf="target/$target/debug/$(basename "$PWD")"
      [ "$PIKA_DRY_RUN" = "1" ] || [ -f "$elf" ] || die "kernel ELF not found at $elf — set the binary name or build first"
      run qemu-system-x86_64 -kernel "$elf" -serial stdio -display none \
        -m 512M -no-reboot -no-shutdown
      ;;
    run-uefi)
      log "UEFI boot via OVMF (needs a bootable ESP image — see kernel README)"
      run qemu-system-x86_64 -bios /usr/share/OVMF/OVMF_CODE.fd -m 512M \
        -serial stdio -no-reboot "$@"
      ;;
    debug)
      log "QEMU with GDB stub on :1234 (paused). In another terminal:"
      log "  gdb -ex 'target remote :1234' target/$target/debug/<kernel>"
      run qemu-system-x86_64 -kernel "target/$target/debug/$(basename "$PWD")" \
        -serial stdio -display none -m 512M -s -S
      ;;
    test)
      run cargo test "$@"
      ;;
    *) die "usage: pika kernel build|run|run-uefi|debug|test" ;;
  esac
}
