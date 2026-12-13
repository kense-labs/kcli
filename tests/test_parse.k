// Comprehensive unit tests for core schema validation, strict parsers, spelling hints, and argv parsing.
import std;
import kcli from "..";

fn build_demo_app(app: kcli::AppSpec&) {
    kcli::app_init(app, "demo", "1.2.3", "Demo application");
    app.commands[0].require_subcommand = true;
    app.allow_dash_positionals = true;

    // 1: release (group)
    var c1 = kcli::CommandSpec { parent: 0, require_subcommand: true, .. };
    c1.name = "release";
    c1.alias = "r";
    c1.summary = "Manage releases";
    let _ = kcli::app_add_command(app, c1);

    // 2: release check
    var c2 = kcli::CommandSpec { parent: 1, min_args: 1, max_args: 1, .. };
    c2.name = "check";
    c2.alias = "c";
    c2.summary = "Check a release";
    c2.arguments = "<NAME>";
    let _ = kcli::app_add_command(app, c2);

    // 3: exec (passthrough after 1)
    var c3 = kcli::CommandSpec { parent: 0, min_args: 1, max_args: -1, passthrough: true, passthrough_after: 1, .. };
    c3.name = "exec";
    c3.summary = "Execute command";
    let _ = kcli::app_add_command(app, c3);

    // 4: forward (passthrough_after 2, option_scope 3)
    var c4 = kcli::CommandSpec { parent: 0, min_args: 1, max_args: -1, passthrough: true, passthrough_after: 2, option_scope: 3, .. };
    c4.name = "forward";
    c4.summary = "Forward with options before 2nd positional";
    let _ = kcli::app_add_command(app, c4);

    // Flags
    // 0: --format (global choice)
    var f0 = kcli::FlagSpec { command: 0, short: 'f', kind: kcli::KIND_CHOICE, inherit: true, has_default: true, .. };
    f0.name = "format";
    f0.choices = "text|json";
    f0.default_value = "text";
    let _ = kcli::app_add_flag(app, f0);

    // 1: --verbose (global repeatable switch)
    var f1 = kcli::FlagSpec { command: 0, short: 'v', kind: kcli::KIND_SWITCH, repeatable: true, inherit: true, .. };
    f1.name = "verbose";
    let _ = kcli::app_add_flag(app, f1);

    // 2: --port (integer on release check)
    var f2 = kcli::FlagSpec { command: 2, short: 'p', kind: kcli::KIND_INTEGER, .. };
    f2.name = "port";
    let _ = kcli::app_add_flag(app, f2);

    // 3: --ratio (float on release check)
    var f3 = kcli::FlagSpec { command: 2, short: 'x', kind: kcli::KIND_FLOAT, .. };
    f3.name = "ratio";
    let _ = kcli::app_add_flag(app, f3);

    // 4: --local (non-inherited flag on release group)
    var f4 = kcli::FlagSpec { command: 1, kind: kcli::KIND_SWITCH, inherit: false, .. };
    f4.name = "local";
    let _ = kcli::app_add_flag(app, f4);

    // 5: --prefix (allow_dash_value on exec, shared by forward via option_scope)
    var f5 = kcli::FlagSpec { command: 3, kind: kcli::KIND_TEXT, allow_dash_value: true, .. };
    f5.name = "prefix";
    let _ = kcli::app_add_flag(app, f5);
}

fn test_strict_parsers_and_spelling() {
    var n: i64 = 0;
    assert(kcli::strict_parse_i64("0", n) && n == 0);
    assert(kcli::strict_parse_i64("+42", n) && n == 42);
    assert(kcli::strict_parse_i64("-42", n) && n == -42);
    assert(kcli::strict_parse_i64("9223372036854775807", n) && n == 9223372036854775807);
    assert(kcli::strict_parse_i64("-9223372036854775808", n) && n == (-9223372036854775807) - 1);
    assert(!kcli::strict_parse_i64("9223372036854775808", n));
    assert(!kcli::strict_parse_i64("-9223372036854775809", n));
    assert(!kcli::strict_parse_i64("", n));
    assert(!kcli::strict_parse_i64("-", n));
    assert(!kcli::strict_parse_i64("12a", n));

    var f: f64 = 0.0;
    assert(kcli::strict_parse_f64("3.14", f) && f > 3.13 && f < 3.15);
    assert(kcli::strict_parse_f64("-0.5", f) && f < -0.49 && f > -0.51);
    assert(!kcli::strict_parse_f64("", f));
    assert(!kcli::strict_parse_f64(" 1.0", f));
    assert(!kcli::strict_parse_f64("nan", f));
    assert(!kcli::strict_parse_f64("inf", f));

    var b = false;
    assert(kcli::strict_parse_bool("true", b) && b);
    assert(kcli::strict_parse_bool("1", b) && b);
    assert(kcli::strict_parse_bool("false", b) && !b);
    assert(kcli::strict_parse_bool("0", b) && !b);
    assert(!kcli::strict_parse_bool("maybe", b));

    // close_spelling: insert, delete, substitute, adjacent transpose, reject equal / far / len<2
    assert(kcli::close_spelling("prt", "port"));
    assert(kcli::close_spelling("ports", "port"));
    assert(kcli::close_spelling("pirt", "port"));
    assert(kcli::close_spelling("prot", "port"));
    assert(!kcli::close_spelling("port", "port"));
    assert(!kcli::close_spelling("p", "po"));
    assert(!kcli::close_spelling("po", "port"));
    assert(!kcli::close_spelling("abcd", "wxyz"));
    assert(!kcli::close_spelling("abcd", "badx"));
}

