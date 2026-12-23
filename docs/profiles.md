# Profiles
- `minimal`: base CLI tools + rolling-safety packages.
- `kernel-dev` (default): + QEMU/OVMF, debuggers, LLVM/mold, build systems,
  editors, shells, podman, fonts.
- `full`: + docker.io, virt-manager, wireshark, valgrind, perf, lazygit…
`pika profile NAME` switches; `pika packages list|missing` shows exact sets.
Package names are Debian names — PikaOS tracks unstable, so they exist there.
