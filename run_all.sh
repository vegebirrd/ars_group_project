#!/usr/bin/env bash
# End-to-end reproducible pipeline (Python data collection/prep + R estimation + figures).
# Preview without running:  DRY_RUN=1 ./run_all.sh
# Options:  PYTHON=/path/to/python  ARS_CONTACT=...  SKIP_DOWNLOAD=1  ./run_all.sh
set -uo pipefail

cd "$(dirname "$0")" || exit 1

LOG_DIR="logs"
mkdir -p "$LOG_DIR"
[ "${DRY_RUN:-0}" != "1" ] && mkdir -p outputs/figures outputs/identification
LOG="$LOG_DIR/run_$(date '+%Y%m%d_%H%M%S').log"
: >"$LOG"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"
}

DRY_RUN="${DRY_RUN:-0}"
SKIP_DOWNLOAD="${SKIP_DOWNLOAD:-0}"
SKIP_PREP="${SKIP_PREP:-$SKIP_DOWNLOAD}"
USER_PYTHON="${PYTHON:-}"
PYTHON="${PYTHON:-python3}"
: "${ARS_CONTACT:=}"
export ARS_CONTACT

run_step() {
  local name="$1"
  shift
  log "START $name :: $*"
  [ "$DRY_RUN" = "1" ] && return 0
  "$@" 2>&1 | tee -a "$LOG"
  local rc=${PIPESTATUS[0]}
  if [ "$rc" -eq 0 ]; then
    log "DONE  $name"
    return 0
  fi
  log "FAIL  $name (exit $rc)"
  return 1
}

retry_step() {
  local name="$1" tries="$2" pause="$3"
  shift 3
  local n=1
  while [ "$n" -le "$tries" ]; do
    if run_step "$name" "$@"; then
      return 0
    fi
    n=$((n + 1))
    if [ "$n" -le "$tries" ]; then
      log "waiting ${pause}s before retry ($n/$tries)"
      sleep "$pause"
    fi
  done
  log "ABORT: $name failed after $tries attempts"
  return 1
}

must() {
  if ! retry_step "$@"; then
    log "FATAL: pipeline stopped at '$1'. Re-run to resume."
    exit 1
  fi
}

# Activate conda 'ars' environment unless PYTHON was explicitly set.
if [ -z "$USER_PYTHON" ]; then
  for candidate in /opt/anaconda3/bin/conda "$HOME/anaconda3/bin/conda" "$HOME/miniconda3/bin/conda"; do
    if ! command -v conda >/dev/null 2>&1 && [ -x "$candidate" ]; then
      PATH="$(dirname "$candidate"):$PATH"
      export PATH
      break
    fi
  done
  if command -v conda >/dev/null 2>&1; then
    CONDA_BASE="$(conda info --base 2>/dev/null || true)"
    if [ -n "$CONDA_BASE" ] && [ -f "$CONDA_BASE/etc/profile.d/conda.sh" ]; then
      # shellcheck disable=SC1091
      source "$CONDA_BASE/etc/profile.d/conda.sh"
      if conda activate ars 2>/dev/null; then
        PYTHON="python"
        log "Python env: conda 'ars'"
      fi
    fi
  fi
fi

if [ "$DRY_RUN" != "1" ] && command -v caffeinate >/dev/null 2>&1; then
  caffeinate -i -w $$ &
  CAFF_PID=$!
  trap 'kill "$CAFF_PID" 2>/dev/null || true' EXIT
fi

log "=== Pipeline start (log: $LOG) ==="

if [ "$SKIP_DOWNLOAD" != "1" ]; then
  must "bulk-reviews"      2 10 "$PYTHON" download.py reviews
  must "bulk-billboard"    2 10 "$PYTHON" download.py billboard
fi
if [ "$SKIP_PREP" != "1" ]; then
  must "prepare-reviews"   1 0  "$PYTHON" prepare.py reviews --start-year 2016 --end-year 2025
fi
if [ "$SKIP_DOWNLOAD" != "1" ]; then
  must "artists-wikidata"  3 30 "$PYTHON" download.py artists-wikidata
  must "wiki"              3 60 "$PYTHON" download.py wiki
fi
if [ "$SKIP_PREP" != "1" ]; then
  must "prepare-panel"     1 0  "$PYTHON" prepare.py panel
  must "prepare-billboard" 1 0  "$PYTHON" prepare.py billboard
fi

must "rq1"                 1 0  Rscript rq1.R
must "rq2"                 1 0  Rscript rq2.R
must "identification"      1 0  Rscript identification.R
must "make-figures"        1 0  Rscript make_figures.R

log "=== ALL DONE ==="
