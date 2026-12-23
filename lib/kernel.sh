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
  log "  (bootloader_api entry point + builder disk images; Limine/GRUB notes in README.md)"
}

# kernel_bin_name — from kernel/Cargo.toml (the scaffold dir name is NOT
# the binary name: <tree>/kernel holds package "oblique").
kernel_bin_name() {
  local name=""
  if [ -f kernel/Cargo.toml ]; then
    name="$(sed -n 's/^name *= *"\([A-Za-z0-9_-]*\)".*/\1/p' kernel/Cargo.toml | head -1)"
  fi
  [ -n "$name" ] || name="$(basename "$PWD")"
  printf '%s' "$name"
}

ovmf_file() { # CODE|VARS -> first existing candidate, else the _4M default
  local kind="$1" c
  for c in "/usr/share/OVMF/OVMF_${kind}_4M.fd" "/usr/share/OVMF/OVMF_${kind}.fd" \
           "/usr/share/qemu-kvm/OVMF_${kind}.fd" "/usr/share/edk2/ovmf/OVMF_${kind}.fd"; do
    [ -f "$c" ] && { printf '%s' "$c"; return 0; }
  done
  printf '/usr/share/OVMF/OVMF_%s_4M.fd' "$kind"
}

# qemu_uefi IMAGE [extra qemu args...] — OVMF pflash pair, writable VARS copy
qemu_uefi() {
  local image="$1"; shift
  local code vars_src vars="target/debug/ovmf_vars.fd"
  code="$(ovmf_file CODE)"; vars_src="$(ovmf_file VARS)"
  if [ "$PIKA_DRY_RUN" != "1" ]; then
    [ -f "$code" ] || die "OVMF firmware not found at $code — install the ovmf package (pika packages install)"
    [ -f "$image" ] || die "UEFI image not found at $image — run: pika kernel build"
    [ -f "$vars" ] || run cp "$vars_src" "$vars"
  else
    [ -f "$vars" ] || printf '[dry-run] cp %s %s\n' "$vars_src" "$vars"
  fi
  run qemu-system-x86_64 -machine q35 \
    -drive "if=pflash,format=raw,unit=0,readonly=on,file=$code" \
    -drive "if=pflash,format=raw,unit=1,file=$vars" \
    -drive "format=raw,file=$image" \
    -serial stdio -display none -m 512M -no-reboot -no-shutdown "$@"
}

cmd_kernel() {
  local sub="${1:-build}"; shift || true
  local target="x86_64-unknown-none"
  case "$sub" in
    build)
      # workspace root build: kernel (artifact dep) + UEFI/BIOS disk images
      run cargo build "$@"
      ;;
    run|run-uefi)
      log "building disk images, then booting UEFI in QEMU (serial stdio, Ctrl-A X quits)"
      run cargo build
      qemu_uefi target/debug/uefi.img "$@"
      ;;
    run-bios)
      log "building disk images, then booting BIOS image in QEMU (serial stdio, Ctrl-A X quits)"
      run cargo build
      if [ "$PIKA_DRY_RUN" != "1" ] && [ ! -f target/debug/bios.img ]; then
        die "BIOS image not found at target/debug/bios.img — run: pika kernel build"
      fi
      run qemu-system-x86_64 -drive format=raw,file=target/debug/bios.img \
        -serial stdio -display none -m 512M -no-reboot -no-shutdown "$@"
      ;;
    debug)
      log "QEMU UEFI with GDB stub on :1234 (paused). In another terminal:"
      log "  gdb -ex 'target remote :1234' target/$target/debug/$(kernel_bin_name)"
      run cargo build
      qemu_uefi target/debug/uefi.img -s -S "$@"
      ;;
    test)
      # host-side builder tests only; the kernel crate is no_std/no_main
      run cargo test "$@"
      ;;
    *) die "usage: pika kernel build|run|run-uefi|run-bios|debug|test" ;;
  esac
}
