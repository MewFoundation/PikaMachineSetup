# Boot via the disk images the builder crate creates — QEMU -kernel cannot
# load a 64-bit bare-metal ELF, so there is deliberately no -kernel here.
UEFI_IMG := target/debug/uefi.img
BIOS_IMG := target/debug/bios.img
OVMF_CODE := $(firstword $(wildcard /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd))
OVMF_VARS_SRC := $(firstword $(wildcard /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd))
OVMF_VARS := target/debug/ovmf_vars.fd

build:
	cargo build
run: build $(OVMF_VARS)
	qemu-system-x86_64 -machine q35 \
	  -drive if=pflash,format=raw,unit=0,readonly=on,file=$(OVMF_CODE) \
	  -drive if=pflash,format=raw,unit=1,file=$(OVMF_VARS) \
	  -drive format=raw,file=$(UEFI_IMG) \
	  -serial stdio -display none -m 512M -no-reboot -no-shutdown
run-bios: build
	qemu-system-x86_64 -drive format=raw,file=$(BIOS_IMG) \
	  -serial stdio -display none -m 512M -no-reboot -no-shutdown
debug: build $(OVMF_VARS)
	qemu-system-x86_64 -machine q35 \
	  -drive if=pflash,format=raw,unit=0,readonly=on,file=$(OVMF_CODE) \
	  -drive if=pflash,format=raw,unit=1,file=$(OVMF_VARS) \
	  -drive format=raw,file=$(UEFI_IMG) \
	  -serial stdio -display none -m 512M -s -S
$(OVMF_VARS):
	cp $(OVMF_VARS_SRC) $(OVMF_VARS)
clippy:
	cargo clippy -p __KERNEL_NAME__ --target x86_64-unknown-none -- -D warnings
fmt:
	cargo fmt --all
