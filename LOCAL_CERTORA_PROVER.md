# Local Certora Prover Notes

These notes capture the non-obvious pieces needed to run the open-source `CertoraProver` checkout locally against `safe-smart-account`. They intentionally skip the ordinary dependency bootstrap steps.

## Reusable Environment

Use the local environment helper before building or running:

```sh
. /home/mmv/projects/certora-experiment/.local-prover/env.sh
```

The important part is not just `PATH`. `CERTORA` must point at the local prover install output:

```sh
CERTORA=/home/mmv/projects/certora-experiment/.local-prover/certora
```

That one variable has two roles:

- Gradle copies `emv.jar`, `certoraRun.py`, `tac_optimizer`, and `certora_jars/*` there during `assemble`.
- `certoraRun.py` treats the presence of `$CERTORA/emv.jar` as the local prover installation.

For this setup, the expected build outputs are:

```text
$CERTORA/emv.jar
$CERTORA/certoraRun.py
$CERTORA/tac_optimizer
$CERTORA/certora_jars/Typechecker.jar
```

The environment helper does not put the Python venv on `PATH`. For repeatable local runs, use the venv interpreter explicitly:

```sh
/home/mmv/projects/certora-experiment/.local-prover/venvs/certora-prover/bin/python
```

## Gradle And Rust Build Quirks

The repo wrapper points at Gradle 7.2, but the repo config asks for Java 19 bytecode. Use a newer local Gradle 7.6.x instead; Gradle's Java 19 support starts at 7.6.

Always set `GRADLE_USER_HOME` to the workspace-local cache. Without that, Gradle tried to initialize native services from the default home location and failed before the build with:

```text
Could not initialize native services.
Failed to load native library 'libnative-platform.so' for Linux amd64.
```

Do not set a global `CARGO_TARGET_DIR` for the prover build. The Gradle tasks for `fried-egg` and `scripts/Gimli-DWARF-JSONDump` declare and copy outputs from each Rust subproject's default `target/release` directory. Redirecting Cargo target output elsewhere can make Gradle miss `tac_optimizer` or `Gimli-DWARF-JSONDump`.

The build command used was:

```sh
cd /home/mmv/projects/certora-experiment/CertoraProver
gradle --no-daemon assemble
```

## Forcing A Local Prover Run

Pass the jar explicitly when running Safe specs:

```sh
--jar "$CERTORA/emv.jar"
```

This makes the local Java invocation explicit and avoids accidentally going down the cloud submission path if `CERTORA` or `PATH` is wrong.

The local prover command printed by `certoraRun.py` should look like:

```text
java -jar /home/mmv/projects/certora-experiment/.local-prover/certora/emv.jar ...
```

## Safe-Specific Source Preparation

The Safe harness imports from `certora/munged`, not directly from `contracts`. Generate that directory first:

```sh
cd /home/mmv/projects/certora-experiment/safe-smart-account
make -C certora munged
```

This applies `certora/applyHarness.patch` to a copied contracts tree. The directory is ignored by the Safe repo, but the prover run needs it.

## solc-select And solc7.6

`solc-select` exposes a `solc` wrapper, while the Safe Certora configs use:

```json
"solc": "solc7.6"
```

The local setup therefore includes this shim at `.local-prover/bin/solc7.6`:

```sh
SOLC_VERSION=0.7.6 exec solc "$@"
```

Keep `.local-prover/bin` before the user-global `solc-select` bin directory in `PATH`. That lets the Safe config keep using `solc7.6`, while `solc-select` still owns the actual compiler binary and version selection.

## Solver Selection

`certora/conf/setup.conf` does not pin a solver. With the default local prover settings, the run also tried optional `yices-smt2`; because Yices was not installed, the report included `solverException_unknownSolver_*.txt`, but the main rule still proved successfully through the installed solver path.

For a cleaner smoke run, pin Z3 from the CLI:

```sh
--prover_args "-s z3"
```

The config also has:

```json
"rule_sanity": "basic"
```

That adds a generated `rule_not_vacuous` check. Seeing a "Violated" line for `setupThresholdZeroAndSetsPositiveThreshold-rule_not_vacuous` is expected for this sanity witness; the actual rule result is in `Reports/output.json`.

## Smoke Run Used

From `safe-smart-account`:

```sh
/home/mmv/projects/certora-experiment/.local-prover/venvs/certora-prover/bin/python "$CERTORA/certoraRun.py" \
  certora/conf/setup.conf \
  --rule setupThresholdZeroAndSetsPositiveThreshold \
  --jar "$CERTORA/emv.jar" \
  --prover_args "-s z3"
```

Result:

- Exit code: `0`
- Report directory: `/home/mmv/projects/certora-experiment/safe-smart-account/emv-2-certora-17-May--15-37/Reports`
- Final HTML report: `emv-2-certora-17-May--15-37/Reports/FinalResults.html`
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

## Benchmark Harness

The commit-friendly benchmark harness is:

```sh
/home/mmv/projects/certora-experiment/scripts/run-safe-workflow-local.sh
```

