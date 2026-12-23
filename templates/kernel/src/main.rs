//! Disk-image builder front-end: `cargo run` prints the image paths that
//! build.rs created. Boot them with `pika kernel run` (UEFI) or
//! `pika kernel run-bios`.

fn main() {
    println!("UEFI image: {}", env!("UEFI_PATH"));
    println!("BIOS image: {}", env!("BIOS_PATH"));
}
