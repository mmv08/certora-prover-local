# Local Certora Prover Notes

These notes capture the non-obvious pieces needed to build the open-source
`CertoraProver` checkout locally and run it against `safe-smart-account`
without submitting to Certora cloud.

This checkout was reproduced on:

```text
/Users/mmvs/projects/certora-prover-local
```

## Reusable Environment

Use the generated local environment helper before building or running:

```sh
. /Users/mmvs/projects/certora-prover-local/.local-prover/env.sh
```

The important variable is:

```sh
CERTORA=/Users/mmvs/projects/certora-prover-local/.local-prover/certora
```

It has two roles:

- Gradle copies `emv.jar`, `certoraRun.py`, `tac_optimizer`, and
  `certora_jars/*` there during `assemble`.
- `certoraRun.py` treats the presence of `$CERTORA/emv.jar` as a local prover
  installation.

The local build produced these expected files:

```text
$CERTORA/emv.jar
$CERTORA/certoraRun.py
$CERTORA/tac_optimizer
$CERTORA/certora_jars/Typechecker.jar
```

The venv Python is intentionally used directly rather than relying on shell
activation:

```sh
/Users/mmvs/projects/certora-prover-local/.local-prover/venvs/certora-prover/bin/python
```

The local `env.sh` also exports:

```sh
JAVA_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/jdk
GRADLE_USER_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/gradle-cache
CARGO_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/cargo
RUSTUP_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/rustup
XDG_CACHE_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/cache/xdg
PIP_CACHE_DIR=/Users/mmvs/projects/certora-prover-local/.local-prover/cache/pip
TMPDIR=/Users/mmvs/projects/certora-prover-local/.local-prover/tmp
JAVA_TOOL_OPTIONS=-Djava.awt.headless=true
```

The `JAVA_TOOL_OPTIONS` setting is required in this Codex/macOS app context.
Without it, the local prover jar aborted with `SIGABRT` while initializing
AWT/AppKit (`RegisterApplication`) before proof results were written.

## Toolchain Commands Used

The local install used release archives under `.local-prover/downloads` and
expanded them under `.local-prover`:

```sh
mkdir -p .local-prover/downloads .local-prover/bin .local-prover/tmp \
  .local-prover/cache .local-prover/solvers .local-prover/jdks \
  .local-prover/venvs .local-prover/gradle-cache .local-prover/certora \
  .local-prover/cargo .local-prover/rustup

curl -fL -o .local-prover/downloads/temurin-jdk19-macos-aarch64.tar.gz \
  'https://github.com/adoptium/temurin19-binaries/releases/download/jdk-19.0.2%2B7/OpenJDK19U-jdk_aarch64_mac_hotspot_19.0.2_7.tar.gz'
curl -fL -o .local-prover/downloads/gradle-7.6.4-bin.zip \
  'https://services.gradle.org/distributions/gradle-7.6.4-bin.zip'
curl -fL -o .local-prover/downloads/z3-4.16.0-arm64-osx.zip \
  'https://github.com/Z3Prover/z3/releases/download/z3-4.16.0/z3-4.16.0-arm64-osx-15.7.3.zip'
curl -fL -o .local-prover/downloads/cvc5-macos-arm64.zip \
  'https://github.com/cvc5/cvc5/releases/download/cvc5-1.3.4/cvc5-macOS-arm64-static.zip'
curl -fL -o .local-prover/downloads/time-1.9.tar.gz \
  'https://ftp.gnu.org/gnu/time/time-1.9.tar.gz'
```

`time-1.9` was built locally because macOS `/usr/bin/time` does not support
`-v`:

```text
/usr/bin/time: illegal option -- v
```

Python dependencies:

```sh
python3 -m venv .local-prover/venvs/certora-prover
.local-prover/venvs/certora-prover/bin/python -m pip install --upgrade pip setuptools wheel
.local-prover/venvs/certora-prover/bin/python -m pip install -r CertoraProver/scripts/certora_cli_requirements.txt
```

`solc-select` was installed user-globally. Homebrew Python 3.14 enforces PEP
668, so the user install required the Homebrew override while still using
`--user`:

```sh
python3 -m pip install --user --break-system-packages --upgrade solc-select
solc-select install 0.7.6
solc-select use 0.7.6
```

On Apple Silicon, Solidity `0.7.6` is Intel-only. Rosetta was installed:

```sh
softwareupdate --install-rosetta --agree-to-license
```

`solc-select` detects Rosetta by calling `pgrep oahd`, but process-list access
is denied in this sandbox. The repo-local `.local-prover/bin/solc7.6` shim
therefore executes the installed compiler directly with `arch -x86_64` on
Darwin arm64, and falls back to `SOLC_VERSION=0.7.6 exec solc "$@"` elsewhere.

Rust was installed with local homes:

