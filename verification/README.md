# Formal Verification Report (`kcli` at `41a9f6a`)

**All 4 TLA+ design invariants passed exhaustively at two model sizes (`VERDICT: PASS`), and both CBMC 6.11.0 bounded model checks passed on unmodified K-compiled C (`VERIFIED`, 6/6 and 7/7 covers reached).** All 6 deliberately planted mutants (4 TLA+ + 2 CBMC) were caught by their intended invariants/rules. Escape-hatch scans reported 0 hatches.

## Reproduce

```sh
python3 verification/verify.py
```

Production files under `src/` and `kcli.k` are pinned to commit `41a9f6ace45f7a932e73874bcda0b74b21d444e4` and verified read-only (`git diff --exit-code`).

## 1. TLA+ Design Model Checking ([MergePrecedence.tla](../specs/tla/MergePrecedence.tla))

Models `kcli`'s 4-layer configuration precedence (`CLI > Env > Config > Default`), required/conflict/dependency checks, and sensitive redaction in diagnostic reports (`src/core/merge.k`). All 8 variables and 9 actions are anchored (`ANCHORS OK`, deadlock checking ON).

| Config | Flags | Generated | Distinct | Queue left | Depth | Verdict |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| [MergePrecedence.cfg](../specs/tla/MergePrecedence.cfg) | 3 (`tls`, `cert`, `insecure`) | 49,545 | 16,384 | 0 | 16 | **PASS** |
| [Larger.cfg](../specs/tla/Larger.cfg) | 4 (`tls`, `cert`, `insecure`, `token`) | 995,697 | 262,144 | 0 | 20 | **PASS** |

| Invariant | Outcome | Source Anchor | Able-to-fail Mutant |
| --- | --- | --- | --- |
| `StrictPrecedence` (CLI > Env > Config > Default) | sync | `src/core/merge.k:13-19,65-99` | `MergePrecedence.tla:85` `'SRC_CLI' -> 'SRC_ENV'` (`VIOLATION`) |
| `ConflictSoundness` (no execute with conflicting explicit flags) | sync | `src/core/merge.k:113-120` | `MergePrecedence.tla:102` `'~HasConflict' -> 'TRUE'` (`VIOLATION`) |
| `RequireSoundness` (no execute missing required/dep flags) | sync | `src/core/merge.k:108-129` | `MergePrecedence.tla:103` `'~MissingDep' -> 'TRUE'` (`VIOLATION`) |
| `NoSensitiveLeak` (sensitive values never emitted in reports) | sync | `src/core/merge.k:175-186` | `MergePrecedence.tla:118` `'THEN FALSE' -> 'THEN TRUE'` (`VIOLATION`) |

## 2. CBMC 6.11.0 Bounded Model Checking ([bmc-rules.md](bmc-rules.md))

Frozen rules SHA-256: `507648d2e9024a51c34cf7931548f700fd6e0cf3b4e1a872d6d204d6f3a68611` (`FROZEN`, headless freeze).
[bmc/extract.py](../bmc/extract.py) compiles `tests/e2e_all.k` with `k -O0 --no-bce` and extracts the unmodified C bodies with all K slice bounds (`K_IDX`) and checked arithmetic traps mapped to `__CPROVER_assert(0, ...)`.

| Harness | Verdict | Runtime | Bound & Reason | Covers | Mutant Proof |
| --- | --- | ---: | --- | --- | --- |
| `strict_parse_i64` ([parse_int_bmc.c](../bmc/parse_int_bmc.c)) | **VERIFIED** | 29.0 s | `n <= 21` (20B = `INT64_MIN` + 1 overflow digit; `--unwind 22`) | 6/6 | `strict_parse_i64.h:72` `'9223372036854775808ULL' -> '9223372036854775807ULL'` **CAUGHT** on R1 |
| `close_spelling` ([spelling_bmc.c](../bmc/spelling_bmc.c)) | **VERIFIED** | 0.3 s | `al, bl <= 6` (covers all structural branches; `--unwind 8`) | 7/7 | `close_spelling.h:148` `'if (sub_ok_g)' -> 'if (0)'` **CAUGHT** on R2 |

## Scope & Limits (What Formal Checks Cannot See)

- Inputs beyond the stated CBMC bounds (`n > 21` for `strict_parse_i64`, `len > 6` for `close_spelling`).
- K compiler codegen correctness beyond the extracted C functions, OS kernel stdio/termios behavior, and `f64` libc parsing (`parse_flt`).
- TLA+ checks finite flag sets (3 and 4 flags) and abstracts raw string values into layer-presence booleans.
