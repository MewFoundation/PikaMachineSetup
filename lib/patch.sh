# shellcheck shell=bash
# Patch queue (quilt/stgit-style) + patch creation + upstream monitoring.
# Queue lives in <repo>/.pika/patches/{series,applied}; patches are plain
# unified diffs in that directory. Push applies with git apply, pop reverses.
# A dirty working tree blocks push/pop so a patch can never eat local work.

patch_dir() { printf '%s/.pika/patches' "$(git rev-parse --show-toplevel 2>/dev/null || die "not in a git repository")"; }

require_clean_tree() {
  local top; top="$(git rev-parse --show-toplevel)"
  [ -z "$(git -C "$top" status --porcelain -- ':(exclude).pika')" ] \
    || die "working tree is dirty — commit or stash first"
}

patch_init() {
  local d; d="$(patch_dir)"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] initialise patch queue at %s\n' "$d"; return 0
  fi
  mkdir -p "$d"; touch "$d/series" "$d/applied"
  log "patch queue initialised at $d"
}

patch_list() {
  local d; d="$(patch_dir)"
  [ -f "$d/series" ] || die "no patch queue — run: pika patch init"
  local p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if grep -qxF "$p" "$d/applied"; then printf '+ %s (applied)\n' "$p"
    else printf '  %s\n' "$p"; fi
  done < "$d/series"
}

patch_import() { # pika patch import FILE... — add patch files to the queue
  local d f base; d="$(patch_dir)"
  for f in "$@"; do
    [ -f "$f" ] || die "patch file not found: $f"
    base="$(basename "$f")"
    case "$base" in *[!A-Za-z0-9._-]*) die "patch name has unsafe characters: $base" ;; esac
    if [ -f "$d/$base" ] && ! cmp -s "$f" "$d/$base"; then
      die "refusing to overwrite queued patch $base (rename the file or remove it from the queue first)"
    fi
    if [ "$PIKA_DRY_RUN" = "1" ]; then
      printf '[dry-run] import %s into %s\n' "$f" "$d"; continue
    fi
    [ -f "$d/series" ] || patch_init
    cp "$f" "$d/$base"
    grep -qxF "$base" "$d/series" || printf '%s\n' "$base" >> "$d/series"
    log "imported: $base"
  done
}

patch_next() { # first unapplied patch in series order
  local d p; d="$(patch_dir)"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    grep -qxF "$p" "$d/applied" || { printf '%s' "$p"; return 0; }
  done < "$d/series"
  return 1
}

patch_push() {
  local d p; d="$(patch_dir)"
  require_clean_tree
  p="$(patch_next)" || { log "all patches applied"; return 0; }
  log "checking $p applies cleanly..."
  git apply --check "$d/$p" || die "$p does not apply (conflict) — fix the patch or the tree, nothing changed"
  run git apply "$d/$p"
  [ "$PIKA_DRY_RUN" = "1" ] || printf '%s\n' "$p" >> "$d/applied"
  log "pushed: $p"
}

patch_pop() {
  local d p; d="$(patch_dir)"
  p="$(tail -n1 "$d/applied" 2>/dev/null || true)"
  [ -n "$p" ] || { log "no patches applied"; return 0; }
  log "reversing $p (working tree changes from this patch will be undone)"
  git apply --check -R "$d/$p" || die "cannot cleanly reverse $p — local edits on top? nothing changed"
  run git apply -R "$d/$p"
  if [ "$PIKA_DRY_RUN" != "1" ]; then
    grep -vxF "$p" "$d/applied" > "$d/applied.tmp" || true
    mv "$d/applied.tmp" "$d/applied"
  fi
  log "popped: $p"
}

patch_check() { # pika patch check FILE — does it apply? (no changes)
  [ -f "$1" ] || die "patch file not found: $1"
  if git apply --check "$1" 2>/dev/null; then log "applies cleanly: $1"
  else warn "does NOT apply cleanly: $1"; return 1; fi
}

patch_create() { # pika patch create RANGE [OUTDIR] — format-patch + cover letter
  local range="${1:?usage: pika patch create RANGE [OUTDIR]}" out="${2:-patches-out}"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] git format-patch --cover-letter --signoff -o %s %s\n' "$out" "$range"
    return 0
  fi
  mkdir -p "$out"
  log "creating patch series for $range into $out (with cover letter + sign-off)"
  git format-patch --cover-letter --signoff -o "$out" "$range"
  log "edit $out/0000-cover-letter.patch, then: pika patch send-prep $out"
}