```sh
export CARGO_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/cargo
export RUSTUP_HOME=/Users/mmvs/projects/certora-prover-local/.local-prover/rustup
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o .local-prover/downloads/rustup-init.sh
sh .local-prover/downloads/rustup-init.sh -y --no-modify-path --default-toolchain stable --profile minimal
cargo install rustfilt --locked || cargo install rustfilt
```

## Build Commands

The repo Gradle wrapper points at Gradle 7.2, which is too old for this build's
Java 19 bytecode settings. Use the local Gradle 7.6.x install:

```sh
. /Users/mmvs/projects/certora-prover-local/.local-prover/env.sh
cd /Users/mmvs/projects/certora-prover-local/CertoraProver
gradle --no-daemon assemble
```

Result:

```text
BUILD SUCCESSFUL in 4m 30s
```

Keep `GRADLE_USER_HOME` workspace-local. Do not set a global
`CARGO_TARGET_DIR` for the prover build; Gradle expects the Rust helper
outputs in each subproject's default `target/release` directory.

## Safe Preparation And Smoke Run

Generate the Safe munged sources first:

```sh
make -C /Users/mmvs/projects/certora-prover-local/safe-smart-account/certora munged
```

Smoke command:

```sh
cd /Users/mmvs/projects/certora-prover-local/safe-smart-account
. ../.local-prover/env.sh
../.local-prover/venvs/certora-prover/bin/python "$CERTORA/certoraRun.py" \
  certora/conf/setup.conf \
  --rule setupThresholdZeroAndSetsPositiveThreshold \
  --jar "$CERTORA/emv.jar" \
  --prover_args "-s z3"
```

Smoke result:

- Exit code: `0`
- Report directory:
  `/Users/mmvs/projects/certora-prover-local/safe-smart-account/emv-2-certora-17-May--21-56/Reports`
- Final HTML report:
  `emv-2-certora-17-May--21-56/Reports/FinalResults.html`
- Machine-readable result:

```json
{
  "rules": {
    "envfreeFuncsStaticCheck": {
      "SUCCESS": [
        "getThreshold()"
      ]
    },
    "setupThresholdZeroAndSetsPositiveThreshold": "SUCCESS"
  }
}
```

The `rule_not_vacuous` sanity witness was reported as violated in the text
output, as expected for `rule_sanity: basic`; the target rule itself was
`SUCCESS`.

## Benchmark Harness

The harness is:

```sh
/Users/mmvs/projects/certora-prover-local/scripts/run-safe-workflow-local.sh
```

It sources `${LOCAL_PROVER_ENV:-$ROOT/.local-prover/env.sh}`, regenerates
`certora/munged`, runs the Safe workflow configs sequentially, and writes
timing artifacts under `.local-prover/benchmarks`.

macOS portability notes:

- `scripts/run-safe-workflow-local.sh` now uses `LOCAL_PROVER_TIME` or `gtime`
  when GNU time is available.
- If neither GNU `timeout` nor `gtimeout` is available, it uses
  `scripts/run-with-timeout.py`.
- The harness avoids recording a stale report path when a config fails before
  creating a new report.

Benchmark command used:

```sh
cd /Users/mmvs/projects/certora-prover-local
PER_CONFIG_TIMEOUT_SECONDS=3600 \
  .local-prover/bin/gtime -v \
  -o .local-prover/benchmarks/safe-workflow-local-overall.time \
  scripts/run-safe-workflow-local.sh
```

`/usr/bin/time -v` was requested originally, but this machine's `/usr/bin/time`
is BSD time and rejects `-v`; the local GNU `gtime` replacement was used
instead.

The run was intentionally aborted during `module` after observing sustained
lack of progress and repeated low-memory warnings. It did not submit to Certora
cloud.

Raw benchmark artifacts:

```text
/Users/mmvs/projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260517T195705Z/results.csv
/Users/mmvs/projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260517T195705Z/reports.tsv
/Users/mmvs/projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260517T195705Z/module.log
/Users/mmvs/projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-overall.time
```

The overall GNU time file is empty because the wrapper was killed externally
during the abort before GNU time flushed its summary. Per-config timing rows
were preserved for the completed configs. `module.time.csv` is also empty for
the same reason.

## Benchmark Machine

| Item | Value |
| --- | --- |
| OS | macOS `26.4.1` build `25E253` |
| Kernel/arch | Darwin `25.4.0`, `arm64` |
| Machine | MacBook Pro `Mac15,10` |
| CPU | Apple M3 Max |
| CPU topology | 1 Apple SoC, 14 cores, 14 hardware threads; 10 performance cores and 4 efficiency cores |
| Memory | 36 GB LPDDR5 |
| Swap | `sysctl vm.swapusage` was denied in the sandbox; `vm_stat` after abort showed `Swapins: 0`, `Swapouts: 0` |
| Workspace disk | 926 GiB filesystem, 734 GiB free at documentation time |
| JDK | Temurin OpenJDK `19.0.2+7` |
| Gradle | `7.6.4` |
| Python | `3.14.5` in `.local-prover/venvs/certora-prover` |
| Z3 | `4.16.0` |
| cvc5 | `1.3.4` |
| Solidity | `solc` `0.7.6+commit.7338295f.Darwin.appleclang` via `solc-select`, Rosetta, and the `solc7.6` shim |
| Rust | `rustc 1.95.0`, `cargo 1.95.0` |
| GNU time | `1.9` built under `.local-prover` |

