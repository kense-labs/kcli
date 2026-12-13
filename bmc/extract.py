"""Extract unmodified K-compiled C functions (strict_parse_i64, close_spelling, utf8_display_width) for CBMC."""
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BMC_DIR = ROOT / ".bmc"
BMC_DIR.mkdir(exist_ok=True)

probe_c = BMC_DIR / "probe.c"
subprocess.run(
    ["k", "-o", str(probe_c), "--standalone", "-O0", "--no-bce", "tests/e2e_all.k"],
    cwd=ROOT,
    check=True,
)
code = probe_c.read_text()


def unique(pattern):
    matches = list(re.finditer(pattern, code, re.M))
    if len({m[0] for m in matches}) != 1:
        raise SystemExit(f"Expected unique match for {pattern}, found {len(matches)}")
    return matches[0]


parse_fn = unique(r"^static uint8_t (kcli_strict_parse_i64_\w+)\([^;\n]+\) \{\n(?:[^\n]*\n)*?^\}")
spell_fn = unique(r"^static uint8_t (kcli_close_spelling_\w+)\([^;\n]+\) \{\n(?:[^\n]*\n)*?^\}")
utf8_fn = unique(r"^static k_i64 (kcli_utf8_display_width_\w+)\([^;\n]+\) \{\n(?:[^\n]*\n)*?^\}")

if parse_fn[0].count("K_IDX(") < 3:
    raise SystemExit("Expected checked slice reads in strict_parse_i64")
if spell_fn[0].count("K_IDX(") < 8:
    raise SystemExit("Expected checked slice reads in close_spelling")
if utf8_fn[0].count("K_IDX(") < 3:
    raise SystemExit("Expected checked slice reads in utf8_display_width")

idx_macro = unique(r"^#define K_IDX\(i, n, f, l\) \\\n.*\\\n.*")[0]

# Collect any k_fileN constants referenced inside the extracted functions.
file_syms = sorted(set(re.findall(r"\bk_file\d+\b", parse_fn[0] + spell_fn[0] + utf8_fn[0])))
file_decls = "\n".join(f'static const char *{sym} = "kcli_src";' for sym in file_syms)

common_prelude = f"""\
#include <stdint.h>
#include <stdlib.h>
#include <stdbool.h>

#define K_ALIGN1
#define K_LIKELY(x) (x)
#define k_idxfail(i,n,f,l) __CPROVER_assert(0, "K slice bound")
#define K_UNREACHABLE(f,l) __CPROVER_assert(0, "K unreachable")

typedef int64_t k_i64;
typedef uint64_t k_u64;
typedef uint32_t k_u32;
typedef struct {{ uint8_t *data; int64_t len; }} sl_u8;
typedef int64_t *r_i64;
{file_decls}

static inline int64_t k_add_i64(int64_t a, int64_t b, const char *f, int l) {{
    (void)f; (void)l;
    __int128 r = (__int128)a + (__int128)b;
    __CPROVER_assert(r >= (-9223372036854775807LL - 1) && r <= 9223372036854775807LL, "K i64 add overflow");
    return (int64_t)r;
}}
static inline int64_t k_sub_i64(int64_t a, int64_t b, const char *f, int l) {{
    (void)f; (void)l;
    __int128 r = (__int128)a - (__int128)b;
    __CPROVER_assert(r >= (-9223372036854775807LL - 1) && r <= 9223372036854775807LL, "K i64 sub overflow");
    return (int64_t)r;
}}
static inline int64_t k_neg_i64(int64_t a, const char *f, int l) {{
    (void)f; (void)l;
    __CPROVER_assert(a != (-9223372036854775807LL - 1), "K i64 neg overflow");
    return -a;
}}
static inline uint8_t k_sub_u8(uint8_t a, uint8_t b) {{ return (uint8_t)(a - b); }}
#define k_sub_u64(a, b) ((uint64_t)(a) - (uint64_t)(b))
#define k_add_u64(a, b) ((uint64_t)(a) + (uint64_t)(b))
#define k_mul_u64(a, b) ((uint64_t)(a) * (uint64_t)(b))
#define k_div_u64(a, b, f, l) (__CPROVER_assert((uint64_t)(b) != 0, "K u64 div by zero"), (uint64_t)(a) / (uint64_t)(b))
#define k_shl_u32(a, b) ((uint32_t)(a) << (uint32_t)(b))
""" + idx_macro + "\n"

(BMC_DIR / "strict_parse_i64.h").write_text(
    common_prelude + "\n" + parse_fn[0] + "\n#define kcli_parse_target " + parse_fn[1] + "\n"
)
(BMC_DIR / "close_spelling.h").write_text(
    common_prelude + "\n" + spell_fn[0] + "\n#define kcli_spell_target " + spell_fn[1] + "\n"
)
(BMC_DIR / "utf8_width.h").write_text(
    common_prelude + "\n" + utf8_fn[0] + "\n#define kcli_utf8_target " + utf8_fn[1] + "\n"
)
print("Extracted:", parse_fn[1], spell_fn[1], utf8_fn[1])
