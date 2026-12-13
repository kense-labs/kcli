# kcli Design & Phase 0 Compiler Probe Notes

## Phase 0 Probe Findings (`k v0.4.1`)

Verified via `tests/test_probe.k` (`k test`):

1. **Single namespace per file**: K enforces one `namespace` declaration per `.k` file.
2. **Orthogonal decorators on `struct` and `field`**:
   - `decorator Command(path: const u8[:], summary: const u8[:]) on struct;`
   - `decorator Flag(name: const u8[:], help: const u8[:]) on field;`
   - Multiple decorators stack cleanly on the same struct or field (`@Flag`, `@Short`, `@Env`, `@Sensitive`, etc.).
3. **Compile-time typed field dispatch via overloading + generic fallback**:
   - K does not support type-parameter array bounds like `u8[..N]` in function headers (`N` is treated as a type parameter, not a constant).
   - Instead, concrete overloads (`bool&`, `i64&`, `i32&`, `f64&`, `u8[>..]&`) take precedence over a generic fallback `fn bind_val<Buf>(dst: Buf&, raw: const u8[:]) -> bool` which inspects `dst.cap` directly for any fixed-capacity `u8[..N]`.
4. **Compile-time struct command discovery & dispatch**:
   - `const for <N, T, M> in decorated<kcli::Command, namespace ...>` exposes the concrete command struct type `T` directly (both ordinary `struct` and `root struct`), allowing `var inst = T { .. }`, field binding via `fields<T>`, and compile-time overload resolution on `execute(inst, ctx)`.
5. **Owned string pool for lifetime-free layered merging**:
   - Parsed values from `argv`, `env`, `config`, and `default` are stored in a flat `u8[>..]` byte pool with `(off, len)` spans, eliminating slice-lifetime coupling while supporting arbitrary-length `u8[>..]` fields as well as fixed `u8[..N]` fields.