## Partial Benchmark Result

- Start: `2026-05-17T19:57:05Z`
- Abort recorded: `2026-05-17T20:39:23Z`
- Approximate elapsed before abort: `42m18s`
- Per-config timeout requested: `3600` seconds
- Completed configs before abort: `execute`, `extensible`, `fallback`,
  `guards`, `hash`
- Current config at abort: `module`
- Configs not reached: `nativeTokenRefund`, `owner`, `safe`,
  `safeMigration`, `safeToL2Setup`, `setup`, `signatures`

Per-config completed rows:

| Config | Status | Wall | User CPU | CPU % | Max RSS | Report |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `execute` | OK | 37.89s | 207.68s | 615% | 2.28 GiB | `safe-smart-account/emv-3-certora-17-May--21-57/Reports` |
| `extensible` | OK | 186.53s | 348.13s | 208% | 3.89 GiB | `safe-smart-account/emv-4-certora-17-May--21-57/Reports` |
| `fallback` | OK | 38.45s | 206.20s | 612% | 1.97 GiB | `safe-smart-account/emv-5-certora-17-May--22-00/Reports` |
| `guards` | OK | 544.96s | 963.77s | 193% | 2.56 GiB | `safe-smart-account/emv-6-certora-17-May--22-01/Reports` |
| `hash` | OK | 39.01s | 217.02s | 631% | 2.16 GiB | `safe-smart-account/emv-7-certora-17-May--22-10/Reports` |
| `module` | aborted | about 28m after module start | unavailable | unavailable | unavailable | partial `safe-smart-account/emv-8-certora-17-May--22-11/Reports`; no `output.json` |

`module` evidence at abort:

```text
Ping 2m - Processed 5/13 (38%) rules. 92 tasks complete, 31 pending.
...
Ping 27m - Processed 5/13 (38%) rules. 92 tasks complete, 31 pending.
```

The stalled work was mainly generated sanity/vacuity checks for module-list
invariants, for example:

```text
inListReachable-Induction base: After the constructor-rule_not_vacuous
reachHeadNext-Induction base: After the constructor-rule_not_vacuous
nextNull-Induction base: After the constructor-rule_not_vacuous
reachableInList-Induction base: After the constructor-rule_not_vacuous
reach_next-Induction base: After the constructor-rule_not_vacuous
reach_null-Induction base: After the constructor-rule_not_vacuous
reach_invariant-Induction base: After the constructor-rule_not_vacuous
sentinelIsNotAmodule-Induction base: After the constructor-rule_not_vacuous
```

The log repeatedly reported low available system memory:

```text
Warning: Extremely low available memory: 59MB out of a total of 36864MB are left.
Available memory has recovered: 534MB out of a total of 36864MB are left.
```

Interpretation:

- `module` is not blocked on build, Solidity compilation, or cloud submission.
  It reaches the local prover and spends time in generated invariant sanity
  checks.
- More CPU alone is unlikely to be the first fix on this 36 GB machine. Extra
  cores can increase concurrent solver work and make memory pressure worse.
- More memory is the more direct hardware improvement for this run. A 64 GB+
  machine is a better candidate for the full local `module` benchmark.
- If the goal is to benchmark the main module rules rather than generated
  sanity witnesses, rerun with narrowed rules or changed sanity settings and
  record that as a separate benchmark variant.

## Generated Paths

These generated paths are intentionally ignored and should not be committed:

```text
/Users/mmvs/projects/certora-prover-local/.local-prover
/Users/mmvs/projects/certora-prover-local/CertoraProver/.gradle
/Users/mmvs/projects/certora-prover-local/CertoraProver/build
/Users/mmvs/projects/certora-prover-local/CertoraProver/*/build
/Users/mmvs/projects/certora-prover-local/CertoraProver/lib/*/build
/Users/mmvs/projects/certora-prover-local/CertoraProver/fried-egg/Cargo.lock
/Users/mmvs/projects/certora-prover-local/CertoraProver/fried-egg/target
/Users/mmvs/projects/certora-prover-local/CertoraProver/scripts/Gimli-DWARF-JSONDump/target
/Users/mmvs/projects/certora-prover-local/safe-smart-account/certora/munged
/Users/mmvs/projects/certora-prover-local/safe-smart-account/.certora_internal
/Users/mmvs/projects/certora-prover-local/safe-smart-account/emv-*-certora-*
/Users/mmvs/projects/certora-prover-local/.local-prover/benchmarks
```
