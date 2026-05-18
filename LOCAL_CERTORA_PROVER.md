# Local Certora Prover Notes

These notes capture the non-obvious local-run details for reproducing the Safe Certora workflow without submitting to Certora cloud. They intentionally avoid generic dependency bootstrap instructions.

## Local Environment

The repo-local toolchain lives under:

```sh
/home/mmv/Projects/certora-prover-local/.local-prover
```

Source the environment helper before building or running:

```sh
cd /home/mmv/Projects/certora-prover-local
. .local-prover/env.sh
```

Important environment values:

```sh
CERTORA=/home/mmv/Projects/certora-prover-local/.local-prover/certora
JAVA_HOME=/home/mmv/Projects/certora-prover-local/.local-prover/jdk/current
GRADLE_USER_HOME=/home/mmv/Projects/certora-prover-local/.local-prover/gradle-home
LOCAL_PROVER_VENV=/home/mmv/Projects/certora-prover-local/.local-prover/venvs/certora-prover
```

`CERTORA` has two roles:

- Gradle copies local prover outputs there during `assemble`.
- `certoraRun.py` discovers the local prover from `$CERTORA/emv.jar`.

Expected local build outputs:

```text
$CERTORA/emv.jar
$CERTORA/certoraRun.py
$CERTORA/tac_optimizer
$CERTORA/certora_jars/Typechecker.jar
```

Use the venv interpreter directly for local runs:

```sh
/home/mmv/Projects/certora-prover-local/.local-prover/venvs/certora-prover/bin/python
```

The Safe workflow pins `certora-cli==7.29.2`, but this local benchmark calls the checked-out `$CERTORA/certoraRun.py` directly rather than relying on the installed console script.

## Build And Runtime Quirks

The repo Gradle wrapper is too old for the Java 19 bytecode settings used by this checkout. Use local Gradle 7.6.x:

```sh
cd /home/mmv/Projects/certora-prover-local
. .local-prover/env.sh
cd CertoraProver
gradle --no-daemon assemble
```

Gradle may need to run outside a network-restricted sandbox because even `--no-daemon` starts a single-use local daemon process and opens a local socket.

Keep `GRADLE_USER_HOME` in `.local-prover`. Do not set a global `CARGO_TARGET_DIR`: some Gradle tasks expect each Rust subproject's default `target/release` outputs and can miss `tac_optimizer` if the target dir is redirected globally.

Set Java headless mode for WSL/local sessions:

```sh
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-Djava.awt.headless=true"
```

Without it, local reporting tried to initialize AWT/SystemTray through `DISPLAY=:0` and failed with an X11 connection error.

The local prover also hit WSL clock skew where `System.currentTimeMillis()` moved backwards while constructing report timings. The local patch in `CertoraProver/src/main/kotlin/rules/VerifyTime.kt` clamps negative reporting durations to zero instead of throwing:

```text
Expected the startTime ... to be at most the endTime ...
```

This only affects reported duration accounting. It does not change solver queries or proof results.

## Safe Workflow Matching

Safe's workflow command is:

```sh
cd certora
touch applyHarness.patch
make munged
cd ..
certoraRun certora/conf/${rule}.conf --wait_for_results=all
```

The local runner uses the same 13 config names and regenerates `certora/munged`, but adds local-only flags:

```sh
--jar "$CERTORA/emv.jar"
--rule_sanity none
```

`--jar` is required to force the local prover path and avoid cloud submission.

`--rule_sanity none` is intentionally explicit. Safe's workflow and several Safe config files omit `rule_sanity`; this local jar defaults omitted sanity to `basic`, which generated expensive `rule_not_vacuous` and `invariant_not_trivial_postcondition` jobs. Per Certora team guidance, sanity checks are for development, not this production-style workflow comparison, so local benchmarks should pass `--rule_sanity none` explicitly.

The local runner defaults to:

```sh
LOCAL_PROVER_RULE_SANITY="${LOCAL_PROVER_RULE_SANITY:-none}"
```

It also supports `LOCAL_PROVER_TIME` for a GNU-compatible `time` binary and falls back through `timeout`, `gtimeout`, or `scripts/run-with-timeout.py` for per-config timeouts.

## Safe Source And solc

Safe configs import from generated munged sources:

```sh
cd /home/mmv/Projects/certora-prover-local/safe-smart-account
make -C certora munged
```

The Safe configs use:

```json
"solc": "solc7.6"
```

`solc-select` exposes `solc`, so the local toolchain includes:

```text
/home/mmv/Projects/certora-prover-local/.local-prover/bin/solc7.6
```

The shim runs:

```sh
SOLC_VERSION=0.7.6 exec solc "$@"
```

Keep `.local-prover/bin` before the user-local `solc-select` bin directory in `PATH`.

## Smoke Run

Command used from `safe-smart-account`:

```sh
cd /home/mmv/Projects/certora-prover-local
. .local-prover/env.sh
cd safe-smart-account
timeout --preserve-status 600 \
  /home/mmv/Projects/certora-prover-local/.local-prover/venvs/certora-prover/bin/python \
  "$CERTORA/certoraRun.py" \
  certora/conf/setup.conf \
  --rule setupThresholdZeroAndSetsPositiveThreshold \
  --jar "$CERTORA/emv.jar" \
  --prover_args "-s z3"
```

Result:

- Exit status: `0`
- Wall clock: `31.19s`
- User CPU: `143.93s`
- CPU: `531%`
- Max RSS: `2789572 KiB`
- Report: `/home/mmv/Projects/certora-prover-local/safe-smart-account/emv-5-certora-17-May--23-37/Reports`
- Output JSON: `setupThresholdZeroAndSetsPositiveThreshold` and `envfreeFuncsStaticCheck` were `SUCCESS`.

