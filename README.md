# kcli

100% Pure-K declarative compile-time CLI framework — zero custom C/FFI, zero external dependencies.

## Highlights

- **Compile-time declarative derive**: Define options and subcommands once using orthogonal K decorators (`@Command`, `@Flag`, `@Short`, `@Env`, `@ConfigKey`, `@Choices`, `@Required`, `@Repeatable`, `@Count`, `@Sensitive`, `@Global`, `@Positional`, `@Variadic`, `@Conflicts`, `@Requires`, `@AllowDash`). Types (`bool`, `i64`, `i32`, `f64`, `u8[..N]`, `u8[>..]`) and defaults are inferred directly from your `struct` / `root struct` via `fields<T>` and function overloading.
- **Four-layer configuration precedence**: `CLI > Env > Config > Default` with per-flag source tracking (`resolved_source`, `format_sources_report`).
- **Human & machine parity**: Injectable `Context` (`ctx_init_stdio` / `ctx_init_memory`) handles `is_tty`, `tty_cols`, `NO_COLOR`, `CLICOLOR_FORCE`, `TERM=dumb`, signal cancellation (`EXIT_CANCELED = 130`), and zero-subprocess unit testing.
- **Safety by default**: `@Sensitive` flags are redacted (`<redacted>`) in help defaults, overflow diagnostics, and source reports.
- **Built-in help & shell completions**: Adaptive column-wrapped help (TTY ANSI color vs plain pipe) and dynamic `bash` / `zsh` / `fish` completion scripts (`completion <shell>` + `__complete`).
- **Optional lightweight UI**: `style`, UTF-8 display-width aligned `Table`, TTY/pipe-aware `ProgressBar`, and `prompt` (`ask`, `ask_secret`, `confirm`).

## Quick Start

```sh
k test
python3 tests/e2e_verify.py
python3 verification/verify.py
```

## Layout

- `kcli.k` — Public facade
- `src/context.k` — Injectable OS / memory I/O, env, TTY/color, cancellation
- `src/core/` — `schema.k`, `parse.k`, `merge.k`, `help.k`, `completion.k`
- `src/derive/` — `decorators.k`, `bind.k`
- `src/ui/` — `style.k`, `table.k`, `progress.k`, `prompt.k`
- `examples/` — `quickstart.k`, `multi_cmd.k`
- `tests/` — Unit tests (`k test`) + real-binary E2E & 100% LLVM source coverage (`e2e_verify.py`)
- `specs/tla/`, `bmc/`, `verification/` — TLA+ (TLC) & CBMC 6.11.0 formal verification suite
