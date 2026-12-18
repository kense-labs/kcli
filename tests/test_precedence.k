// Unit tests for 4-layer precedence (CLI > Env > Config > Default), source tracking, conflicts, requires, and sensitive redaction.
import std;
import kcli from "..";

fn build_prec_app(app: kcli::AppSpec&) {
    kcli::app_init(app, "prec", "1.0.0", "Precedence test app");

    // 0: --port (env APP_PORT, config server.port, default 8080)
    var f0 = kcli::FlagSpec { command: 0, kind: kcli::KIND_INTEGER, has_default: true, .. };
    f0.name = "port";
    f0.env_var = "APP_PORT";
    f0.config_key = "server.port";
    f0.default_value = "8080";
    let _ = kcli::app_add_flag(app, f0);

    // 1: --token (required, sensitive, env APP_TOKEN)
    var f1 = kcli::FlagSpec { command: 0, kind: kcli::KIND_TEXT, required: true, sensitive: true, .. };
    f1.name = "token";
    f1.env_var = "APP_TOKEN";
    let _ = kcli::app_add_flag(app, f1);

    // 2: --tls (requires cert, conflicts with insecure)
    var f2 = kcli::FlagSpec { command: 0, kind: kcli::KIND_SWITCH, has_default: true, .. };
    f2.name = "tls";
    f2.default_value = "false";
    f2.requires_flag = "cert";
    f2.conflicts_with = "insecure";
    let _ = kcli::app_add_flag(app, f2);

    // 3: --cert
    var f3 = kcli::FlagSpec { command: 0, kind: kcli::KIND_TEXT, .. };
    f3.name = "cert";
    let _ = kcli::app_add_flag(app, f3);

    // 4: --insecure (conflicts with tls)
    var f4 = kcli::FlagSpec { command: 0, kind: kcli::KIND_SWITCH, has_default: true, .. };
    f4.name = "insecure";
    f4.default_value = "false";
    f4.conflicts_with = "tls";
    let _ = kcli::app_add_flag(app, f4);
}

fn test_four_layer_precedence_and_sources() {
    var app = kcli::AppSpec { .. };
    build_prec_app(app);

    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);

    var cfg: kcli::ConfigEntry[2] = [kcli::ConfigEntry { .. }; 2];
    cfg[0].key = "server.port"; cfg[0].val = "7070";
    cfg[1].key = "token";       cfg[1].val = "cfg-secret-999";

    var inv = kcli::Invocation { .. };
    let empty_argv: (const u8[:])[0]     = [];
    let empty_cfg:  kcli::ConfigEntry[0] = [];

    // 1. Default only (supply token via CLI so required passes)
    let a_tok: (const u8[:])[2] = ["--token", "cli-secret-111"];
    assert(kcli::parse_argv(app, a_tok[..], inv));
    assert(kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(kcli::resolved_source(inv, 0) == kcli::SRC_DEFAULT);
    assert(kcli::resolved_text(inv, 0) == "8080");
    assert(!kcli::resolved_present(inv, 0));
    assert(kcli::source_name(kcli::resolved_source(inv, 0)) == "default");

    // 2. Config overrides Default (and satisfies required token!)
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(kcli::resolve_and_check(app, ctx, cfg[..], inv));
    assert(kcli::resolved_source(inv, 0) == kcli::SRC_CONFIG);
    assert(kcli::resolved_text(inv, 0) == "7070");
    assert(kcli::resolved_source(inv, 1) == kcli::SRC_CONFIG);
    assert(kcli::resolved_text(inv, 1) == "cfg-secret-999");

    // 3. Env overrides Config & Default
    kcli::ctx_set_env(ctx, "APP_PORT", "6060");
    kcli::ctx_set_env(ctx, "APP_TOKEN", "env-secret-222");
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(kcli::resolve_and_check(app, ctx, cfg[..], inv));
    assert(kcli::resolved_source(inv, 0) == kcli::SRC_ENV);
    assert(kcli::resolved_text(inv, 0) == "6060");
    assert(kcli::resolved_source(inv, 1) == kcli::SRC_ENV);
    assert(kcli::resolved_text(inv, 1) == "env-secret-222");

    // 4. CLI overrides Env, Config, and Default
    let a_cli: (const u8[:])[4] = ["--port", "5050", "--token", "cli-top-secret"];
    assert(kcli::parse_argv(app, a_cli[..], inv));
    assert(kcli::resolve_and_check(app, ctx, cfg[..], inv));
    assert(kcli::resolved_source(inv, 0) == kcli::SRC_CLI);
    assert(kcli::resolved_text(inv, 0) == "5050");
    assert(kcli::resolved_source(inv, 1) == kcli::SRC_CLI);

    // 5. Sources diagnostic report redacts @Sensitive and never leaks secret plaintext!
    var report: u8[>..] = [];
    kcli::format_sources_report(app, inv, report);
    assert(find(report[..], "--port=5050 [cli]") >= 0);
    assert(find(report[..], "--token=<redacted> [cli]") >= 0);
    assert(find(report[..], "cli-top-secret") < 0);
}

