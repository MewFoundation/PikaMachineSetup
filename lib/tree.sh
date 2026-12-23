# shellcheck shell=bash
# Kernel source tree initialization: /src/oblique/kernel/v/ by default.
#
# Layout (v/ is the versioned workspace root for the oblique kernel):
#   kernel/            main kernel crate (default `pika new-kernel` target)
#   boot/              bootloader / UEFI / BIOS boot code and configs
#   arch/              architecture crates & notes (x86_64, aarch64, riscv64)
#   drivers/           driver crates (in-tree staging / out-of-tree)
#   userspace/         init, shell, userland libraries
#   tools/             host-side build/test/image tools
#   scripts/           helper scripts (qemu runners, image makers)
#   docs/design|adr/   design docs and architecture decision records
#   patches/queue|series/  patch queue and outgoing series
#   tests/integration|qemu/  integration and QEMU boot tests
#   build/ out/        build artifacts and images (gitignored)
#
# Idempotent: existing files are never overwritten. Everything created is
# recorded in $PIKA_STATE/tree-manifest.tsv so rollback removes only what
# pika created (files only if unchanged since creation, dirs only if empty).

TREE_DIRS="kernel boot arch/x86_64 arch/aarch64 arch/riscv64 drivers \
userspace tools scripts docs/design docs/adr patches/queue patches/series \
tests/integration tests/qemu build out"

tree_root() {
  # env override wins (tests, one-off runs), then config, then default.
  printf '%s' "${PIKA_KERNEL_TREE_ROOT:-$(cfg KERNEL_TREE_ROOT)}"
}

tree_manifest() { printf '%s/tree-manifest.tsv' "$PIKA_STATE"; }

tree_record() { # TYPE PATH [SHA256]
  [ "$PIKA_DRY_RUN" = "1" ] && return 0
  state_init
  printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$(tree_manifest)"
}

tree_owner() { # invoking user (not root under sudo)
  printf '%s' "${SUDO_USER:-$(id -un)}"
}

# tree_ensure_root ROOT — create ROOT (and missing ancestors). sudo is used
# only when the nearest existing ancestor is not writable (e.g. creating
# /src on a fresh machine); created dirs are chowned to the invoking user.
tree_ensure_root() {
  local root="$1" anc="$1" missing=() d
  if [ -e "$root" ] && [ ! -d "$root" ]; then
    die "kernel tree root exists and is not a directory: $root"
  fi
  [ -L "$root" ] && warn "kernel tree root is a symlink: $root -> $(readlink "$root") (following it)"
  while [ ! -d "$anc" ]; do
    missing+=("$anc")
    anc="$(dirname "$anc")"
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    if [ ! -w "$root" ]; then
      local user group
      user="$(tree_owner)"; group="$(id -gn "$user" 2>/dev/null || printf '%s' "$user")"
      warn "$root exists but is not writable by $user"
      confirm "sudo chown $user:$group $root (root dir only, not recursive)?" \
        || die "aborted — fix ownership manually: sudo chown $user:$group $root"
      run sudo chown "$user:$group" "$root"
    fi
    return 0
  fi
  if [ -w "$anc" ]; then
    run mkdir -p "$root"
    # record shallow-first so rollback (reverse order) removes deepest first
    local i
    for ((i=${#missing[@]}-1; i>=0; i--)); do tree_record dir "${missing[i]}"; done
  else
    local user group
    user="$(tree_owner)"; group="$(id -gn "$user" 2>/dev/null || printf '%s' "$user")"
    log "creating $root needs sudo (nearest existing ancestor $anc is not writable)"
    confirm "Create $root with sudo and chown it to $user:$group?" \
      || die "aborted — create it manually: sudo install -d -o $user -g $group $root"
    run sudo mkdir -p "$root"
    # chown only the directories we just created; record shallow-first
    local i
    for ((i=${#missing[@]}-1; i>=0; i--)); do
      d="${missing[i]}"
      run sudo chown "$user:$group" "$d"
      tree_record dir "$d"
    done
  fi
}

# tree_write_file PATH — write stdin to PATH only if it does not exist.
tree_write_file() {
  local path="$1" content
  content="$(cat)"
  if [ -e "$path" ]; then
    log "exists, left untouched: $path"
    return 0
  fi
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] create file %s\n' "$path"
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$content" > "$path"
  local sha=""
  have sha256sum && sha="$(sha256sum "$path" | cut -d' ' -f1)"
  tree_record file "$path" "$sha"
  log "created: $path"
}

tree_readme() {
  cat <<'EOF'
# oblique kernel — workspace `v/`

Versioned workspace root for the oblique Rust kernel, initialized by
`pika init` / `pika apply` (PikaMachineSetup). Re-running is safe:
existing files are never overwritten.

## Layout

| Path | What lives here |
|---|---|
| `kernel/` | Main kernel crate — default target of `pika new-kernel` |
| `boot/` | Bootloader, UEFI/BIOS boot code and configs |
| `arch/` | Architecture crates & notes (`x86_64/`, `aarch64/`, `riscv64/`) |
| `drivers/` | Driver crates (staging / out-of-tree) |
| `userspace/` | Init, shell, userland libraries |
| `tools/` | Host-side build, test and image tools |
| `scripts/` | Helper scripts (QEMU runners, image makers) |
| `docs/design/` | Design documents |
| `docs/adr/` | Architecture decision records |
| `patches/queue/` | Patch queue (`pika patch`) |
| `patches/series/` | Outgoing patch series |
| `tests/integration/` | Integration tests |
| `tests/qemu/` | QEMU boot tests |
| `build/`, `out/` | Build artifacts and boot images (gitignored) |

## Everyday commands

```sh
pika new-kernel            # scaffold the kernel crate into kernel/
cd kernel && pika kernel build && pika kernel run
pika tree status           # check this tree
pika patch list            # patch queue status
```
EOF
}

tree_dir_readme() { # RELPATH — one-line placeholder README per directory
  case "$1" in
    kernel)    echo "# kernel — main kernel crate (scaffold with: pika new-kernel)" ;;
    boot)      echo "# boot — bootloader, UEFI/BIOS boot code and configs" ;;
    arch)      echo "# arch — architecture crates and notes" ;;
    drivers)   echo "# drivers — driver crates (staging / out-of-tree)" ;;
    userspace) echo "# userspace — init, shell, userland libraries" ;;
    tools)     echo "# tools — host-side build/test/image tools" ;;
    scripts)   echo "# scripts — helper scripts (QEMU runners, image makers)" ;;
    docs/design) echo "# design — design documents" ;;
    docs/adr)    echo "# adr — architecture decision records (NNNN-title.md)" ;;
    patches/queue)  echo "# queue — patch queue managed by pika patch" ;;
    patches/series) echo "# series — outgoing patch series (format-patch output)" ;;
    tests/integration) echo "# integration — integration tests" ;;
    tests/qemu)        echo "# qemu — QEMU boot tests" ;;
    build) echo "# build — build artifacts (gitignored)" ;;
    out)   echo "# out — boot images and release artifacts (gitignored)" ;;
    *)     echo "# $1" ;;
  esac
}

