# shellcheck shell=bash
# Kernel workspace scaffolding + build/run/debug wrappers (Rust no_std).

cmd_new_kernel() { # pika new-kernel DIR [NAME]
  local dir="${1:?usage: pika new-kernel DIR [NAME]}" name="${2:-}"
  [ -e "$dir" ] && die "$dir already exists — refusing to overwrite"
  [ -n "$name" ] || name="$(basename "$dir")"
  case "$name" in *[!a-z0-9_-]*) die "kernel name must be lowercase [a-z0-9_-]: $name" ;; esac
  log "scaffolding Rust kernel '$name' in $dir"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] copy templates/kernel -> %s (name=%s)\n' "$dir" "$name"
    return 0
  fi
  mkdir -p "$dir"
  cp -a "$PIKA_ROOT/templates/kernel/." "$dir/"
  # substitute kernel name in scaffold files
  grep -rl '__KERNEL_NAME__' "$dir" | while IFS= read -r f; do
    sed -i "s/__KERNEL_NAME__/$name/g" "$f"
  done
  ( cd "$dir" && git init -q && git add -A )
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