fn test_constraints_and_layer_errors() {
    var app = kcli::AppSpec { .. };
    build_prec_app(app);
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    var inv = kcli::Invocation { .. };
    let empty_cfg:  kcli::ConfigEntry[0] = [];
    let empty_argv: (const u8[:])[0]     = [];

    // Missing required option
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(!kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(inv.code[..] == "missing_required");

    // Requires dependency missing (--tls without --cert)
    let a_req: (const u8[:])[3] = ["--token", "t", "--tls"];
    assert(kcli::parse_argv(app, a_req[..], inv));
    assert(!kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(inv.code[..] == "missing_dependency");

    // Requires satisfied (--tls with --cert)
    let a_ok: (const u8[:])[5] = ["--token", "t", "--tls", "--cert", "a.pem"];
    assert(kcli::parse_argv(app, a_ok[..], inv));
    assert(kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));

    // Conflicts (--tls + --insecure)
    let a_conf: (const u8[:])[6] = ["--token", "t", "--tls", "--cert", "a.pem", "--insecure"];
    assert(kcli::parse_argv(app, a_conf[..], inv));
    assert(!kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(inv.code[..] == "conflicting_options");

    // 4. --tls=false --insecure succeeds (disabled switch does NOT trigger conflict or require!)
    let a_false: (const u8[:])[4] = ["--token", "t", "--tls=false", "--insecure"];
    assert(kcli::parse_argv(app, a_false[..], inv));
    assert(kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(kcli::resolved_present(inv, 2) && !kcli::resolved_active(inv, 2));
    assert(kcli::resolved_present(inv, 4) && kcli::resolved_active(inv, 4));

    // Empty Config value is symmetric with empty Env (ignored -> falls back to Default)
    var empty_val_cfg: kcli::ConfigEntry[2] = [
        kcli::ConfigEntry { key: "server.port", val: "" },
        kcli::ConfigEntry { key: "token", val: "ok-tok" },
    ];
    kcli::ctx_init_memory(ctx, false, 80);
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(kcli::resolve_and_check(app, ctx, empty_val_cfg[..], inv));
    assert(kcli::resolved_source(inv, 0) == kcli::SRC_DEFAULT && kcli::resolved_text(inv, 0) == "8080");

    // Invalid Env value
    kcli::ctx_set_env(ctx, "APP_PORT", "not-a-num");
    kcli::ctx_set_env(ctx, "APP_TOKEN", "ok-tok");
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(!kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    assert(inv.code[..] == "invalid_env_value");

    // Invalid Config value (clear bad env)
    kcli::ctx_init_memory(ctx, false, 80);
    var bad_cfg: kcli::ConfigEntry[2] = [kcli::ConfigEntry { .. }; 2];
    bad_cfg[0].key = "server.port"; bad_cfg[0].val = "bad-cfg-int";
    bad_cfg[1].key = "token";       bad_cfg[1].val = "ok-tok";
    assert(kcli::parse_argv(app, empty_argv[..], inv));
    assert(!kcli::resolve_and_check(app, ctx, bad_cfg[..], inv));
    assert(inv.code[..] == "invalid_config_value");
}