patch_send_prep() { # dry-run send-email; never sends without explicit flag
  local dir="" send=0 a
  for a in "$@"; do
    case "$a" in
      --send) send=1 ;;
      *) dir="$a" ;;
    esac
  done
  [ -n "$dir" ] || die "usage: pika patch send-prep DIR [--send]"
  ls "$dir"/*.patch >/dev/null 2>&1 || die "no .patch files in $dir"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    # global --dry-run wins over --send, always
    log "dry-run: NOT sending (git send-email --dry-run):"
    git send-email --dry-run "$dir"/*.patch
  elif [ "$send" = "1" ]; then
    confirm "Really send these patches with git send-email?" || die "aborted"
    git send-email "$dir"/*.patch
  else
    log "dry-run only (add --send to actually send):"
    git send-email --dry-run "$dir"/*.patch
  fi
}

cmd_patch() {
  local sub="${1:-list}"; shift || true
  case "$sub" in
    init) patch_init ;;
    list) patch_list ;;
    import) [ $# -ge 1 ] || die "usage: pika patch import FILE..."; patch_import "$@" ;;
    push) patch_push ;;
    pop) patch_pop ;;
    check) [ $# -eq 1 ] || die "usage: pika patch check FILE"; patch_check "$1" ;;
    create) patch_create "$@" ;;
    send-prep) patch_send_prep "$@" ;;
    *) die "usage: pika patch init|list|import|push|pop|check|create|send-prep" ;;
  esac
}

# --- upstream monitoring -----------------------------------------------------
# Watch file format: name|git|URL  or  name|rss|URL   (# comments allowed)
# State: last seen HEAD/title per name in $PIKA_STATE/monitor/<name>.
json_escape() { # stdin -> JSON string literal (with quotes)
  if have jq; then jq -R .; return 0; fi
  local v; v="$(cat)"
  v="${v//\\/\\\\}"; v="${v//\"/\\\"}"
  v="${v//$'\n'/\\n}"; v="${v//$'\r'/\\r}"; v="${v//$'\t'/\\t}"
  printf '"%s"' "$v"
}

notify() {
  local msg="$1"
  log "NOTIFY: $msg"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] notification not sent (desktop/webhook/ECS suppressed)\n'
    return 0
  fi
  have notify-send && notify-send "pika" "$msg" || true
  local hook; hook="$(cfg NOTIFY_WEBHOOK)"
  if [ -n "$hook" ]; then
    # URL may embed a token: never log it, never put it in a shell string
    log "+ POST webhook (url redacted)"
    printf '{"text":%s}' "$(printf '%s' "$msg" | json_escape)" \
      | curl -fsS --max-time 20 -X POST -H 'Content-Type: application/json' \
          -d @- "$hook" >/dev/null \
      || warn "webhook notification failed"
  fi
  # ECS email (optional): POST /api/v1/send, key from env only, never stored,
  # never in argv or logs — passed via a 0600 curl config file.
  if [ -n "$(cfg ECS_URL)" ] && [ -n "${PIKA_ECS_API_KEY:-}" ]; then
    local payload cfgfile
    payload="$(printf '{"from":%s,"to":%s,"subject":"pika monitor","text":%s}' \
      "$(printf '%s' "$(cfg ECS_FROM)" | json_escape)" \
      "$(printf '%s' "$(cfg ECS_TO)" | json_escape)" \
      "$(printf '%s' "$msg" | json_escape)")"
    cfgfile="$(mktemp)"; chmod 600 "$cfgfile"
    printf 'header = "Authorization: Bearer %s"\n' "$PIKA_ECS_API_KEY" > "$cfgfile"
    log "+ POST $(cfg ECS_URL)/api/v1/send (key redacted)"
    printf '%s' "$payload" | curl -fsS --max-time 20 -X POST \
        "$(cfg ECS_URL)/api/v1/send" -K "$cfgfile" \
        -H "Idempotency-Key: pika-$(date +%s)-$$" \
        -H 'Content-Type: application/json' -d @- >/dev/null \
      || warn "ECS notification failed"
    rm -f "$cfgfile"
  fi
}

monitor_one() { # name type url -> prints "name: status"
  local name="$1" type="$2" url="$3" seen_file current previous
  case "$name" in
    ''|.|..|*[!A-Za-z0-9._-]*) warn "skipping watch with unsafe name: $name"; return 0 ;;
  esac
  seen_file="$PIKA_STATE/monitor/$name"
  case "$type" in
    git)
      current="$(git ls-remote "$url" HEAD 2>/dev/null | awk '{print $1}')" \
        || { warn "$name: git ls-remote failed ($url)"; return 0; }
      ;;
    rss)
      current="$(curl -fsSL --max-time 20 "$url" 2>/dev/null \
        | grep -o '<title>[^<]*</title>' | head -2 | tail -1 \
        | sed 's/<[^>]*>//g')" \
        || { warn "$name: feed fetch failed ($url)"; return 0; }
      ;;
    *) warn "$name: unknown watch type '$type' (git|rss)"; return 0 ;;
  esac
  [ -n "$current" ] || { warn "$name: empty result from $url"; return 0; }
  previous="$(cat "$seen_file" 2>/dev/null || true)"
  if [ -z "$previous" ]; then
    log "$name: first check, recording baseline"
  elif [ "$current" != "$previous" ]; then
    notify "$name changed: $previous -> $current ($url)"
  else
    log "$name: unchanged"
  fi
  [ "$PIKA_DRY_RUN" = "1" ] || { state_init; printf '%s' "$current" > "$seen_file"; }
}

cmd_monitor() {
  local sub="${1:-check}" watch name type url
  watch="$(cfg WATCH_FILE)"
  case "$sub" in
    init)
      if [ "$PIKA_DRY_RUN" = "1" ]; then
        printf '[dry-run] create watch file %s (if missing)\n' "$watch"; return 0
      fi
      state_init
      if [ -f "$watch" ]; then log "watch file exists: $watch"
      else cp "$PIKA_ROOT/config/watch.list.example" "$watch"; log "created $watch — edit it, then: pika monitor check"; fi
      ;;
    check)
      [ "$PIKA_DRY_RUN" = "1" ] || state_init
      [ -f "$watch" ] || die "no watch file at $watch — run: pika monitor init"
      while IFS='|' read -r name type url; do
        case "$name" in ''|'#'*) continue ;; esac
        monitor_one "$name" "$type" "$url"
      done < "$watch"
      # local kernel tree dirty check
      local kdir; kdir="$(cfg KERNEL_DIR)"
      if [ -d "$kdir/.git" ]; then
        local dirty; dirty="$(git -C "$kdir" status --porcelain | wc -l)"
        log "local kernel tree $kdir: $dirty changed file(s)"
      fi
      ;;
    list) [ -f "$watch" ] && cat "$watch" || die "no watch file — run: pika monitor init" ;;
    *) die "usage: pika monitor init|check|list" ;;
  esac
}
