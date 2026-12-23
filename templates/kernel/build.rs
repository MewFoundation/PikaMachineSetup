use std::env;
use std::fs;
use std::path::PathBuf;

fn main() {
    // Artifact dependency: cargo sets CARGO_BIN_FILE_KERNEL_<bin-name>
    // (older cargo used plain CARGO_BIN_FILE_KERNEL) — accept either.
    let kernel_path = env::vars_os()
        .find(|(k, _)| {
            let k = k.to_string_lossy();
            k == "CARGO_BIN_FILE_KERNEL" || k.starts_with("CARGO_BIN_FILE_KERNEL_")
        })
        .map(|(_, v)| PathBuf::from(v))
        .expect("CARGO_BIN_FILE_KERNEL* not set — artifact dependency broken");
    let out_dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let builder = bootloader::DiskImageBuilder::new(kernel_path);

    let uefi_path = out_dir.join("uefi.img");
    builder
        .create_uefi_image(&uefi_path)
        .expect("failed to create UEFI disk image");
    let bios_path = out_dir.join("bios.img");
    builder
        .create_bios_image(&bios_path)
        .expect("failed to create BIOS disk image");

    // Also copy the images next to the builder binary (target/debug/) so
    // `pika kernel run` and the Makefile have a stable path to boot.
    // OUT_DIR is target/<profile>/build/<pkg>/<hash>/out (layout varies
    // by cargo version, so find the profile dir by name).
    let profile_dir = out_dir.ancestors().find(|a| {
        matches!(a.file_name().and_then(|n| n.to_str()), Some("debug" | "release"))
            && a.parent()
                .and_then(|p| p.file_name())
                .map(|n| n == "target")
                .unwrap_or(false)
    });
    if let Some(profile_dir) = profile_dir {
        let _ = fs::copy(&uefi_path, profile_dir.join("uefi.img"));
        let _ = fs::copy(&bios_path, profile_dir.join("bios.img"));
    }

    println!("cargo:rustc-env=UEFI_PATH={}", uefi_path.display());
    println!("cargo:rustc-env=BIOS_PATH={}", bios_path.display());
}
