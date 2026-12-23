# Install
Fresh PikaOS: `./bootstrap.sh` (installs git/curl if missing, clones, links
`~/.local/bin/pika`, runs init + doctor; applies nothing).
Then edit `~/.config/pika/pika.conf`, `pika apply --dry-run`, `pika apply`.
Config is strict `KEY=value`; unknown keys fail loudly. See
`config/pika.conf.example` for every key.
