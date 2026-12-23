# __KERNEL_NAME__

A Rust `no_std` kernel. Scaffolded by `pika new-kernel`.

## Layout

- `kernel/` — the kernel crate. Depends on `bootloader_api` (0.11) and
  registers its entry point with `entry_point!`.
- Workspace root — disk-image builder. Its `build.rs` uses the host-side
  `bootloader` crate to turn the kernel binary into bootable
  `target/debug/uefi.img` and `target/debug/bios.img` disk images
  (artifact dependency, nightly `-Z bindeps` via `.cargo/config.toml`).

There is no `bootimage` step and no QEMU `-kernel`: QEMU's x86 `-kernel`
loader rejects 64-bit bare-metal ELF, so QEMU always boots a disk image.

## Build / run / debug

    pika kernel build      # cargo build (kernel + UEFI/BIOS images)
    pika kernel run        # QEMU UEFI (OVMF pflash), serial on stdio
    pika kernel run-bios   # QEMU BIOS image
    pika kernel debug      # QEMU UEFI paused, GDB stub on :1234
    make clippy fmt

UEFI needs the Debian `ovmf` package (`OVMF_CODE_4M.fd`/`OVMF_VARS_4M.fd`
pflash pair; pika copies VARS to `target/debug/ovmf_vars.fd` so the
system template stays pristine).

## Bootloader alternatives

- `bootloader`/`bootloader_api` (default): quickest bootable image.
- Limine: modern, protocol-based, good for aarch64/riscv later.
- GRUB + multiboot2: if you want to dual-boot real hardware early
  (you own the 32-bit -> long-mode transition).
- UEFI directly (`uefi` crate): no bootloader, you own ExitBootServices.

## First milestones

1. Serial (COM1 0x3F8) print + panic handler printing to serial. (done)
2. IDT + exceptions, PIC/APIC, timer interrupt.
3. Physical memory map from boot info, frame allocator, paging.
4. Heap (alloc), then a cooperative scheduler. Then the fun starts.