It sources `${LOCAL_PROVER_ENV:-/home/mmv/projects/certora-experiment/.local-prover/env.sh}`, uses the local venv Python directly, regenerates `certora/munged`, runs the Safe workflow matrix sequentially, and writes timing artifacts under `.local-prover/benchmarks`. It keeps going after individual config failures so one bad or divergent spec does not hide timing data for later configs.

Set `PER_CONFIG_TIMEOUT_SECONDS` for the next-machine benchmark if you want to avoid another unbounded `module` or `owner` wait:

```sh
PER_CONFIG_TIMEOUT_SECONDS=3600 /home/mmv/projects/certora-experiment/scripts/run-safe-workflow-local.sh
```

## Workflow Matrix Benchmark

Safe's GitHub workflow runs these 13 configs as a matrix:

```text
execute, extensible, fallback, guards, hash, module, nativeTokenRefund,
owner, safe, safeMigration, safeToL2Setup, setup, signatures
```

The cloud workflow run being compared against reportedly took about 21 minutes. The local benchmark below is not a perfect apples-to-apples comparison:

- The GitHub workflow matrix runs configs as separate jobs; this benchmark ran them sequentially to capture per-config `/usr/bin/time -v` wall clock and RSS.
- The cloud backend can distribute solver work differently than the open-source local prover jar.
- The benchmark used the same config files and did not add solver overrides. Some configs therefore used their checked-in `prover_args`; configs without a solver pin used local defaults.
- `module` and `owner` were manually terminated after they stopped making useful progress locally.

The command shape was:

```sh
cd /home/mmv/projects/certora-experiment
/usr/bin/time -v -o .local-prover/benchmarks/safe-workflow-local-overall.time \
  scripts/run-safe-workflow-local.sh
```

Raw benchmark artifacts:

```text
/home/mmv/projects/certora-experiment/.local-prover/benchmarks/safe-workflow-local-20260517T154224Z/results.csv
/home/mmv/projects/certora-experiment/.local-prover/benchmarks/safe-workflow-local-20260517T154224Z/reports.tsv
/home/mmv/projects/certora-experiment/.local-prover/benchmarks/safe-workflow-local-overall.time
```

Benchmark machine configuration:

| Item | Value |
| --- | --- |
| OS | Ubuntu 26.04 LTS, Linux `7.0.0-15-generic`, `x86_64` |
| CPU | 11th Gen Intel Core i5-1135G7 @ 2.40GHz |
| CPU topology | 1 socket, 4 cores, 8 threads |
| Memory | 61 GiB RAM, 8 GiB swap |
| Workspace disk | 98 GiB filesystem, 48 GiB free at benchmark time |
| JDK | Temurin OpenJDK `19.0.2+7` |
| Gradle | `7.6.4` |
| Python | `3.11.15` in `.local-prover/venvs/certora-prover` |
| Z3 | `4.16.0` |
| cvc5 | `1.3.4` |
| Solidity | `solc` `0.7.6+commit.7338295f` through `solc-select` and the `solc7.6` shim |
| Rust | `rustc`/`cargo` `1.95.0` |

Overall local benchmark attempt:

- Start: `2026-05-17T15:42:25Z`
- End: `2026-05-17T18:55:22Z`
- Wall clock: `3:12:57`
- Peak RSS across the benchmark: `5.55 GiB`
- Exit status of wrapper: `0`, because the harness kept going after per-config failures.

Per-config results:

| Config | Status | Wall | User CPU | CPU % | Max RSS | Notes |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `execute` | OK | 1.3m | 6.2m | 510% | 2.51 GiB |  |
| `extensible` | OK | 4.2m | 8.9m | 219% | 5.55 GiB | Highest measured memory use. |
| `fallback` | OK | 1.2m | 6.1m | 536% | 2.45 GiB |  |
| `guards` | OK | 14.9m | 25.2m | 180% | 3.75 GiB | Slowest completed config. Most time was generated sanity checks. |
| `hash` | OK | 1.2m | 6.9m | 577% | 3.58 GiB |  |
| `module` | exit 1 | 127.3m | 917.0m | 721% | 4.31 GiB | Manually terminated after more than 2h. It sat at `5/13` processed, `36` complete, `30` pending for about 2h in generated invariant sanity checks. |
| `nativeTokenRefund` | OK | 1.5m | 3.3m | 238% | 1.78 GiB |  |
| `owner` | exit 1 | 33.6m | 85.4m | 257% | 4.61 GiB | Manually terminated after about 33m. It stopped making progress at `123` complete, `42` pending. |
| `safe` | OK | 4.4m | 15.6m | 368% | 4.66 GiB |  |
| `safeMigration` | exit 1 | 0.6m | 2.6m | 441% | 1.84 GiB | Local prover returned `SANITY_FAIL` for migration methods under `MIGRATION_SINGLETONisAlwaysCurrentContract`. |
| `safeToL2Setup` | exit 1 | 0.4m | 1.6m | 411% | 1.35 GiB | Local prover returned `SANITY_FAIL` for `SafeToL2Setup.setupToL2(address)` under `_SELFisAlwaysCurrentContract`. |
| `setup` | OK | 0.8m | 3.1m | 382% | 2.58 GiB |  |
| `signatures` | exit 1 | 1.6m | 6.5m | 428% | 2.25 GiB | Local prover returned `FAIL` for `checkSignatures`; `ownerSignaturesAreProvidedForExecTransaction` succeeded. |

