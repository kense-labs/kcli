# Frozen BMC Rules for kcli

Base commit: `4f49175349fc5ce0fdb1eb87a529e5d0224ac8c0`
Approval status: not approved by a human (headless verification freeze)

## Target 1: `kcli::strict_parse_i64` (`src/core/schema.k:155-186`)
- **Rule R1 (strict decimal 64-bit parsing & no trap)**:
  - For every symbolic byte slice `s` of length `0..21` (21 bytes covers `INT64_MIN` `-9223372036854775808` at 20 bytes plus one extra overflow digit):
    1. No K slice bounds trap (`k_idxfail`), no arithmetic overflow trap (`k_add_i64`/`k_neg_i64`/`k_div_u64`), and no unreachable trap (`K_UNREACHABLE`).
    2. Return value and parsed output `*out` exactly equal an independent arbitrary-range decimal parser oracle: accepted iff `s` matches `^[+-]?[0-9]+$` and its mathematical integer value lies in `[-2^63, 2^63 - 1]`, with `*out` equal to that exact value when accepted.
  - Assertion code:
    - Built-in K runtime trap checks (`K_IDX`, checked arithmetic, `K_UNREACHABLE`)
    - `__CPROVER_assert((actual_ok != 0) == expect_ok && (!expect_ok || actual_val == expect_val), "R1: exact strict_parse_i64 oracle")`

## Target 2: `kcli::close_spelling` (`src/core/schema.k:234-274`)
- **Rule R2 (exact Damerau-Levenshtein distance == 1 & no trap)**:
  - For every pair of symbolic byte slices `(a, b)` of lengths `0..6` (6 bytes covers every structural branch: `len < 2`, `|len(a)-len(b)| > 1`, equal strings, prefix + insert, prefix + delete, prefix + single substitution, prefix + adjacent transposition, and trailing mismatch after edit):
    1. No K slice bounds trap (`k_idxfail`), no arithmetic trap (`k_add_i64`/`k_sub_i64`), and no unreachable trap (`K_UNREACHABLE`).
    2. Return value exactly equals an independent brute-force oracle checking `len(a) >= 2 && len(b) >= 2 && a != b` and existence of a single insertion, deletion, substitution, or adjacent transposition transforming `a` into `b`.
  - Assertion code:
    - Built-in K runtime trap checks (`K_IDX`, checked arithmetic, `K_UNREACHABLE`)
    - `__CPROVER_assert((actual != 0) == expected, "R2: exact close_spelling oracle")`

## Target 3: `kcli::utf8_display_width` (`src/ui/table.k:7-39`)
- **Rule R3 (UTF-8 display width bounds, memory safety & oracle equivalence)**:
  - For every symbolic byte slice `s` of length `0..8` (8 bytes covers ASCII, control bytes, 2-byte UTF-8, 3-byte non-CJK, 3-byte CJK wide, 4-byte emoji, mixed multi-character sequences, and truncated/malformed sequences at slice end):
    1. No K slice bounds trap (`k_idxfail`), no signed arithmetic trap (`k_add_i64`), guaranteed loop termination (`--unwind 9`).
    2. Return value satisfies `0 <= actual <= 2 * len` and exactly equals an independent UTF-8 display-width oracle.
  - Assertion code:
    - Built-in K runtime trap checks (`K_IDX`, checked arithmetic, `K_UNREACHABLE`)
    - `__CPROVER_assert(actual >= 0 && actual <= (int64_t)(2 * n) && actual == expected, "R3: exact utf8_display_width oracle and bounds")`
