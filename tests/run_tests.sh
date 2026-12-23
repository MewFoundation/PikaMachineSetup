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
grep -q 'name = "mykernel"' "$SANDBOX/mykernel/kernel/Cargo.toml" && ok "kernel name substituted" || bad "kernel name substituted"
check "kernel template has no_std main" grep -q 'no_std' "$SANDBOX/mykernel/kernel/src/main.rs"
check "kernel uses bootloader_api entry_point" grep -q 'entry_point!' "$SANDBOX/mykernel/kernel/src/main.rs"
check "kernel dep is bootloader_api" grep -q 'bootloader_api' "$SANDBOX/mykernel/kernel/Cargo.toml"
check "builder makes disk images" grep -q 'DiskImageBuilder' "$SANDBOX/mykernel/build.rs"
if grep -q 'qemu-system-x86_64 -kernel' "$ROOT/lib/kernel.sh" "$SANDBOX/mykernel/Makefile"; then bad "no qemu -kernel boot"; else ok "no qemu -kernel boot"; fi
kout="$(cd "$SANDBOX/mykernel" && "$PIKA" kernel run --dry-run 2>&1)"
case "$kout" in *OVMF_CODE_4M*pflash*uefi.img*) ok "kernel run boots UEFI pflash image" ;; *) bad "kernel run boots UEFI pflash image" ;; esac
kout="$(cd "$SANDBOX/mykernel" && "$PIKA" kernel debug --dry-run 2>&1)"
case "$kout" in *target/x86_64-unknown-none/debug/mykernel*) ok "debug ELF name from Cargo.toml" ;; *) bad "debug ELF name from Cargo.toml" ;; esac
if "$PIKA" new-kernel "$SANDBOX/mykernel" >/dev/null 2>&1; then bad "new-kernel refuses overwrite"; else ok "new-kernel refuses overwrite"; fi
# new-kernel defaults into the tree
check "new-kernel defaults into tree" "$PIKA" new-kernel
grep -q 'name = "oblique"' "$TREE/kernel/kernel/Cargo.toml" && ok "tree kernel named oblique" || bad "tree kernel named oblique"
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


# --- audit regression tests (2026-12-23) -------------------------------------
# 1. rustup on PATH from ~/.cargo/bin even when the shell PATH lacks it
mkdir -p "$SANDBOX/fakehome/.cargo/bin"
printf '#!/bin/sh\necho rustup-stub "$@"\n' > "$SANDBOX/fakehome/.cargo/bin/rustup"
chmod +x "$SANDBOX/fakehome/.cargo/bin/rustup"
out="$(HOME="$SANDBOX/fakehome" PATH="/usr/bin:/bin" "$PIKA" rust status 2>&1)"
case "$out" in *rustup-stub*) ok "rustup found via ~/.cargo/bin PATH" ;; *) bad "rustup found via ~/.cargo/bin PATH" ;; esac

# 2. default profile installs the pager the gitconfig names; Debian binary names
case "$pkgs" in *git-delta*) ok "kernel-dev includes git-delta" ;; *) bad "kernel-dev includes git-delta" ;; esac
case "$min_pkgs" in *git-delta*) ok "minimal includes git-delta" ;; *) bad "minimal includes git-delta" ;; esac
case "$pkgs" in *systemd-zram-generator*) ok "zram generator installed" ;; *) bad "zram generator installed" ;; esac
check "zshrc uses batcat/fdfind names" grep -q 'batcat' "$HOME/.zshrc"
check "zshrc aliases fd to fdfind" grep -q "alias fd='fdfind'" "$HOME/.zshrc"

# 7. empty git identity omits [user] instead of clobbering
out="$(PIKA_CONFIG="$SANDBOX/no-such.conf" "$PIKA" dotfiles diff 2>/dev/null)"
case "$out" in *'+[user]'*) bad "empty identity omits [user]" ;; *) ok "empty identity omits [user]" ;; esac

# config inline comments parse
printf 'PROFILE=minimal # note\n' > "$SANDBOX/inline.conf"
out="$(PIKA_CONFIG="$SANDBOX/inline.conf" "$PIKA" packages list 2>&1)"
case "$out" in *qemu*) bad "inline comment config parses" ;; *git-delta*) ok "inline comment config parses" ;; *) bad "inline comment config parses" ;; esac

# 3. rollback undoes a first apply: created removed, original restored,
#    modified created file kept
H2="$SANDBOX/home2"; S2="$SANDBOX/state2"; C2="$SANDBOX/config2/pika.conf"
mkdir -p "$H2" "$(dirname "$C2")"
printf 'PROFILE=kernel-dev\nGIT_NAME=First\nGIT_EMAIL=first@example.com\nKERNEL_TREE_ROOT=%s\n' "$SANDBOX/tree2" > "$C2"
printf 'original zshrc\n' > "$H2/.zshrc"
env HOME="$H2" PIKA_STATE="$S2" PIKA_CONFIG="$C2" "$PIKA" dotfiles apply --yes >/dev/null
sed -i 's/GIT_NAME=First/GIT_NAME=Second/' "$C2"
env HOME="$H2" PIKA_STATE="$S2" PIKA_CONFIG="$C2" "$PIKA" dotfiles apply --yes >/dev/null
printf 'user tweak\n' >> "$H2/.tmux.conf"
# simulate a created system file (sysctl/apt-pinning/zram class)
printf 'pika sysctl\n' > "$SANDBOX/fake-sysctl.conf"
printf 'x\t%s\t-\tcreated\t%s\n' "$SANDBOX/fake-sysctl.conf" \
  "$(sha256sum "$SANDBOX/fake-sysctl.conf" | cut -d' ' -f1)" >> "$S2/backups/manifest.tsv"
