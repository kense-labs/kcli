// Orthogonal compile-time decorators for kcli structs and fields.
namespace kcli;

import std;

// Struct-level decorators (command metadata).
decorator Command(path: const u8[:], summary: const u8[:]) on struct;
decorator Alias(name: const u8[:]) on struct;
decorator Examples(text: const u8[:]) on struct;
decorator Passthrough(after: i64) on struct;
decorator Hidden() on struct;

// Field-level decorators (flag / positional metadata).
decorator Flag(name: const u8[:], summary: const u8[:]) on field;
decorator Short(ch: u8) on field;
decorator ValueName(label: const u8[:]) on field;
decorator Env(var_name: const u8[:]) on field;
decorator ConfigKey(key: const u8[:]) on field;
decorator Choices(pipe_list: const u8[:]) on field;
decorator Required() on field;
decorator Repeatable() on field;
decorator Count() on field;
decorator Sensitive() on field;
decorator Global() on field;
decorator AllowDash() on field;
decorator Conflicts(other_flag: const u8[:]) on field;
decorator Requires(other_flag: const u8[:]) on field;
decorator Positional(label: const u8[:], summary: const u8[:]) on field;
decorator Variadic() on field;
