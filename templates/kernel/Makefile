TARGET := x86_64-unknown-none
ELF := target/$(TARGET)/debug/__KERNEL_NAME__

build:
	cargo build --target $(TARGET)
run: build
	qemu-system-x86_64 -kernel $(ELF) -serial stdio -display none -m 512M -no-reboot
debug: build
	qemu-system-x86_64 -kernel $(ELF) -serial stdio -display none -m 512M -s -S
clippy:
	cargo clippy --target $(TARGET) -- -D warnings
fmt:
	cargo fmt
