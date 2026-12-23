# Patch workflow
Queue (in any git repo): `pika patch init`, `import FILE...`, `list`,
`push` (apply next, clean tree required, `--check` first), `pop` (reverse).
Creation: `pika patch create HEAD~3 out/` → format-patch series + cover
letter + sign-off; `pika patch send-prep out/` is a send-email dry-run,
`--send` actually sends after confirmation.
Monitoring: `pika monitor init` creates the watch list
(`name|git|URL` or `name|rss|URL`); `pika monitor check` compares upstream
HEADs/feed titles against recorded baselines and notifies on change
(notify-send, optional webhook, optional ECS email via env key).
Run it from cron/systemd-timer for daily upstream awareness.