fn test_schema_validation_errors() {
    var err: u8[>..] = [];
    var empty = kcli::AppSpec { .. };
    assert(!kcli::validate_app(empty, err));

    var a = kcli::AppSpec { .. };
    kcli::app_init(a, "1bad");
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c = kcli::CommandSpec { parent: 5, .. };
    c.name = "sub";
    let _ = kcli::app_add_command(a, c);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c2 = kcli::CommandSpec { parent: 0, min_args: 3, max_args: 1, .. };
    c2.name = "sub";
    let _ = kcli::app_add_command(a, c2);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c3 = kcli::CommandSpec { parent: 0, passthrough: true, passthrough_after: 0, .. };
    c3.name = "sub";
    let _ = kcli::app_add_command(a, c3);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c4 = kcli::CommandSpec { parent: 0, option_scope: 0, .. };
    c4.name = "sub";
    let _ = kcli::app_add_command(a, c4);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c5 = kcli::CommandSpec { parent: 0, .. };
    c5.name = "help"; // reserved top-level
    let _ = kcli::app_add_command(a, c5);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var c6a = kcli::CommandSpec { parent: 0, .. }; c6a.name = "run"; c6a.alias = "r";
    var c6b = kcli::CommandSpec { parent: 0, .. }; c6b.name = "r";
    let _ = kcli::app_add_command(a, c6a);
    let _ = kcli::app_add_command(a, c6b);
    assert(!kcli::validate_app(a, err));

    // Invalid flags: reserved name, reserved short, choice without choices, invalid default, duplicate
    kcli::app_init(a, "ok");
    var f_bad = kcli::FlagSpec { command: 0, .. }; f_bad.name = "help";
    let _ = kcli::app_add_flag(a, f_bad);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var f_sh = kcli::FlagSpec { command: 0, short: 'h', .. }; f_sh.name = "host";
    let _ = kcli::app_add_flag(a, f_sh);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var f_ch = kcli::FlagSpec { command: 0, kind: kcli::KIND_CHOICE, .. }; f_ch.name = "mode";
    let _ = kcli::app_add_flag(a, f_ch);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var f_def = kcli::FlagSpec { command: 0, kind: kcli::KIND_INTEGER, has_default: true, .. };
    f_def.name = "port"; f_def.default_value = "nope";
    let _ = kcli::app_add_flag(a, f_def);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var f_d1 = kcli::FlagSpec { command: 0, short: 'p', .. }; f_d1.name = "port";
    var f_d2 = kcli::FlagSpec { command: 0, short: 'p', .. }; f_d2.name = "path";
    // Invalid conflicts_with / requires_flag / positional ordering caught by validate_app
    kcli::app_init(a, "ok");
    var fc1 = kcli::FlagSpec { command: 0, .. }; fc1.name = "tls"; fc1.conflicts_with = "nonexistent";
    let _ = kcli::app_add_flag(a, fc1);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var fr1 = kcli::FlagSpec { command: 0, .. }; fr1.name = "tls"; fr1.requires_flag = "tls"; // self-require
    let _ = kcli::app_add_flag(a, fr1);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var po1 = kcli::PositionalSpec { command: 0, required: false, .. }; po1.name = "OPT";
    var po2 = kcli::PositionalSpec { command: 0, required: true, .. };  po2.name = "REQ";
    let _ = kcli::app_add_positional(a, po1);
    let _ = kcli::app_add_positional(a, po2);
    assert(!kcli::validate_app(a, err));

    kcli::app_init(a, "ok");
    var pv1 = kcli::PositionalSpec { command: 0, required: true, variadic: true, .. }; pv1.name = "VAR";
    var pv2 = kcli::PositionalSpec { command: 0, required: false, .. };                pv2.name = "AFTER";
    let _ = kcli::app_add_positional(a, pv1);
    let _ = kcli::app_add_positional(a, pv2);
    assert(!kcli::validate_app(a, err));
}

