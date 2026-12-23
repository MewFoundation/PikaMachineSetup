# Kernel workspace
`pika new-kernel ~/kernel mykernel` scaffolds a Rust no_std kernel:
nightly toolchain file with bare-metal targets, build-std cargo config,
bootloader crate dependency, Makefile (build/run/debug/clippy/fmt),
milestone README (serial → IDT → paging → heap → scheduler).
`pika kernel run` boots QEMU with serial on stdio; `debug` pauses with a
GDB stub on :1234. Bootloader alternatives (Limine, GRUB/multiboot2, raw
UEFI) are compared in the scaffold README.
