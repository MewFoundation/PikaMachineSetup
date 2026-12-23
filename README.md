# PikaMachineSetup

A Bash suite that configures a **PikaOS** machine (Debian Unstable based,
rolling release) as a workstation for developing a full custom kernel in Rust.

One CLI — `pika` — modular Bash (`lib/*.sh`), no dependencies beyond bash,
git, curl and apt. Idempotent, `--dry-run` everywhere, backups before any
edit, confirmations before anything destructive, rollback for managed files.

## Quick start

```sh
git clone https://github.com/MewFoundation/PikaMachineSetup.git
cd PikaMachineSetup
./bootstrap.sh          # links pika into ~/.local/bin, init + doctor
pika apply --dry-run    # see exactly what would happen
pika apply              # converge the machine
pika doctor             # verify
```

## What it sets up

- **Packages** (apt, curated sets per profile `minimal|kernel-dev|full`):
  QEMU/OVMF, GDB/lldb, binutils, nasm, GRUB/xorriso/mtools, LLVM/clang/lld/mold,
  cmake/ninja/meson, ccache/sccache, ripgrep/fd/bat/eza, tmux, podman, fonts…
- **Rust kernel toolchain** via rustup: nightly + `rust-src`, `rustfmt`,
  `clippy`, `miri`, `llvm-tools-preview`; targets `x86_64-unknown-none`,
  `aarch64-unknown-none`, `riscv64gc-unknown-none-elf`, `thumbv7em-none-eabihf`;
  cargo tools cargo-binutils / just.
- **Dotfiles** with templating + timestamped backups: git, zsh, fish, tmux,
  cargo config (mold linker), rustfmt.
- **Tuning**: sysctl (inotify watches, ptrace_scope for gdb, perf paranoia),
  zram, tmpfs build-dir guidance, CPU governor notes.
- **Rolling-release safety** for Debian unstable: apt pinning (experimental
  opt-in only), apt-listbugs/listchanges, needrestart, package holds,
  pre-upgrade snapshots (timeshift/snapper), never a silent full upgrade.
- **Patch monitoring & creation**: watch upstream git/RSS (Linux, Rust, QEMU,
  GRUB, PikaOS) with change notifications (desktop/webhook/ECS); quilt-style
  patch queue (`patch init|import|push|pop|list|check`), `format-patch`
  series with cover letter + sign-off, send-email preparation (dry-run default).
- **Kernel source tree**: `pika init` / `pika apply` create
  `/src/oblique/kernel/v/` (configurable via `KERNEL_TREE_ROOT`) — versioned
  workspace with `kernel/ boot/ arch/ drivers/ userspace/ tools/ scripts/
  docs/ patches/ tests/ build/ out/`, a layout README, and per-dir notes.
  sudo is used only to create `/src` when needed, then the tree is chowned
  to you. Idempotent, never overwrites; rollback removes only files pika
  created (unchanged ones). `pika tree status` checks it.
- **Kernel workspace**: `pika new-kernel` scaffolds a Rust `no_std`
  kernel into `<tree>/kernel` by default (or `pika new-kernel DIR [NAME]`
  elsewhere; bootloader_api entry point + builder crate making UEFI/BIOS
  disk images, QEMU run/run-bios/debug, clippy/fmt, milestones);
  `pika kernel build|run|run-uefi|debug|test` wraps cargo + QEMU.

## Safety model

Dry-run prints every command and changes nothing — including patch,
monitor and profile commands; `patch send-prep --send --dry-run` never sends.
System files are backed up to `~/.local/state/pika/backups` before editing,
and files pika creates are recorded too; `pika rollback` removes created
files (unchanged ones) and restores the pre-pika original of replaced ones,
so a first `apply` can be fully undone. Package installs show the exact list
first. Upgrades snapshot first and require explicit confirmation to proceed
without one. Secrets are never stored or logged — notification keys come
from the environment only and are passed to curl via a 0600 config file.

## Docs

- [Install](docs/install.md) · [Profiles](docs/profiles.md) ·
  [Patch workflow](docs/patch-workflow.md) ·
  [Kernel workspace](docs/kernel-workspace.md) ·
  [Rolling-release safety](docs/rolling-safety.md) ·
  [Tuning](docs/tuning.md) · [Recovery](docs/recovery.md)

## Tests

```sh
bash tests/run_tests.sh   # sandbox HOME, temp git repos, no network, no apt
```
