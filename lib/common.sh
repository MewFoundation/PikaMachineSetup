# shellcheck shell=bash
# PikaMachineSetup common helpers: logging, dry-run, confirm, backup, config.
PIKA_VERSION="0.1.0"
PIKA_ROOT="${PIKA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PIKA_STATE="${PIKA_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/pika}"
PIKA_CONFIG="${PIKA_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/pika/pika.conf}"
PIKA_DRY_RUN="${PIKA_DRY_RUN:-0}"
PIKA_YES="${PIKA_YES:-0}"
# rustup installs into ~/.cargo/bin and pika runs it with --no-modify-path,
# so the running process must add it to PATH itself (fresh-machine apply
# otherwise dies right after installing rustup).
case ":$PATH:" in
  *":$HOME/.cargo/bin:"*) ;;
  *) export PATH="$HOME/.cargo/bin:$PATH" ;;
esac

log()  { printf '[pika] %s\n' "$*"; }
warn() { printf '[pika] WARNING: %s\n' "$*" >&2; }
die()  { printf '[pika] ERROR: %s\n' "$*" >&2; exit 1; }

# run CMD... — execute, or only print in dry-run mode.
run() {
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] %s\n' "$*"
  else
    log "+ $*"
    "$@"
  fi
}

# run_sh "shell string" — for pipelines/redirection that need a shell.
run_sh() {
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] %s\n' "$1"
  else
    log "+ $1"
    bash -c "$1"
  fi
}

confirm() { # confirm "question" — honours --yes and dry-run (dry-run = yes, nothing runs)
  local q="$1" ans
  [ "$PIKA_YES" = "1" ] && return 0
  [ "$PIKA_DRY_RUN" = "1" ] && return 0
  printf '%s [y/N] ' "$q" >&2
  read -r ans || return 1
  case "$ans" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

state_init() { mkdir -p "$PIKA_STATE/backups" "$PIKA_STATE/monitor"; }

file_sha() { # PATH -> sha256 hex, empty if unavailable
  if have sha256sum; then sha256sum "$1" 2>/dev/null | cut -d' ' -f1
  elif have shasum; then shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1
  else printf ''; fi
}

# manifest_record DEST BACKUP KIND INSTALLED_SHA
# KIND is "created" (dest did not exist; BACKUP is "-") or "replaced".
# Rollback uses the EARLIEST record per dest: created files are removed
# (only if unchanged since install), replaced files get their original back.
manifest_record() {
  [ "$PIKA_DRY_RUN" = "1" ] && return 0
  state_init
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%Y%m%d-%H%M%S)" "$1" "$2" "$3" "$4" \
    >> "$PIKA_STATE/backups/manifest.tsv"
  printf '%s\n' "$1" >> "$PIKA_STATE/managed-files.txt"
  sort -u "$PIKA_STATE/managed-files.txt" -o "$PIKA_STATE/managed-files.txt"
}

# backup_file PATH [INSTALLED_SHA] — timestamped copy into state dir.
# Records a "replaced" manifest line, or "created" when PATH does not exist
# yet, so rollback can undo a first apply completely.
backup_file() {
  local src="$1" installed_sha="${2:-}" ts dest suffix
  if [ ! -e "$src" ] && [ ! -L "$src" ]; then
    if [ "$PIKA_DRY_RUN" = "1" ]; then
      printf '[dry-run] record created file %s (rollback will remove it)\n' "$src"
    else
      manifest_record "$src" "-" created "$installed_sha"
    fi
    return 0
  fi
  ts="$(date +%Y%m%d-%H%M%S)"
  # unique even within one second / for paths that flatten to the same name
  suffix="$(printf '%s' "$src" | sha256sum 2>/dev/null | cut -c1-12)"
  [ -n "$suffix" ] || suffix="$$"
  dest="$PIKA_STATE/backups/${ts}-$$-${suffix}$(printf '%s' "$src" | tr '/' '_')"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] backup %s -> %s\n' "$src" "$dest"
    return 0
  fi
  state_init
  cp -a "$src" "$dest"
  manifest_record "$src" "$dest" replaced "$installed_sha"
  log "backed up $src -> $dest"
}

