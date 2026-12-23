# Kernel workspace

## Source tree: `/src/oblique/kernel/v/`

`pika init` and `pika apply` initialize the kernel source tree at
`/src/oblique/kernel/v/` (override with `KERNEL_TREE_ROOT` in
`~/.config/pika/pika.conf`, or `PIKA_KERNEL_TREE_ROOT` in the environment).
`v/` is the versioned workspace root:

```
v/
  kernel/            main kernel crate (default pika new-kernel target)
  boot/              bootloader / UEFI / BIOS boot code and configs
  arch/              x86_64/ aarch64/ riscv64/ crates and notes
  drivers/           driver crates (staging / out-of-tree)
  userspace/         init, shell, userland libraries
  tools/             host-side build/test/image tools
  scripts/           helper scripts (QEMU runners, image makers)
  docs/design|adr/   design docs, architecture decision records
  patches/queue|series/  patch queue and outgoing series
  tests/integration|qemu/  integration and QEMU boot tests
  build/ out/        artifacts and boot images (gitignored)
  README.md          layout explanation (generated)
```

Safety: creation is idempotent and never overwrites existing files.
sudo is used only when the nearest existing ancestor is not writable
(typically creating `/src` on a fresh machine), and the directories
created are chowned to your user. Everything pika creates is recorded in
`~/.local/state/pika/tree-manifest.tsv`; `pika rollback` removes only
those files (and only if unchanged since creation) and directories that
are empty. `pika tree status` / `pika doctor` report tree presence,
ownership and missing dirs. `--dry-run` prints everything, changes nothing.

## Scaffolding the kernel crate

`pika new-kernel` scaffolds a Rust no_std kernel into `<tree>/kernel`
(name `oblique`), creating the tree first if needed; merging into the
tree-init placeholder directory is supported and never overwrites files.
`pika new-kernel DIR [NAME]` scaffolds elsewhere. The scaffold has a
nightly toolchain file with bare-metal targets, a `kernel/` crate using
`bootloader_api`'s `entry_point!`, and a workspace-root builder whose
`build.rs` (host-side `bootloader` crate, artifact dependency) produces
bootable `target/debug/uefi.img` + `bios.img` disk images. There is no
bootimage step and no QEMU `-kernel` (it rejects 64-bit bare-metal ELF).
`pika kernel run` boots the UEFI image via the OVMF pflash pair
(`OVMF_CODE_4M.fd`/`OVMF_VARS_4M.fd`, VARS copied writable), `run-bios`
boots the BIOS image, `debug` pauses with a GDB stub on :1234. Bootloader
alternatives (Limine, GRUB/multiboot2, raw UEFI) are compared in the
scaffold README.
