# Audit — 2026-12-23, before first real run on PikaOS

Static audit of the whole suite (all of `pika`, `bootstrap.sh`, `lib/*.sh`,
`config/`, `dotfiles/`, `templates/kernel/`, tests, docs) plus web checks for
Debian package/binary names, OVMF paths, apt pinning semantics and the
`bootloader` 0.11 crate. Verdict was: do not run `pika apply` yet — three
first-run failures, rollback that did not undo created files, and `--dry-run`
that still wrote (and could send mail) outside the apply path.

All must-fixes below were fixed in the same round, with regression tests in
`tests/run_tests.sh` (108 checks). The kernel scaffold was also compiled for
real with a sandbox nightly toolchain: kernel + builder build clean and
produce `uefi.img` (2.1 MB) / `bios.img` (3.6 MB). Still unproven: a real
run on PikaOS, and booting the images (no QEMU/OVMF in the audit VM).

## Must-fixes (all fixed)

1. **Fresh rustup install aborted `apply`** — `~/.cargo/bin` was never added
   to PATH in the running process. Now exported in `lib/common.sh` and in
   the rust step (with `hash -r` after install).
2. **Default profile broke git/shell** — gitconfig pager `delta` was only in
   the `full` set; `git-delta` moved to base. zsh `cat`/`fd` aliases now use
   Debian's `batcat`/`fdfind` when those are the installed names, guarded;
   `ll` falls back to `ls -la` without eza.
3. **Rollback did not remove created files** and restored the latest (pika's
   own) backup, with user ownership under `/etc`. The manifest now records
   created-vs-replaced plus the installed sha256; rollback removes created
   files only if unchanged, restores the earliest (pre-pika) original, and
   restores `/etc` files root-owned. Backup names are unique within a second.
4. **`--dry-run` wrote/sent outside apply** — `patch init|import|create`,
   `patch send-prep --send --dry-run` (would really send mail),
   `monitor init|check` (state dirs + notifications) and `profile NAME`
   now all honour dry-run. Global `--dry-run` wins over `--send`, always.
5. **ECS API key printed in logs** (interpolated into a logged shell string).
   Notifications now build JSON safely and pass the key via a 0600 curl
   config file — never argv, never a logged string; webhook URLs redacted.
6. **Kernel scaffold could not boot as documented** — kernel depended on
   `bootloader` instead of `bootloader_api`, QEMU `-kernel` rejects 64-bit
   bare-metal ELF, the ELF name was derived from the directory, and OVMF
   used the old `-bios` path. Scaffold is now a workspace: `kernel/` crate
   with `bootloader_api` `entry_point!` + serial output, root builder crate
   whose `build.rs` makes UEFI/BIOS disk images (artifact dependency).
   `pika kernel run` boots the UEFI image via the OVMF `_4M` pflash pair
   (writable VARS copy), `run-bios` the BIOS image; the GDB ELF name comes
   from `kernel/Cargo.toml`. `bootimage`/`cargo-xbuild` dropped as obsolete.
7. **Empty git identity written without complaint** — gitconfig now omits
   `[user]` when `GIT_NAME`/`GIT_EMAIL` are unset (existing identity kept),
   with warnings in apply/dotfiles/doctor.

## Should-fixes (fixed in the same round)

- zram config without its generator: `systemd-zram-generator` in base,
  size capped (`min(ram / 2, 8192)`), `swap-priority` set.
- Declining an optional step (packages, sysctl, pinning, holds, rust)
  skips it instead of aborting the whole apply.
- Snapshot is a gate again: declining/no tool requires an explicit
  "upgrade anyway?" confirm.
- `dpkg` removed-but-config-files (`rc`) no longer counts as installed.
- Dotfiles are profile-aware (minimal gets git/tmux only; EDITOR falls
  back to `vi`); installing over a directory is refused.
- Patch import refuses to overwrite a queued patch; clean-tree check
  covers the whole repo; monitor watch names are sanitised (no `../`).
- `KERNEL_DIR` derives from `KERNEL_TREE_ROOT` unless explicitly set.
- Config inline comments (`PROFILE=kernel-dev # note`) parse; `help` /
  `version` work even with a broken config.
- Rolling status reads deb822 `.sources`; apt installs are
  `DEBIAN_FRONTEND=noninteractive`; sysctl applies only pika's file.
- Tree init records intermediate parents for rollback, errors clearly
  when the root is a regular file, warns on a symlinked root.
- Cargo tools install one by one; one failure no longer aborts apply.

## Known gaps

- Not run on real PikaOS; apt package names spot-verified, not exhaustive.
- Kernel scaffold compiles and images build (sandbox nightly); booting
  them in QEMU/OVMF is unproven (not available in the audit VM).
- `pika update` still uses `apt-get upgrade` (safe; transitions held back
  are visible via listbugs/listchanges/needrestart).
