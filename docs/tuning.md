# Tuning
`pika tuning apply` installs `/etc/sysctl.d/99-pika-kernel-dev.conf`
(inotify watches for big trees, ptrace_scope=0 for gdb, perf paranoia,
swappiness) and optional zram config; both backed up first, zram needs a
reboot. Build tmpfs and CPU-governor guidance is printed, not forced:
a tmpfs target dir is fast but can OOM; `performance` governor makes
build/bench times consistent while plugged in. ccache/sccache + mold
(cargo config dotfile) cover the linker/cache side.
