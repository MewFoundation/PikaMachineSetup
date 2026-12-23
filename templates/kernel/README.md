# __KERNEL_NAME__

A Rust `no_std` kernel. Scaffolded by `pika new-kernel`.

## Build / run / debug
    pika kernel build
    pika kernel run        # QEMU, serial on stdio (Ctrl-A X quits)
    pika kernel debug      # QEMU paused with GDB stub on :1234
    make clippy fmt

## Bootloader options
- `bootloader` crate (default dep): quickest path to a bootable image with
  `bootimage` (`cargo install bootimage` via `pika rust install`).
- Limine: modern, protocol-based, good for aarch64/riscv later.
- GRUB + multiboot2: if you want to dual-boot real hardware early.
- UEFI directly (`uefi` crate): no bootloader, you own ExitBootServices.

## First milestones
1. Serial (COM1 0x3F8) print + panic handler printing to serial.
2. IDT + exceptions, PIC/APIC, timer interrupt.
3. Physical memory map from bootloader, frame allocator, paging.
4. Heap (alloc), then a cooperative scheduler. Then the fun starts.
