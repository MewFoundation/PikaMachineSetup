# Recovery
- `pika rollback --list` shows every record; `pika rollback` undoes pika:
  files pika created are removed (only if unchanged since creation),
  replaced files get their pre-pika original back (earliest record wins,
  /etc restored root-owned via sudo). A first `apply` is fully undoable.
- Broken upgrade: boot the previous kernel from GRUB; restore the
  pre-upgrade timeshift/snapper snapshot; check apt-listbugs reports.
- Dotfiles are plain files with backups in `~/.local/state/pika/backups`;
  managed-file list is `~/.local/state/pika/managed-files.txt`.
- pika itself is just bash + git: clone it anywhere and run `./pika`.
