# Recovery
- `pika rollback --list` shows every backup; `pika rollback` restores the
  latest backup of each managed file (sudo only for /etc paths).
- Broken upgrade: boot the previous kernel from GRUB; restore the
  pre-upgrade timeshift/snapper snapshot; check apt-listbugs reports.
- Dotfiles are plain files with backups in `~/.local/state/pika/backups`;
  managed-file list is `~/.local/state/pika/managed-files.txt`.
- pika itself is just bash + git: clone it anywhere and run `./pika`.
