# Formal Verification Report (`kcli` `v1.0.0` at `b8b088b`)

**All 5 TLA+ design invariants passed exhaustively at two model sizes (up to 51,052,249 generated / 16,796,160 distinct states, `VERDICT: PASS`), and all 3 CBMC 6.11.0 bounded model checks passed on unmodified K-compiled C (`VERIFIED`, 6/6, 7/7, and 8/8 covers reached).** All 8 deliberately planted mutants (5 TLA+ + 3 CBMC) were caught by their intended invariants/rules. Escape-hatch scans reported 0 hatches.

## Reproduce

```sh
k test
python3 tests/e2e_verify.py
python3 verification/verify.py
```

Production files under `src/` and `kcli.k` are pinned to commit `b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa` and verified read-only (`git diff --exit-code`).

## 1. TLA+ Design Model Checking ([MergePrecedence.tla](../specs/tla/MergePrecedence.tla))

Models `kcli`'s 4-layer configuration precedence (`CLI > Env > Config > Default`), switch `active`-vs-`present` semantics (ensuring `--tls=false --insecure` is allowed while `--tls=true --insecure` is rejected), required/conflict/dependency checks (`src/core/merge.k`), and multi-channel sensitive redaction across `source_report`, `bind_err`, and `help_default`. All 10 variables and 9 actions are anchored (`ANCHORS OK`, deadlock checking ON).

| Config | Flags | Generated | Distinct | Queue left | Depth | Verdict |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| [MergePrecedence.cfg](../specs/tla/MergePrecedence.cfg) | 3 (`tls`, `cert`, `insecure`) | 2,662,435 | 1,049,760 | 0 | 16 | **PASS** |
| [Larger.cfg](../specs/tla/Larger.cfg) | 4 (`tls`, `cert`, `insecure`, `token`) | 51,052,249 | 16,796,160 | 0 | 20 | **PASS** |

| Invariant | Outcome | Source Anchor | Able-to-fail Mutant |
| --- | --- | --- | --- |
| `StrictPrecedence` (`CLI > Env > Config > Default` rank & value) | sync | `src/core/merge.k:13-19,80-122` | `MergePrecedence.tla:105` `'SRC_CLI' -> 'SRC_ENV'` (`VIOLATION`) |
| `ActiveSemantics` (switch `active` iff `present /\ val="true"`) | sync | `src/core/merge.k:87-119` | `MergePrecedence.tla:117` `'rval[f] = "true"' -> 'TRUE'` (`VIOLATION`) |
| `ConflictSoundness` (no execute when conflicting flags are both `active`) | sync | `src/core/merge.k:135-144` | `MergePrecedence.tla:134` `'~HasConflict' -> 'TRUE'` (`VIOLATION`) |
| `RequireSoundness` (no execute missing required or active dependency) | sync | `src/core/merge.k:131-155` | `MergePrecedence.tla:135` `'~MissingDep' -> 'TRUE'` (`VIOLATION`) |
| `NoSensitiveLeak` (sensitive values never emitted plaintext on any channel) | sync | `src/core/merge.k:205-217`, `src/core/help.k:225-234`, `src/derive/bind.k:184-189` | `MergePrecedence.tla:152` `'f \notin SensFlags' -> 'TRUE'` (`VIOLATION`) |

## 2. CBMC 6.11.0 Bounded Model Checking ([bmc-rules.md](bmc-rules.md))

Frozen rules SHA-256: `f6174717a48d8c3b95093bc54b9a10038c832e21df89e456cef9ec77d998bdf6` (`FROZEN`, headless freeze).
[bmc/extract.py](../bmc/extract.py) compiles `tests/e2e_all.k` with `k -O0 --no-bce` and extracts the unmodified C bodies with all K slice bounds (`K_IDX`) and checked arithmetic traps mapped to `__CPROVER_assert(0, ...)`.

| Harness | Verdict | Bound & Reason | Covers | Mutant Proof |
| --- | --- | --- | --- | --- |
| `strict_parse_i64` ([parse_int_bmc.c](../bmc/parse_int_bmc.c)) | **VERIFIED** | `n <= 21` (20B = `INT64_MIN` + 1 overflow digit; unwind limit 22) | 6/6 | `strict_parse_i64.h:75` `'9223372036854775808ULL' -> '9223372036854775807ULL'` **CAUGHT** on R1 |
| `close_spelling` ([spelling_bmc.c](../bmc/spelling_bmc.c)) | **VERIFIED** | `al, bl <= 6` (covers all structural edit branches; unwind limit 8) | 7/7 | `close_spelling.h:151` `'if (sub_ok_g)' -> 'if (0)'` **CAUGHT** on R2 |
| `utf8_display_width` ([utf8_width_bmc.c](../bmc/utf8_width_bmc.c)) | **VERIFIED** | `n <= 8` (covers ASCII, ctrl, 2B, 3B CJK/non-CJK, 4B emoji, truncated tails; unwind limit 9) | 8/8 | `utf8_width.h:113` `'k_add_i64(w_g, 2,' -> 'k_add_i64(w_g, 1,'` **CAUGHT** on R3 |

## Scope & Limits

- Inputs beyond the stated CBMC bounds (`n > 21` for `strict_parse_i64`, `len > 6` for `close_spelling`, `n > 8` for `utf8_display_width`).
- K compiler codegen correctness beyond the 3 extracted C functions, OS kernel stdio/termios internals, and libc `parse_flt` for `f64`.
- TLA+ checks finite flag sets (3 and 4 flags) and abstracts raw text strings into layer presence + switch booleans.