fn test_argv_parsing_full_matrix() {
    var app = kcli::AppSpec { .. };
    build_demo_app(app);
    var inv = kcli::Invocation { .. };

    // Nested alias + short cluster + attached long + negative int + negative float + positional
    let argv1: (const u8[:])[7] = ["--format=json", "-vvv", "r", "c", "-p-42", "-x=-1.5", "my-app"];
    assert(kcli::parse_argv(app, argv1[..], inv));
    assert(inv.command == 2 && inv.action == kcli::ACTION_EXECUTE);
    assert(kcli::raw_occurrence_count(inv, 1) == 3);
    assert(kcli::positional_text(inv, 0) == "my-app");

    // Attached short integer (-p8080) & explicit --verbose=false
    let argv2: (const u8[:])[5] = ["release", "check", "-p8080", "--verbose=false", "app"];
    assert(kcli::parse_argv(app, argv2[..], inv));
    assert(inv.command == 2);

    // Passthrough after 1st positional: flags after first positional forwarded verbatim
    let argv3: (const u8[:])[5] = ["exec", "--prefix", "-dash", "cmd", "--unknown-flag"];
    assert(kcli::parse_argv(app, argv3[..], inv));
    assert(inv.command == 3 && inv.positionals.len == 2);
    assert(kcli::positional_text(inv, 0) == "cmd");
    assert(kcli::positional_text(inv, 1) == "--unknown-flag");

    // Forward: option_scope shares --prefix, passthrough_after=2 accepts option between arg1 and arg2
    let argv4: (const u8[:])[6] = ["forward", "svc", "--prefix", "-p", "sh", "-c"];
    assert(kcli::parse_argv(app, argv4[..], inv));
    assert(inv.command == 4 && inv.positionals.len == 3);
    assert(kcli::positional_text(inv, 2) == "-c");

    // Literal -- stops option parsing
    let argv5: (const u8[:])[4] = ["release", "check", "--", "--not-a-flag"];
    assert(kcli::parse_argv(app, argv5[..], inv));
    assert(kcli::positional_text(inv, 0) == "--not-a-flag");

    // Dash positional allowed when not matching short flag
    let argv6: (const u8[:])[3] = ["release", "check", "-zpos"];
    assert(kcli::parse_argv(app, argv6[..], inv));
    assert(kcli::positional_text(inv, 0) == "-zpos");

    // Spelling hints for unknown command & unknown option
    let bad_cmd: (const u8[:])[1] = ["relaese"];
    assert(!kcli::parse_argv(app, bad_cmd[..], inv));
    assert(inv.code[..] == "unknown_command" && find(inv.error[..], "Did you mean 'release'?") >= 0);

    let bad_opt: (const u8[:])[3] = ["release", "check", "--prot"];
    assert(!kcli::parse_argv(app, bad_opt[..], inv));
    assert(inv.code[..] == "unknown_option" && find(inv.error[..], "Did you mean '--port'?") >= 0);

    // Local parent option rejected when descending into child
    let bad_loc: (const u8[:])[4] = ["release", "--local", "check", "app"];
    assert(!kcli::parse_argv(app, bad_loc[..], inv));
    assert(inv.code[..] == "local_option");

    // Duplicate non-repeatable option
    let bad_dup: (const u8[:])[6] = ["release", "check", "--port", "1", "--port", "2"];
    assert(!kcli::parse_argv(app, bad_dup[..], inv));
    assert(inv.code[..] == "duplicate_option");

    // Missing value, invalid integer/float/choice/bool, unexpected positional, missing subcommand
    let bad_mv: (const u8[:])[3] = ["release", "check", "--port"];
    assert(!kcli::parse_argv(app, bad_mv[..], inv) && inv.code[..] == "missing_value");

    let bad_int: (const u8[:])[5] = ["release", "check", "--port", "abc", "app"];
    assert(!kcli::parse_argv(app, bad_int[..], inv) && inv.code[..] == "invalid_value");

    let bad_flt: (const u8[:])[5] = ["release", "check", "--ratio", "nan", "app"];
    assert(!kcli::parse_argv(app, bad_flt[..], inv) && inv.code[..] == "invalid_value");

    let bad_ch: (const u8[:])[4] = ["--format=yaml", "release", "check", "app"];
    assert(!kcli::parse_argv(app, bad_ch[..], inv) && inv.code[..] == "invalid_value" && find(inv.error[..], "text|json") >= 0);

    let bad_sw: (const u8[:])[4] = ["--verbose=maybe", "release", "check", "app"];
    assert(!kcli::parse_argv(app, bad_sw[..], inv) && inv.code[..] == "invalid_value");

    let bad_extra: (const u8[:])[4] = ["release", "check", "a", "b"];
    assert(!kcli::parse_argv(app, bad_extra[..], inv) && inv.code[..] == "unexpected_argument");

    let bad_miss_sub: (const u8[:])[1] = ["release"];
    assert(!kcli::parse_argv(app, bad_miss_sub[..], inv) && inv.code[..] == "missing_command");

    // Built-in actions: --help, -h, help release check, --version, completion bash
    let h1: (const u8[:])[3] = ["help", "release", "check"];
    assert(kcli::parse_argv(app, h1[..], inv) && inv.action == kcli::ACTION_HELP && inv.command == 2);

    let v1: (const u8[:])[1] = ["--version"];
    assert(kcli::parse_argv(app, v1[..], inv) && inv.action == kcli::ACTION_VERSION);

    let sh1: (const u8[:])[2] = ["completion", "zsh"];
    assert(kcli::parse_argv(app, sh1[..], inv) && inv.action == kcli::ACTION_COMPLETION);

    let bad_sh: (const u8[:])[2] = ["completion", "tcsh"];
    assert(!kcli::parse_argv(app, bad_sh[..], inv) && inv.code[..] == "unknown_shell");
}
