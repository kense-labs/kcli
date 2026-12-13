# Changelog

## [1.0.0] - 2026-12-13

### Added
- Frozen public contract `kcli::API_VERSION = 1`.
- Compile-time declarative derive decorators (`@Command`, `@Skip`, `@Flag`, `@FlagAlias`, `@Short`, `@ImplicitValue`, `@ValueName`, `@Env`, `@ConfigKey`, `@Choices`, `@Required`, `@Repeatable`, `@Count`, `@Sensitive`, `@Global`, `@AllowDash`, `@Conflicts`, `@Requires`, `@Deprecated`, `@Positional`, `@Variadic`) with zero-overhead `const for` + overloaded typed field binding (`bool`, `i64`, `i32`, `f64`, `u8[..N]`, `u8[>..]`, `i64[>..]`, `(u8[..63])[>..]`, `(u8[..255])[>..]`), colon subcommand names, and 2-arity options.
- Four-layer configuration precedence (`CLI > Env > Config > Default`) with distinct `present` vs `active` switch semantics, per-flag source tracking, and zero-dependency `config_parse_kv` loader.
- Adaptive column-wrapped Help renderer, `@Deprecated` stderr warnings, `@Sensitive` redaction across all diagnostic channels, and `bash` / `zsh` / `fish` shell completion + dynamic runtime provider hook (`complete_words_with`).
- Optional lightweight UI components (`style`, UTF-8 display-width aligned `Table`, `ProgressBar`, `prompt`).
- Cross-platform native build & 39/39 interactive PTY/ConPTY E2E verification across macOS (`macos-arm64`), Linux (`linux-arm64` & `linux-x64` via OrbStack), and Windows (`windows-x64` via Win32 ConPTY), plus 100.00% LLVM source line coverage (1,687/1,687).
- Formal verification suite: TLA+ TLC (5 invariants, 51M states, 5/5 mutants) and CBMC 6.11.0 (3 K-compiled targets, 21/21 covers, 3/3 mutants, 0 escape hatches).
