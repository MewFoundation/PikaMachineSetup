#!/usr/bin/env bash
# Plain-bash test suite (no bats dependency). Runs in a sandbox HOME.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf 'ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf 'FAIL %s\n' "$1"; }
check() { # check NAME CMD...
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"; mkdir -p "$HOME"
export XDG_STATE_HOME="$SANDBOX/state" XDG_CONFIG_HOME="$SANDBOX/config"
export PIKA_STATE="$SANDBOX/state/pika" PIKA_CONFIG="$SANDBOX/config/pika/pika.conf"
export PIKA_KERNEL_TREE_ROOT="$SANDBOX/src/oblique/kernel/v"
PIKA="$ROOT/pika"

# syntax
for f in "$ROOT/pika" "$ROOT/bootstrap.sh" "$ROOT"/lib/*.sh; do
  check "bash -n $(basename "$f")" bash -n "$f"
done

# init + strict config
check "init creates config" "$PIKA" init
check "config file exists" test -f "$PIKA_CONFIG"
printf 'BOGUS_KEY=1\n' >> "$PIKA_CONFIG"
if "$PIKA" doctor >/dev/null 2>&1; then bad "unknown config key rejected"; else ok "unknown config key rejected"; fi
sed -i '/BOGUS_KEY/d' "$PIKA_CONFIG"
printf 'GIT_NAME=Test User\nGIT_EMAIL=test@example.com\n' >> "$PIKA_CONFIG"

# kernel tree initialized by pika init
TREE="$PIKA_KERNEL_TREE_ROOT"
check "tree root created" test -d "$TREE"
for d in kernel boot arch/x86_64 arch/aarch64 arch/riscv64 drivers userspace \
         tools scripts docs/design docs/adr patches/queue patches/series \
         tests/integration tests/qemu build out; do
  check "tree dir $d" test -d "$TREE/$d"
done
check "tree README explains layout" grep -qi 'versioned workspace' "$TREE/README.md"
check "tree manifest recorded" test -f "$PIKA_STATE/tree-manifest.tsv"
check "tree status" "$PIKA" tree status
# idempotent + never overwrites
printf 'my notes\n' > "$TREE/docs/design/notes.md"
printf 'edited by user\n' >> "$TREE/README.md"
check "tree init idempotent" "$PIKA" tree init
grep -q 'edited by user' "$TREE/README.md" && ok "tree init never overwrites" || bad "tree init never overwrites"
check "user file preserved" test -f "$TREE/docs/design/notes.md"
# dry-run creates nothing
PIKA_KERNEL_TREE_ROOT="$SANDBOX/dry/src/oblique/kernel/v" "$PIKA" tree init --dry-run >/dev/null
check "tree init --dry-run writes nothing" test ! -e "$SANDBOX/dry"
# config override (no env): KERNEL_TREE_ROOT from pika.conf
sed -i "s|^KERNEL_TREE_ROOT=.*|KERNEL_TREE_ROOT=$SANDBOX/cfgroot/v|" "$PIKA_CONFIG"
check "tree root from config" env -u PIKA_KERNEL_TREE_ROOT "$PIKA" tree init
check "config tree created" test -d "$SANDBOX/cfgroot/v/kernel"
sed -i "s|^KERNEL_TREE_ROOT=.*|KERNEL_TREE_ROOT=/src/oblique/kernel/v|" "$PIKA_CONFIG"

# package resolution
pkgs="$("$PIKA" packages list)"
case "$pkgs" in *qemu-system-x86*) ok "kernel-dev includes qemu" ;; *) bad "kernel-dev includes qemu" ;; esac
case "$pkgs" in *apt-listbugs*) ok "rolling safety included" ;; *) bad "rolling safety included" ;; esac
dupes="$(printf '%s\n' "$pkgs" | sort | uniq -d | wc -l)"
[ "$dupes" = "0" ] && ok "package list deduplicated" || bad "package list deduplicated"
"$PIKA" profile minimal >/dev/null
min_pkgs="$("$PIKA" packages list)"
case "$min_pkgs" in *qemu*) bad "minimal excludes qemu" ;; *) ok "minimal excludes qemu" ;; esac
"$PIKA" profile kernel-dev >/dev/null
if "$PIKA" profile bogus >/dev/null 2>&1; then bad "bogus profile rejected"; else ok "bogus profile rejected"; fi

# dry-run apply changes nothing in HOME (except state/config from init)
before="$(find "$HOME" -type f | sort)"
"$PIKA" apply --dry-run >/dev/null 2>&1
after="$(find "$HOME" -type f | sort)"
[ "$before" = "$after" ] && ok "apply --dry-run writes no dotfiles" || bad "apply --dry-run writes no dotfiles"

# dotfiles render + backup
printf 'old zshrc\n' > "$HOME/.zshrc"
check "dotfiles apply" "$PIKA" dotfiles apply --yes
grep -q 'Test User' "$HOME/.gitconfig" && ok "gitconfig templated" || bad "gitconfig templated"
grep -q '{{' "$HOME/.zshrc" && bad "no unresolved vars in zshrc" || ok "no unresolved vars in zshrc"
ls "$PIKA_STATE/backups/"*zshrc >/dev/null 2>&1 && ok "old zshrc backed up" || bad "old zshrc backed up"
check "dotfiles idempotent" "$PIKA" dotfiles apply --yes
check "rollback --list" "$PIKA" rollback --list

# kernel scaffold
check "new-kernel" "$PIKA" new-kernel "$SANDBOX/mykernel" mykernel
grep -q 'name = "mykernel"' "$SANDBOX/mykernel/Cargo.toml" && ok "kernel name substituted" || bad "kernel name substituted"
check "kernel template has no_std main" grep -q 'no_std' "$SANDBOX/mykernel/src/main.rs"
if "$PIKA" new-kernel "$SANDBOX/mykernel" >/dev/null 2>&1; then bad "new-kernel refuses overwrite"; else ok "new-kernel refuses overwrite"; fi
# new-kernel defaults into the tree
check "new-kernel defaults into tree" "$PIKA" new-kernel
grep -q 'name = "oblique"' "$TREE/kernel/Cargo.toml" && ok "tree kernel named oblique" || bad "tree kernel named oblique"
grep -qi 'bootloader' "$TREE/kernel/README.md" && ok "placeholder README replaced by scaffold" || bad "placeholder README replaced by scaffold"
if "$PIKA" new-kernel >/dev/null 2>&1; then bad "new-kernel into tree refuses second run"; else ok "new-kernel into tree refuses second run"; fi

# patch queue with a real temp git repo
REPO="$SANDBOX/repo"; mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" config user.email t@example.com; git -C "$REPO" config user.name T
printf 'line1\n' > "$REPO/f.txt"; git -C "$REPO" add -A; git -C "$REPO" commit -qm base
printf 'line1\nline2\n' > "$REPO/f.txt"
git -C "$REPO" diff > "$SANDBOX/0001-add-line2.patch"
git -C "$REPO" checkout -q -- f.txt
( cd "$REPO" && "$PIKA" patch init >/dev/null && "$PIKA" patch import "$SANDBOX/0001-add-line2.patch" >/dev/null )
check "patch check applies" bash -c "cd '$REPO' && '$PIKA' patch check '$SANDBOX/0001-add-line2.patch'"
( cd "$REPO" && "$PIKA" patch push >/dev/null )
grep -q line2 "$REPO/f.txt" && ok "patch push applied" || bad "patch push applied"
( cd "$REPO" && "$PIKA" patch list | grep -q 'applied' ) && ok "patch list shows applied" || bad "patch list shows applied"
( cd "$REPO" && "$PIKA" patch pop >/dev/null )
grep -q line2 "$REPO/f.txt" && bad "patch pop reversed" || ok "patch pop reversed"
# dirty tree blocks push
printf 'dirty\n' >> "$REPO/f.txt"
if ( cd "$REPO" && "$PIKA" patch push ) >/dev/null 2>&1; then bad "dirty tree blocks push"; else ok "dirty tree blocks push"; fi
git -C "$REPO" checkout -q -- f.txt
# create series
printf 'line1\nline3\n' > "$REPO/f.txt"; git -C "$REPO" commit -qam 'add line3'
check "patch create" bash -c "cd '$REPO' && '$PIKA' patch create HEAD~1 '$SANDBOX/out'"
ls "$SANDBOX/out/"*cover-letter* >/dev/null 2>&1 && ok "cover letter created" || bad "cover letter created"

# monitor: local git remote as upstream (no network)
UP="$SANDBOX/upstream"; git init -q --bare "$UP"
git -C "$REPO" push -q "$UP" HEAD:main
git -C "$UP" symbolic-ref HEAD refs/heads/main
printf 'testup|git|%s\n' "$UP" > "$PIKA_STATE/watch.list"
check "monitor first check" "$PIKA" monitor check
check "monitor baseline recorded" test -f "$PIKA_STATE/monitor/testup"
out="$("$PIKA" monitor check 2>&1)"
case "$out" in *unchanged*) ok "monitor unchanged detected" ;; *) bad "monitor unchanged detected" ;; esac

# rollback removes only unchanged tree files pika created
printf 'user edit\n' >> "$TREE/docs/adr/README.md"
check "rollback" "$PIKA" rollback --yes
check "rollback removed unchanged created file" test ! -e "$TREE/boot/README.md"
check "rollback kept modified created file" test -f "$TREE/docs/adr/README.md"
check "rollback kept user file" test -f "$TREE/docs/design/notes.md"
check "rollback kept scaffolded kernel" test -f "$TREE/kernel/Cargo.toml"
check "rollback removed empty created dir" test ! -e "$TREE/build"
check "rollback kept non-empty tree root" test -d "$TREE"

# doctor runs anywhere
check "doctor runs" "$PIKA" doctor

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" = "0" ]