env HOME="$H2" PIKA_STATE="$S2" PIKA_CONFIG="$C2" "$PIKA" rollback --yes >/dev/null
check "rollback removed created gitconfig" test ! -e "$H2/.gitconfig"
check "rollback removed created system file" test ! -e "$SANDBOX/fake-sysctl.conf"
grep -qx 'original zshrc' "$H2/.zshrc" && ok "rollback restored pre-pika original" || bad "rollback restored pre-pika original"
check "rollback kept modified created file" test -f "$H2/.tmux.conf"

# 4. dry-run writes/sends nothing outside apply
REPO2="$SANDBOX/repo2"; mkdir -p "$REPO2"
git -C "$REPO2" init -q
git -C "$REPO2" config user.email t@example.com; git -C "$REPO2" config user.name T
printf 'a\n' > "$REPO2/f.txt"; git -C "$REPO2" add -A; git -C "$REPO2" commit -qm base
( cd "$REPO2" && "$PIKA" patch init --dry-run >/dev/null )
check "patch init --dry-run writes nothing" test ! -e "$REPO2/.pika"
( cd "$REPO2" && "$PIKA" patch import --dry-run "$SANDBOX/0001-add-line2.patch" >/dev/null )
check "patch import --dry-run writes nothing" test ! -e "$REPO2/.pika"
( cd "$REPO2" && "$PIKA" patch create --dry-run HEAD "$SANDBOX/dry-out" >/dev/null )
check "patch create --dry-run writes nothing" test ! -e "$SANDBOX/dry-out"
out="$(cd "$REPO2" && "$PIKA" patch send-prep --send --dry-run "$SANDBOX/out" </dev/null 2>&1)"
case "$out" in *"NOT sending"*) ok "send-prep --send --dry-run never sends" ;; *) bad "send-prep --send --dry-run never sends" ;; esac
PIKA_CONFIG="$SANDBOX/newdir/pika.conf" "$PIKA" profile minimal --dry-run >/dev/null
check "profile --dry-run writes nothing" test ! -e "$SANDBOX/newdir"
# monitor dry-run: no state write, notification suppressed
printf 'dryup|git|%s\n' "$UP" > "$PIKA_STATE/watch.list"
"$PIKA" monitor check --dry-run >/dev/null 2>&1
check "monitor check --dry-run writes no state" test ! -e "$PIKA_STATE/monitor/dryup"

# 5. ECS key / webhook token never appear in output
printf 'PROFILE=kernel-dev\nECS_URL=http://127.0.0.1:9\nECS_FROM=a@example.com\nECS_TO=b@example.com\nNOTIFY_WEBHOOK=http://127.0.0.1:9/hook/SECRETTOKEN\nWATCH_FILE=%s\n' \
  "$PIKA_STATE/watch.list" > "$SANDBOX/ecs.conf"
printf 'testup|git|%s\n' "$UP" > "$PIKA_STATE/watch.list"
printf 'stale-baseline' > "$PIKA_STATE/monitor/testup"
out="$(PIKA_CONFIG="$SANDBOX/ecs.conf" PIKA_ECS_API_KEY=SECRETKEY "$PIKA" monitor check 2>&1)"
case "$out" in *SECRETKEY*) bad "ECS key not logged" ;; *) ok "ECS key not logged" ;; esac
case "$out" in *SECRETTOKEN*) bad "webhook token not logged" ;; *) ok "webhook token not logged" ;; esac

# monitor watch-name traversal is refused
printf '../evil|git|%s\n' "$UP" > "$PIKA_STATE/watch.list"
"$PIKA" monitor check >/dev/null 2>&1
check "monitor name traversal refused" test ! -e "$PIKA_STATE/evil"
printf 'testup|git|%s\n' "$UP" > "$PIKA_STATE/watch.list"

# patch import refuses to overwrite a queued patch
printf 'different content\n' > "$SANDBOX/0001-add-line2.patch"
if ( cd "$REPO" && "$PIKA" patch import "$SANDBOX/0001-add-line2.patch" ) >/dev/null 2>&1; then
  bad "patch import overwrite refused"
else ok "patch import overwrite refused"; fi

# declining optional steps skips instead of aborting
printf 'n\nn\n' | "$PIKA" tuning apply >/dev/null 2>&1 \
  && ok "declining tuning skips, exit 0" || bad "declining tuning skips, exit 0"
printf 'n\n' | "$PIKA" rolling pin >/dev/null 2>&1 \
  && ok "declining pinning skips, exit 0" || bad "declining pinning skips, exit 0"


# rollback removes only unchanged tree files pika created
printf 'user edit\n' >> "$TREE/docs/adr/README.md"
check "rollback" "$PIKA" rollback --yes
check "rollback removed unchanged created file" test ! -e "$TREE/boot/README.md"
check "rollback kept modified created file" test -f "$TREE/docs/adr/README.md"
check "rollback kept user file" test -f "$TREE/docs/design/notes.md"
check "rollback kept scaffolded kernel" test -f "$TREE/kernel/kernel/Cargo.toml"
check "rollback removed empty created dir" test ! -e "$TREE/build"
check "rollback kept non-empty tree root" test -d "$TREE"

# doctor runs anywhere
check "doctor runs" "$PIKA" doctor

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" = "0" ]
