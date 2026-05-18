#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SAFE="$ROOT/safe-smart-account"
ENV_FILE="${LOCAL_PROVER_ENV:-$ROOT/.local-prover/env.sh}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "missing local prover environment: $ENV_FILE" >&2
  echo "build the local prover first, then source or point LOCAL_PROVER_ENV at an env file" >&2
  exit 2
fi

# shellcheck disable=SC1090
. "$ENV_FILE"

if [[ " ${JAVA_TOOL_OPTIONS:-} " != *" -Djava.awt.headless=true "* ]]; then
  export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-Djava.awt.headless=true"
fi

VENV="${LOCAL_PROVER_VENV:-$ROOT/.local-prover/venvs/certora-prover}"
OUT_BASE="${LOCAL_PROVER_BENCH_DIR:-$ROOT/.local-prover/benchmarks}"
PER_CONFIG_TIMEOUT_SECONDS="${PER_CONFIG_TIMEOUT_SECONDS:-}"
LOCAL_PROVER_RULE_SANITY="${LOCAL_PROVER_RULE_SANITY:-none}"
TIME_BIN="${LOCAL_PROVER_TIME:-}"

if [[ -z "$TIME_BIN" ]]; then
  if command -v gtime >/dev/null 2>&1; then
    TIME_BIN="$(command -v gtime)"
  elif /usr/bin/time -f '%e' true >/dev/null 2>&1; then
    TIME_BIN="/usr/bin/time"
  else
    echo "missing GNU time; install it or set LOCAL_PROVER_TIME" >&2
    exit 2
  fi
fi

if [[ ! -x "$VENV/bin/python" ]]; then
  echo "missing Python venv: $VENV/bin/python" >&2
  exit 2
fi

if [[ ! -f "$CERTORA/emv.jar" || ! -f "$CERTORA/certoraRun.py" ]]; then
  echo "missing local Certora build outputs under CERTORA=$CERTORA" >&2
  exit 2
fi

rules=(
  execute
  extensible
  fallback
  guards
  hash
  module
  nativeTokenRefund
  owner
  safe
  safeMigration
  safeToL2Setup
  setup
  signatures
)

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
out="$OUT_BASE/safe-workflow-local-$stamp"
mkdir -p "$out"

csv="$out/results.csv"
reports="$out/reports.tsv"
overall="$out/overall.txt"

printf 'rule,elapsed_seconds,user_seconds,system_seconds,cpu_percent,max_rss_kb,exit_status,fs_inputs,fs_outputs,major_faults,minor_faults,involuntary_context_switches,voluntary_context_switches\n' > "$csv"
printf 'rule\treport_dir\toutput_json\n' > "$reports"

cd "$SAFE" || exit 1
if ! make -C certora munged > "$out/munged.log" 2>&1; then
  echo "failed to generate Safe munged sources; see $out/munged.log" >&2
  exit 1
fi

overall_start="$(date +%s)"
{
  echo "benchmark_dir=$out"
  echo "start_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "per_config_timeout_seconds=${PER_CONFIG_TIMEOUT_SECONDS:-none}"
  echo "rule_sanity=$LOCAL_PROVER_RULE_SANITY"
  echo "java_tool_options=${JAVA_TOOL_OPTIONS:-}"
  echo "time_bin=$TIME_BIN"
} | tee "$overall"

for rule in "${rules[@]}"; do
  echo "[$(date -u +%H:%M:%S)] starting $rule"
  log="$out/$rule.log"
  row="$out/$rule.time.csv"
  before_report_dir="$(ls -td "$SAFE"/emv-*-certora-*/Reports 2>/dev/null | head -n 1 || true)"

  cmd=(
    "$VENV/bin/python" "$CERTORA/certoraRun.py"
    "certora/conf/$rule.conf"
    --wait_for_results=all
    --rule_sanity "$LOCAL_PROVER_RULE_SANITY"
    --jar "$CERTORA/emv.jar"
  )

  if [[ -n "$PER_CONFIG_TIMEOUT_SECONDS" ]]; then
    if command -v timeout >/dev/null 2>&1; then
      timed_cmd=(timeout --preserve-status "$PER_CONFIG_TIMEOUT_SECONDS" "${cmd[@]}")
    elif command -v gtimeout >/dev/null 2>&1; then
      timed_cmd=(gtimeout --preserve-status "$PER_CONFIG_TIMEOUT_SECONDS" "${cmd[@]}")
    else
      timed_cmd=("$VENV/bin/python" "$ROOT/scripts/run-with-timeout.py" "$PER_CONFIG_TIMEOUT_SECONDS" -- "${cmd[@]}")
    fi
  else
    timed_cmd=("${cmd[@]}")
  fi

  "$TIME_BIN" \
    -f "$rule,%e,%U,%S,%P,%M,%x,%I,%O,%F,%R,%c,%w" \
    -o "$row" \
    "${timed_cmd[@]}" \
    > "$log" 2>&1

  status="$?"
  cat "$row" >> "$csv"

  report_dir="$(ls -td "$SAFE"/emv-*-certora-*/Reports 2>/dev/null | head -n 1 || true)"
  if [[ "$report_dir" == "$before_report_dir" ]]; then
    report_dir=""
  fi
  output_json=""
  if [[ -n "$report_dir" && -f "$report_dir/output.json" ]]; then
    output_json="$("$VENV/bin/python" -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), sort_keys=True))' "$report_dir/output.json" 2>/dev/null || true)"
  fi
  printf '%s\t%s\t%s\n' "$rule" "$report_dir" "$output_json" >> "$reports"

  echo "[$(date -u +%H:%M:%S)] finished $rule status=$status report=$report_dir"
done

overall_end="$(date +%s)"
{
  echo "end_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "elapsed_seconds=$((overall_end - overall_start))"
  echo "results_csv=$csv"
  echo "reports_tsv=$reports"
} | tee -a "$overall"