# install_file SRC DEST [MODE] — idempotent: skip if identical, backup if differs.
install_file() {
  local src="$1" dest="$2" mode="${3:-0644}"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    die "refusing to install file over directory: $dest"
  fi
  if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
    log "unchanged: $dest"
    return 0
  fi
  backup_file "$dest" "$(file_sha "$src")"
  if [ "$PIKA_DRY_RUN" = "1" ]; then
    printf '[dry-run] install -m %s %s %s\n' "$mode" "$src" "$dest"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  install -m "$mode" "$src" "$dest"
  log "installed: $dest"
}

# install_system_file SRC DEST — like install_file but via sudo for /etc paths.
install_system_file() {
  local src="$1" dest="$2"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    die "refusing to install file over directory: $dest"
  fi
  if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
    log "unchanged: $dest"; return 0
  fi
  backup_file "$dest" "$(file_sha "$src")"
  run sudo install -d -m 0755 "$(dirname "$dest")"
  run sudo install -m 0644 -o root -g root "$src" "$dest"
  [ "$PIKA_DRY_RUN" = "1" ] || log "installed: $dest"
}

# --- strict config -----------------------------------------------------------
# Format: KEY=value lines, # comments. Unknown keys are an error.
PIKA_KNOWN_KEYS="PROFILE GIT_NAME GIT_EMAIL EDITOR SHELL_PREF CONTAINER_RUNTIME \
HOLD_PACKAGES WATCH_FILE NOTIFY_WEBHOOK ECS_URL ECS_FROM ECS_TO KERNEL_DIR \
BUILD_TMPFS_SIZE ZRAM_ENABLE SNAPSHOT_TOOL KERNEL_TREE_ROOT"
declare -A PIKA_CFG=()

config_load() {
  local file="${1:-$PIKA_CONFIG}" line key val kernel_dir_explicit=0
  PIKA_CFG=(
    [PROFILE]="kernel-dev" [EDITOR]="nvim" [SHELL_PREF]="zsh"
    [CONTAINER_RUNTIME]="podman" [HOLD_PACKAGES]="" [NOTIFY_WEBHOOK]=""
    [KERNEL_TREE_ROOT]="/src/oblique/kernel/v"
    [KERNEL_DIR]="/src/oblique/kernel/v/kernel" [BUILD_TMPFS_SIZE]="8G" [ZRAM_ENABLE]="1"
    [SNAPSHOT_TOOL]="auto" [GIT_NAME]="" [GIT_EMAIL]=""
    [WATCH_FILE]="$PIKA_STATE/watch.list" [ECS_URL]="" [ECS_FROM]="" [ECS_TO]=""
  )
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in *=*) ;; *) die "config: malformed line (no '='): $line" ;; esac
    key="${line%%=*}"; val="${line#*=}"
    # strip inline comment (" #...") and trailing whitespace; a '#' glued
    # to the value (e.g. in a URL fragment) is kept
    case "$val" in *" #"*) val="${val%% #*}" ;; esac
    val="${val%"${val##*[![:space:]]}"}"
    key="$(printf '%s' "$key" | tr -d ' \t')"
    case " $PIKA_KNOWN_KEYS " in
      *" $key "*) ;;
      *) die "config: unknown key '$key' in $file (known: $PIKA_KNOWN_KEYS)" ;;
    esac
    # strip optional surrounding quotes
    val="${val%\"}"; val="${val#\"}"; val="${val%\'}"; val="${val#\'}"
    [ "$key" = "KERNEL_DIR" ] && kernel_dir_explicit=1
    PIKA_CFG["$key"]="$val"
  done < "$file"
  # KERNEL_DIR follows the tree root unless explicitly configured
  if [ "$kernel_dir_explicit" = "0" ]; then
    local root="${PIKA_KERNEL_TREE_ROOT:-${PIKA_CFG[KERNEL_TREE_ROOT]}}"
    PIKA_CFG[KERNEL_DIR]="$root/kernel"
  fi
}

cfg() { printf '%s' "${PIKA_CFG[$1]:-}"; }

os_id() {
  local id="unknown"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    id="$(. /etc/os-release && printf '%s' "${ID:-unknown}")"
  fi
  printf '%s' "$id"
}
os_pretty() {
  local p="unknown"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    p="$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")"
  fi
  printf '%s' "$p"
}
is_pikaos() { case "$(os_id) $(os_pretty)" in *[Pp]ika*) return 0 ;; *) return 1 ;; esac; }
is_debian_family() {
  case "$(os_id)" in debian|ubuntu|pikaos|pika) return 0 ;; esac
  grep -qi 'debian' /etc/os-release 2>/dev/null
}

have() { command -v "$1" >/dev/null 2>&1; }