Takeaways:

- Local sequential execution is much slower than the reported 21 minute cloud matrix. The local run had already exceeded the cloud wall time before reaching the slow `module` config.
- The biggest local wall-time problems were not the short configs, but invariant-heavy configs with generated sanity checks: `module`, `owner`, and `guards`.
- `module` alone consumed more than 2h before manual termination. Its user CPU was about 917 minutes, showing heavy multi-core solver use despite low apparent progress.
- Several configs did not just run slowly; they produced local prover result differences (`SANITY_FAIL` or `FAIL`). Treat `safeMigration`, `safeToL2Setup`, and `signatures` as semantic/version differences or local-prover investigation items, not timing successes.
- Peak memory stayed below 6 GiB in this sequential run. CPU parallelism was high in some rows, especially `module` at `721%`.

## SafeMigration And SafeToL2Setup Sanity

The local benchmark did use the relevant workflow configs:

```text
certora/conf/safeMigration.conf
certora/conf/safeToL2Setup.conf
```

Both are listed directly in Safe's workflow matrix through `certora/conf/${{ matrix.rule }}.conf`. Neither config sets `rule_sanity`; the benchmark logs confirm the jar commands did not include `-ruleSanityChecks`. The surprising local behavior is that the open-source jar itself defaults `ruleSanityChecks` to `basic`, so omitting the option is not the same as disabling sanity in this build.

The failures do not look like the main invariants failing. They look like generated sanity checks around those invariants:

- `safeMigration` reported `SANITY_FAIL` for the direct `SafeMigration.migrate*` methods under `MIGRATION_SINGLETONisAlwaysCurrentContract`, while the same invariant checks against the `SafeMock` delegate-call paths were `SUCCESS`.
- `safeToL2Setup` reported `SANITY_FAIL` for `SafeToL2Setup.setupToL2(address)` under `_SELFisAlwaysCurrentContract`, while the delegate-call paths were `SUCCESS`.
- `SafeToL2Setup.spec` already warns that `_SELFisAlwaysCurrentContract` fails sanity when `"rule_sanity": "basic"` is enabled.

Confirmatory reruns with sanity disabled passed locally:

```sh
cd /home/mmv/projects/certora-experiment/safe-smart-account
/home/mmv/projects/certora-experiment/.local-prover/venvs/certora-prover/bin/python "$CERTORA/certoraRun.py" \
  certora/conf/safeMigration.conf \
  --jar "$CERTORA/emv.jar" \
  --rule_sanity none

/home/mmv/projects/certora-experiment/.local-prover/venvs/certora-prover/bin/python "$CERTORA/certoraRun.py" \
  certora/conf/safeToL2Setup.conf \
  --jar "$CERTORA/emv.jar" \
  --rule_sanity none
```

Results:

| Config | Result With `--rule_sanity none` | Wall | Max RSS | Report |
| --- | --- | ---: | ---: | --- |
| `safeMigration` | exit `0`, all rules `SUCCESS` | 18s | 1.32 GiB | `safe-smart-account/emv-16-certora-17-May--19-27/Reports/output.json` |
| `safeToL2Setup` | exit `0`, all rules `SUCCESS` | 13s | 0.99 GiB | `safe-smart-account/emv-17-certora-17-May--19-27/Reports/output.json` |

So this is probably not a Safe contract bug. The strongest current explanation is a prover behavior/version/default difference: the Safe configs omit `rule_sanity`, while the local open-source jar treats omission as `basic`. These specs were written or run in the cloud in a way that did not make those sanity checks fail the job. The direct-call sanity failures are consistent with the specs' model: the direct non-view library calls are expected to revert, while the meaningful migration/setup behavior is exercised through delegate calls from `SafeMock`.

## Generated Paths

Generated paths from this local run:

```text
/home/mmv/projects/certora-experiment/.local-prover
/home/mmv/projects/certora-experiment/CertoraProver/.gradle
/home/mmv/projects/certora-experiment/CertoraProver/build
/home/mmv/projects/certora-experiment/CertoraProver/*/build
/home/mmv/projects/certora-experiment/CertoraProver/lib/*/build
/home/mmv/projects/certora-experiment/CertoraProver/fried-egg/Cargo.lock
/home/mmv/projects/certora-experiment/CertoraProver/fried-egg/target
/home/mmv/projects/certora-experiment/CertoraProver/scripts/Gimli-DWARF-JSONDump/target
/home/mmv/projects/certora-experiment/safe-smart-account/certora/munged
/home/mmv/projects/certora-experiment/safe-smart-account/.certora_internal
/home/mmv/projects/certora-experiment/safe-smart-account/emv-*-certora-*
/home/mmv/projects/certora-experiment/.local-prover/benchmarks
```