cmd_tree_init() {
  local root; root="$(tree_root)"
  case "$root" in
    /*) ;;
    *) die "KERNEL_TREE_ROOT must be an absolute path: $root" ;;
  esac
  log "kernel tree: $root (dry-run=$PIKA_DRY_RUN)"
  tree_ensure_root "$root"
  local d parent
  for d in $TREE_DIRS; do
    if [ -d "$root/$d" ]; then
      log "exists: $root/$d"
    else
      # record intermediate parents too (arch/, docs/, ...) for rollback
      parent="$(dirname "$d")"
      if [ "$parent" != "." ] && [ ! -d "$root/$parent" ]; then
        run mkdir -p "$root/$parent"
        tree_record dir "$root/$parent"
      fi
      run mkdir -p "$root/$d"
      tree_record dir "$root/$d"
    fi
    # placeholder README only in leaf dirs that are not scaffold targets
    case "$d" in
      arch/*) ;;
      *) tree_dir_readme "$d" | tree_write_file "$root/$d/README.md" ;;
    esac
  done
  tree_readme | tree_write_file "$root/README.md"
  printf '%s\n' '# build artifacts' 'build/' 'out/' 'target/' '*.img' '*.iso' \
    | tree_write_file "$root/.gitignore"
  log "kernel tree ready: $root"
}

cmd_tree_status() {
  local root; root="$(tree_root)"
  if [ ! -d "$root" ]; then
    log "kernel tree: $root — MISSING (run: pika init)"
    return 0
  fi
  local d present=0 total=0 missing=""
  for d in $TREE_DIRS; do
    total=$((total+1))
    if [ -d "$root/$d" ]; then present=$((present+1)); else missing="$missing $d"; fi
  done
  local owner writable="no"
  owner="$(stat -c '%U:%G' "$root" 2>/dev/null || echo unknown)"
  [ -w "$root" ] && writable="yes"
  log "kernel tree: $root — $present/$total dirs, owner $owner, writable $writable"
  [ -n "$missing" ] && warn "kernel tree missing dirs:$missing (run: pika init)"
  [ -f "$root/kernel/Cargo.toml" ] \
    && log "kernel crate: $root/kernel (scaffolded)" \
    || log "kernel crate: not scaffolded yet (pika new-kernel)"
}

cmd_tree() {
  case "${1:-status}" in
    init) cmd_tree_init ;;
    status) cmd_tree_status ;;
    *) die "usage: pika tree init|status" ;;
  esac
}

# tree_rollback — remove only what tree init created, per manifest.
# Files: only if sha256 still matches creation. Dirs: only if empty.
tree_rollback() {
  local manifest; manifest="$(tree_manifest)"
  [ -f "$manifest" ] || return 0
  log "kernel tree manifest: $manifest"
  # files first, then dirs deepest-first; dedupe keeping first record
  local type path sha
  awk -F'\t' '!seen[$2]++' "$manifest" | tac | \
  while IFS="$(printf '\t')" read -r type path sha; do
    case "$type" in
      file)
        if [ ! -e "$path" ]; then
          log "already gone: $path"
        elif [ -n "$sha" ] && have sha256sum \
             && [ "$(sha256sum "$path" | cut -d' ' -f1)" != "$sha" ]; then
          warn "modified since creation, kept: $path"
        else
          run rm -f "$path"
          log "removed created file: $path"
        fi
        ;;
      dir)
        if [ -d "$path" ]; then
          if [ "$PIKA_DRY_RUN" = "1" ]; then
            printf '[dry-run] rmdir %s (only if empty)\n' "$path"
          elif rmdir "$path" 2>/dev/null; then
            log "removed created dir: $path"
          else
            log "kept non-empty dir: $path"
          fi
        fi
        ;;
    esac
  done
  if [ "$PIKA_DRY_RUN" != "1" ]; then
    # manifest consumed; keep a copy for audit
    mv "$manifest" "$manifest.rolled-back-$(date +%Y%m%d-%H%M%S)"
  fi
}
