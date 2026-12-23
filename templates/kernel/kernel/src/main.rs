#![no_std]
#![no_main]

use bootloader_api::{entry_point, BootInfo};
use core::panic::PanicInfo;

entry_point!(kernel_main);

fn kernel_main(_boot_info: &'static mut BootInfo) -> ! {
    serial_print(b"__KERNEL_NAME__: hello from the kernel\n");
    // TODO: IDT + exceptions, timer, frame allocator from the boot info
    // memory map, paging, heap, scheduler.
    loop {
        x86_64_hlt();
    }
}

/// Minimal COM1 (0x3F8) serial output — your printf before anything works.
/// QEMU shows it with `-serial stdio`.
fn serial_print(bytes: &[u8]) {
    const COM1: u16 = 0x3F8;
    unsafe {
        // 8n1, FIFO on, DTR/RTS/OUT2 set
        outb(COM1 + 1, 0x00);
        outb(COM1 + 3, 0x80);
        outb(COM1, 0x01);
        outb(COM1 + 1, 0x00);
        outb(COM1 + 3, 0x03);
        outb(COM1 + 2, 0xC7);
        outb(COM1 + 4, 0x0B);
        for &b in bytes {
            while inb(COM1 + 5) & 0x20 == 0 {
                core::hint::spin_loop();
            }
            outb(COM1, b);
        }
    }
}

unsafe fn outb(port: u16, val: u8) {
    core::arch::asm!("out dx, al", in("dx") port, in("al") val, options(nomem, nostack));
}

unsafe fn inb(port: u16) -> u8 {
    let val: u8;
    core::arch::asm!("in al, dx", out("al") val, in("dx") port, options(nomem, nostack));
    val
}

fn x86_64_hlt() {
    unsafe { core::arch::asm!("hlt", options(nomem, nostack)) }
}

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    serial_print(b"__KERNEL_NAME__: PANIC\n");
    loop {
        x86_64_hlt();
    }
}
