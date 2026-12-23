# Rolling-release safety (PikaOS / Debian unstable)
Unstable breaks occasionally; the defence is snapshots + gates + holds:
- `pika rolling pin`: experimental pinned to priority 1 (opt-in only).
- apt-listbugs/listchanges gate upgrades with serious bugs; needrestart
  flags services/kernels needing restart.
- `pika update`: snapshot (timeshift/snapper if present) → apt update →
  show upgradable → explicit confirm → upgrade. Never silent.
- `HOLD_PACKAGES` in config + `pika packages hold` protects known-fragile
  packages. Keep the previous kernel installed until the new one boots.
