# shellcheck shell=bash
# Curated apt package sets for Rust kernel development on PikaOS (Debian unstable).
# Package names are Debian names; PikaOS tracks unstable so these exist there.
# Sets are plain lists so `pika packages list` can show exactly what would install.

pkg_set_base() { cat <<'EOF'
git
git-delta
gh
curl
wget
ca-certificates
gnupg
build-essential
pkg-config
ripgrep
fd-find
bat
eza
fzf
jq
tmux
htop
tree
unzip
zip
rsync
systemd-zram-generator
libnotify-bin
EOF
}

pkg_set_kernel() { cat <<'EOF'
qemu-system-x86
qemu-system-arm
qemu-utils
ovmf
gdb
lldb
binutils
nasm
grub-pc-bin
grub-efi-amd64-bin
xorriso
mtools
dosfstools
llvm
clang
lld
mold
cmake
ninja-build
meson
ccache
sccache
libssl-dev
libelf-dev
bc
bison
flex
pahole
device-tree-compiler
u-boot-tools
EOF
}

pkg_set_editors() { cat <<'EOF'
neovim
vim
emacs-nox
shellcheck
shfmt
EOF
}

pkg_set_shell() { cat <<'EOF'
zsh
fish
starship
zoxide
direnv
EOF
}

pkg_set_rolling_safety() { cat <<'EOF'
apt-listbugs
apt-listchanges
needrestart
debsums
EOF
}

pkg_set_containers() { cat <<'EOF'
podman
buildah
skopeo
EOF
}

pkg_set_fonts() { cat <<'EOF'
fonts-jetbrains-mono
fonts-firacode
fonts-noto
fonts-noto-color-emoji
EOF
}

pkg_set_full_extra() { cat <<'EOF'
docker.io
virt-manager
wireshark
perf-tools-unstable
linux-perf
strace
ltrace
valgrind
hyperfine
tokei
lazygit
EOF
}

# profile_sets PROFILE — echo set names for a profile.
profile_sets() {
  case "$1" in
    minimal)    echo "base rolling_safety" ;;
    kernel-dev) echo "base kernel editors shell rolling_safety containers fonts" ;;
    full)       echo "base kernel editors shell rolling_safety containers fonts full_extra" ;;
    *) die "unknown profile '$1' (minimal|kernel-dev|full)" ;;
  esac
}

# profile_packages PROFILE — deduplicated package list, one per line.
profile_packages() {
  local profile="$1" set
  for set in $(profile_sets "$profile"); do
    "pkg_set_$set"
  done | sort -u
}

pkg_installed() { # NAME — true only if fully installed (ii), not rc
  have dpkg-query || return 1
  local st
  st="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)" || return 1
  case "$st" in ii*) return 0 ;; *) return 1 ;; esac
}

packages_installed() { # stdin list -> only installed
  local p
  while IFS= read -r p; do
    pkg_installed "$p" && printf '%s\n' "$p"
  done
}

packages_missing() { # stdin list -> only missing (all, if no dpkg)
  local p
  while IFS= read -r p; do
    if have dpkg-query && pkg_installed "$p"; then :; else printf '%s\n' "$p"; fi
  done
}

cmd_packages() {
  local sub="${1:-list}" profile
  profile="$(cfg PROFILE)"
  case "$sub" in
    list)
      log "profile: $profile"
      profile_packages "$profile"
      ;;
    missing)
      profile_packages "$profile" | packages_missing
      ;;
    install)
      local missing count
      missing="$(profile_packages "$profile" | packages_missing)"
      if [ -z "$missing" ]; then log "all profile packages already installed"; return 0; fi
      count="$(printf '%s\n' "$missing" | wc -l)"
      log "$count package(s) to install for profile $profile:"
      printf '%s\n' "$missing" | sed 's/^/  /'
      if ! confirm "Install these packages with apt?"; then
        warn "package install skipped — later steps may miss tools"
        return 0
      fi
      run sudo apt-get update
      # shellcheck disable=SC2086
      run sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $missing
      ;;
    hold)
      local holds; holds="$(cfg HOLD_PACKAGES)"
      if [ -z "$holds" ]; then log "no HOLD_PACKAGES configured"; return 0; fi
      log "holding: $holds"
      confirm "apt-mark hold these packages?" || { warn "holds skipped"; return 0; }
      # shellcheck disable=SC2086
      run sudo apt-mark hold $holds
      ;;
    *) die "usage: pika packages list|missing|install|hold" ;;
  esac
}

# Rust toolchain via rustup: nightly + kernel components + bare-metal targets.
RUST_COMPONENTS="rust-src rustfmt clippy miri llvm-tools-preview"
RUST_TARGETS="x86_64-unknown-none aarch64-unknown-none riscv64gc-unknown-none-elf thumbv7em-none-eabihf"

cmd_rust() {
  local sub="${1:-status}"
  case "$sub" in
    status)
      if have rustup; then
        rustup show 2>/dev/null || true
        log "installed targets:"; rustup target list --installed 2>/dev/null || true
      else
        warn "rustup not installed — run: pika rust install"
      fi
      ;;
    install)
      export PATH="$HOME/.cargo/bin:$PATH"
      if ! have rustup; then
        log "installing rustup (official script, no shell profile edits: --no-modify-path)"
        if ! confirm "Download and run rustup installer from sh.rustup.rs?"; then
          warn "rust install skipped"
          return 0
        fi
        run_sh "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain nightly"
        # fresh install lands in ~/.cargo/bin; make it usable in THIS process
        export PATH="$HOME/.cargo/bin:$PATH"
        hash -r 2>/dev/null || true
      fi
      run rustup toolchain install nightly
      run rustup default nightly
      # shellcheck disable=SC2086
      run rustup component add $RUST_COMPONENTS
      # shellcheck disable=SC2086
      run rustup target add $RUST_TARGETS
      # kernel-dev cargo tools (source builds; only with confirm).
      # bootimage/cargo-xbuild are obsolete with bootloader 0.11 — the
      # scaffold's builder crate makes the disk images instead.
      if confirm "Install cargo tools (cargo-binutils, just)?"; then
        local tool
        for tool in cargo-binutils just; do
          run cargo install "$tool" || warn "cargo install $tool failed — continuing (retry later: cargo install $tool)"
        done
      fi
      ;;
    update) run rustup update ;;
    *) die "usage: pika rust status|install|update" ;;
  esac
}