## Machine Configuration

| Item | Value |
| --- | --- |
| OS | Ubuntu 24.04.4 LTS under WSL2 |
| Kernel | Linux `5.15.167.4-microsoft-standard-WSL2` |
| Architecture | `x86_64` |
| CPU | AMD Ryzen 9 7900 12-Core Processor |
| CPU topology | 1 socket, 12 cores, 24 threads |
| RAM | 30 GiB |
| Swap | 8.0 GiB |
| Workspace disk | `/dev/sdc`, 1007 GiB total, 809 GiB free at benchmark time |
| JDK | Temurin OpenJDK `19.0.2+7` |
| Gradle | `7.6.4` |
| Python | `3.12.11` in `.local-prover/venvs/certora-prover` |
| Z3 | `4.16.0` |
| cvc5 | `1.3.4` |
| Solidity | `solc 0.7.6+commit.7338295f` through `solc-select` and the `solc7.6` shim |
| Rust | `rustc 1.95.0`, `cargo 1.95.0` |

## Sanity-None Benchmark

Command:

```sh
cd /home/mmv/Projects/certora-prover-local
/usr/bin/time -v \
  -o /home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-rule-sanity-none-overall-20260518T073927Z.time \
  env PER_CONFIG_TIMEOUT_SECONDS=3600 LOCAL_PROVER_RULE_SANITY=none \
  scripts/run-safe-workflow-local.sh \
  > /home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-rule-sanity-none-overall-20260518T073927Z.log \
  2>&1
```

Artifacts:

```text
/home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260518T073927Z
/home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260518T073927Z/results.csv
/home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-20260518T073927Z/reports.tsv
/home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-rule-sanity-none-overall-20260518T073927Z.log
/home/mmv/Projects/certora-prover-local/.local-prover/benchmarks/safe-workflow-local-rule-sanity-none-overall-20260518T073927Z.time
```

Overall:

- Start: `2026-05-18T07:39:27Z`
- End: `2026-05-18T07:56:38Z`
- Script elapsed: `1031s`
- `/usr/bin/time -v` wall clock: `17:11.84`
- User CPU: `11947.88s`
- System CPU: `498.76s`
- CPU: `1206%`
- Max RSS: `5013328 KiB`
- Swaps: `0`
- Wrapper exit status: `0`

Per-config results:

| Config | Exit | Wall s | User CPU s | CPU % | Max RSS KiB | Report |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `execute` | 0 | 33.62 | 221.38 | 726% | 2524588 | `emv-17-certora-18-May--09-39/Reports` |
| `extensible` | 0 | 121.92 | 349.46 | 316% | 4394152 | `emv-18-certora-18-May--09-40/Reports` |
| `fallback` | 0 | 34.56 | 249.66 | 806% | 3040484 | `emv-19-certora-18-May--09-42/Reports` |
| `guards` | 0 | 185.37 | 726.17 | 429% | 3297008 | `emv-20-certora-18-May--09-42/Reports` |
| `hash` | 0 | 55.40 | 275.06 | 550% | 3417452 | `emv-21-certora-18-May--09-45/Reports` |
| `module` | 0 | 67.54 | 592.91 | 944% | 3846732 | `emv-22-certora-18-May--09-46/Reports` |
| `nativeTokenRefund` | 0 | 27.84 | 133.82 | 539% | 1961136 | `emv-23-certora-18-May--09-47/Reports` |
| `owner` | 0 | 386.57 | 8380.61 | 2205% | 5013328 | `emv-24-certora-18-May--09-48/Reports` |
| `safe` | 0 | 47.05 | 492.09 | 1138% | 4309492 | `emv-25-certora-18-May--09-54/Reports` |
| `safeMigration` | 0 | 12.76 | 108.71 | 919% | 1812896 | `emv-26-certora-18-May--09-55/Reports` |
| `safeToL2Setup` | 0 | 10.72 | 77.97 | 795% | 1098440 | `emv-27-certora-18-May--09-55/Reports` |
| `setup` | 0 | 29.19 | 136.74 | 536% | 2388176 | `emv-28-certora-18-May--09-55/Reports` |
| `signatures` | 1 | 34.63 | 203.14 | 648% | 2128928 | `emv-29-certora-18-May--09-56/Reports` |

Result differences and notes:

- `module` completed successfully in `67.54s` with `--rule_sanity none`. The earlier one-hour timeout was caused by generated sanity checks, not by memory pressure or insufficient CPU for the main ModuleReach proof.
- `owner` completed successfully in `386.57s`; the earlier run was also dominated by generated sanity work.
- `safeMigration` and `safeToL2Setup` changed from local `SANITY_FAIL` under omitted/default sanity to success with explicit `--rule_sanity none`.
- `signatures` still fails. `Reports/output.json` has `checkSignatures: FAIL` and `ownerSignaturesAreProvidedForExecTransaction: SUCCESS`. The log also reports a callgraph construction failure around `execTransaction(...)`, followed by the concrete violation message `checkNSignatures called twice separately...`.
- Peak RSS stayed under 5 GiB, so the timeout symptoms were not RAM exhaustion on this machine.

## Ignored Local Artifacts

Do not commit generated local artifacts:

```text
.local-prover/
safe-smart-account/emv-*-certora-*/
safe-smart-account/.certora_internal/
safe-smart-account/certora/munged/
CertoraProver/**/build/
CertoraProver/**/target/
```
