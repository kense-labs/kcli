// Unified E2E test harness covering all kcli modules (both in-memory and real OS stdio paths).
import std;
import os;
import kcli from "..";

struct E2eGlobal {
    @kcli::Flag("json", "JSON output")
    @kcli::Global
    json_out: bool = false,

    @kcli::Flag("verbose", "Verbosity counter")
    @kcli::Short('v')
    @kcli::Count
    @kcli::Global
    verbose: i64 = 0,
}

@kcli::Command("server start", "Start API server")
struct E2eServe {
    @kcli::Flag("host", "Bind host")
    @kcli::Short('H')
    @kcli::Env("E2E_HOST")
    @kcli::ValueName("ADDR")
    host: u8[..15] = "127.0.0.1",

    @kcli::Flag("port", "Listen port")
    @kcli::Short('p')
    @kcli::Env("E2E_PORT")
    @kcli::ConfigKey("srv.port")
    port: i64 = 8080,

    @kcli::Flag("workers", "Worker count")
    workers: i32 = 4,

    @kcli::Flag("rate", "Sample rate")
    rate: f64 = 0.5,

    @kcli::Flag("mode", "Run mode")
    @kcli::Choices("dev|prod")
    mode: u8[..15] = "dev",

    @kcli::Flag("token", "Auth token")
    @kcli::Env("E2E_TOKEN")
    @kcli::Sensitive
    token: u8[..15] = "",

    @kcli::Flag("tls", "Enable TLS")
    @kcli::Requires("cert")
    @kcli::Conflicts("plain")
    tls: bool = false,

    @kcli::Flag("cert", "TLS cert")
    cert: u8[..63] = "",

    @kcli::Flag("plain", "Plaintext mode")
    @kcli::Conflicts("tls")
    plain: bool = false,

    @kcli::Flag("filter", "Allow dash value")
    @kcli::AllowDash
    filter: u8[..31] = "",

    @kcli::Flag("tag", "Repeatable tag")
    @kcli::Repeatable
    tag: u8[..31] = "",

    @kcli::Positional("CONFIG", "Optional config path")
    config: u8[..31] = "app.kcl",
}

@kcli::Command("server stop", "Stop server")
struct E2eStop {
    @kcli::Flag("force", "Force stop")
    @kcli::Short('F')
    force: bool = false,

    @kcli::Flag("retries", "Retry counter")
    @kcli::Short('R')
    @kcli::Count
    retries: i32 = 0,

    @kcli::Positional("TARGET", "Target name")
    @kcli::Required
    target: u8[..15] = "",
}

@kcli::Command("note", "Dynamic note")
root struct E2eNote {
    @kcli::Flag("body", "Body text")
    body: u8[>..] = [],

    @kcli::Positional("ITEMS", "Variadic items")
    @kcli::Variadic
    items: u8[>..] = [],
}

fn test_all_context_and_ui_branches() {
    var ctx = kcli::Context { .. };
    // Small cols fallback (< 20 -> 80)
    kcli::ctx_init_memory(ctx, false, 10);
    assert(ctx.cols == 80 && !ctx.color_out && !ctx.color_err);
    assert(!kcli::ctx_cancelled(ctx));
    ctx.mock_canceled = true;
    assert(kcli::ctx_cancelled(ctx));
    ctx.mock_canceled = false;

    // Color env precedence: FORCE_COLOR, CLICOLOR_FORCE, NO_COLOR, TERM=dumb
    kcli::ctx_set_env(ctx, "FORCE_COLOR", "1");
    assert(ctx.color_out);
    kcli::ctx_init_memory(ctx, false, 80);
    kcli::ctx_set_env(ctx, "CLICOLOR_FORCE", "1");
    assert(ctx.color_out);
    kcli::ctx_set_env(ctx, "NO_COLOR", "1");
    assert(!ctx.color_out);
    kcli::ctx_init_memory(ctx, true, 80);
    assert(ctx.color_out);
    kcli::ctx_set_env(ctx, "TERM", "dumb");
    assert(!ctx.color_out);
    kcli::ctx_flush(ctx);

    // Style helpers (all colors on/off)
    var sb: u8[>..] = [];
    kcli::style_bold(sb, true, "b");
    kcli::style_dim(sb, true, "d");
    kcli::style_red(sb, true, "r");
    kcli::style_green(sb, true, "g");
    kcli::style_yellow(sb, true, "y");
    kcli::style_cyan(sb, true, "c");
    assert(find(sb[..], "\x1b[31mr\x1b[0m") >= 0);
    sb.clear();
    kcli::style_red(sb, false, "plain");
    assert(sb[..] == "plain");

    // UTF-8 display width (ASCII, ctrl, 2-byte, 3-byte non-CJK, 3-byte CJK, 4-byte emoji, invalid lead)
    assert(kcli::utf8_display_width("ab\x01") == 2);
    assert(kcli::utf8_display_width("\xC3\xA9") == 1);      // e-acute
    assert(kcli::utf8_display_width("\xE2\x80\x94") == 1);  // em-dash
    assert(kcli::utf8_display_width("中文") == 4);
    assert(kcli::utf8_display_width("\xF0\x9F\x9A\x80") == 2); // rocket
    assert(kcli::utf8_display_width("\xFF") == 0);          // invalid trailing byte

    // Table (empty, short row, colored, plain)
    var t0 = kcli::Table { .. };
    kcli::table_render(t0, ctx);
    let hdrs: (const u8[:])[2] = ["Name", "Status"];
    kcli::table_init(t0, hdrs[..]);
    let row1: (const u8[:])[2] = ["service-long", "ok"];
    let row2: (const u8[:])[1] = ["短"]; // shorter than ncols
    kcli::table_add_row(t0, row1[..]);
    kcli::table_add_row(t0, row2[..]);
    kcli::ctx_init_memory(ctx, true, 80);
    kcli::table_render(t0, ctx);
    assert(find(ctx.out_buf[..], "\x1b[1mName\x1b[0m") >= 0);

    // ProgressBar (clamp width <4 and >120, total<=0, TTY, pipe, quiet, backward/overflow/after-done)
    var pb_clamp = kcli::progress_new(0, "", 2);
    assert(pb_clamp.total == 1 && pb_clamp.width == 4);
    var pb_wide = kcli::progress_new(10, "work", 200);
    assert(pb_wide.width == 120);
    kcli::ctx_init_memory(ctx, false, 80);
    assert(kcli::progress_update(pb_wide, 5, ctx) && ctx.err_buf.len == 0);
    assert(!kcli::progress_update(pb_wide, 4, ctx));
    assert(!kcli::progress_update(pb_wide, 11, ctx));
    assert(kcli::progress_update(pb_wide, 10, ctx) && ctx.err_buf.len > 0);
    assert(!kcli::progress_update(pb_wide, 10, ctx));
    kcli::ctx_init_memory(ctx, true, 80);
    var pb_tty = kcli::progress_new(4, "dl", 4);
    assert(kcli::progress_update(pb_tty, 2, ctx) && find(ctx.err_buf[..], "\rdl [##--]") >= 0);
    ctx.quiet = true;
    assert(kcli::progress_update(pb_tty, 4, ctx));

    // Prompts (ask, fallback, overflow, EOF no fallback, secret TTY/pipe/empty, confirm yes/no/empty/bad/EOF)
    kcli::ctx_init_memory(ctx, true, 80);
    kcli::ctx_set_stdin(ctx, "bob\r\n\ntoolongvalue\nmysecret\n\nyes\nno\n\nbad\n");
    var ans: u8[>..] = [];
    assert(kcli::prompt_ask(ctx, "Name", "def", 8, ans) && ans[..] == "bob");
    assert(kcli::prompt_ask(ctx, "Name", "def", 8, ans) && ans[..] == "def");
    assert(!kcli::prompt_ask(ctx, "Name", "def", 4, ans)); // "toolongvalue" > 4
    assert(kcli::prompt_ask_secret(ctx, "Pass", 16, ans) && ans[..] == "mysecret");
    assert(!kcli::prompt_ask_secret(ctx, "Pass", 16, ans)); // empty line rejected
    var yn = false;
    assert(kcli::prompt_confirm(ctx, "Go", false, yn) && yn);
    assert(kcli::prompt_confirm(ctx, "Go", true, yn) && !yn);
    assert(kcli::prompt_confirm(ctx, "Go", true, yn) && yn);  // empty -> default_yes
    assert(!kcli::prompt_confirm(ctx, "Go", false, yn));      // "bad"
    assert(kcli::prompt_confirm(ctx, "Go", false, yn) && !yn); // EOF -> default
    assert(!kcli::prompt_ask(ctx, "", "", 8, ans));            // EOF with empty fallback -> false
    assert(kcli::prompt_ask(ctx, "", "fb", 8, ans) && ans[..] == "fb");
    assert(!kcli::prompt_ask(ctx, "", "toolongfb", 4, ans));
    assert(!kcli::prompt_ask_secret(ctx, "", 8, ans));         // EOF on secret -> false
}

fn test_all_schema_parse_merge_branches() {
    // source_name + pool_get bounds
    assert(kcli::source_name(kcli::SRC_CLI) == "cli");
    assert(kcli::source_name(kcli::SRC_ENV) == "env");
    assert(kcli::source_name(kcli::SRC_CONFIG) == "config");
    assert(kcli::source_name(kcli::SRC_DEFAULT) == "default");
    assert(kcli::source_name(kcli::SRC_NONE) == "none");
    assert(kcli::pool_get("abc", kcli::Span { off: -1, len: 1 }) == "");
    assert(kcli::pool_get("abc", kcli::Span { off: 0, len: 9 }) == "");
    assert(!kcli::choice_contains("", "a"));

    // close_spelling all branches
    assert(kcli::close_spelling("ab", "abc"));   // insert
    assert(kcli::close_spelling("abc", "ab"));   // delete
    assert(kcli::close_spelling("abc", "axc"));  // substitute
    assert(kcli::close_spelling("abcd", "abdc")); // transpose
    assert(!kcli::close_spelling("ab", "cd"));
    assert(!kcli::close_spelling("abc", "axd"));
    assert(!kcli::close_spelling("abcd", "abxe"));
    assert(!kcli::close_spelling("abc", "axby"));
    assert(!kcli::close_spelling("axby", "abc"));
    assert(!kcli::close_spelling("abcd", "badx"));
    assert(!kcli::close_spelling("a", "ab"));
    assert(!kcli::close_spelling("abc", "abc"));
    assert(!kcli::close_spelling("ab", "abcd"));

    // strict_parse_i64 / f64 / bool
    var n: i64 = 0;
    assert(kcli::strict_parse_i64("+9223372036854775807", n) && n == 9223372036854775807);
    assert(kcli::strict_parse_i64("-9223372036854775808", n) && n == (-9223372036854775807) - 1);
    assert(!kcli::strict_parse_i64("9223372036854775808", n));
    assert(!kcli::strict_parse_i64("", n));
    assert(!kcli::strict_parse_i64("+", n));
    assert(!kcli::strict_parse_i64("1x", n));
    var flt: f64 = 0.0;
    assert(kcli::strict_parse_f64("-1.25", flt) && flt < -1.2 && flt > -1.3);
    assert(!kcli::strict_parse_f64("", flt));
    assert(!kcli::strict_parse_f64(" 1", flt));
    assert(!kcli::strict_parse_f64("nan", flt));
    var bv = false;
    assert(kcli::strict_parse_bool("1", bv) && bv);
    assert(kcli::strict_parse_bool("0", bv) && !bv);
    assert(!kcli::strict_parse_bool("x", bv));

    // validate_app error paths
    var err: u8[>..] = [];
    var bad = kcli::AppSpec { .. };
    assert(!kcli::validate_app(bad, err));
    let tmp_f = kcli::FlagSpec { .. };
    assert(!kcli::flag_visible(bad, -1, tmp_f));
    assert(kcli::find_child_command(bad, 0, "") == -1);
    assert(kcli::find_flag_by_short(bad, 0, 0) == -1);

    kcli::app_init(bad, "9bad"); assert(!kcli::validate_app(bad, err));
    kcli::app_init(bad, "a!"); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc = kcli::CommandSpec { parent: 9, .. }; bc.name = "sub";
    let _ = kcli::app_add_command(bad, bc); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc2 = kcli::CommandSpec { parent: 0, min_args: 2, max_args: 1, .. }; bc2.name = "sub";
    let _ = kcli::app_add_command(bad, bc2); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc3 = kcli::CommandSpec { parent: 0, passthrough: true, passthrough_after: 0, .. }; bc3.name = "sub";
    let _ = kcli::app_add_command(bad, bc3); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc4 = kcli::CommandSpec { parent: 0, option_scope: 0, .. }; bc4.name = "sub";
    let _ = kcli::app_add_command(bad, bc4); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc5 = kcli::CommandSpec { parent: 0, .. }; bc5.name = "sub"; bc5.alias = "sub";
    let _ = kcli::app_add_command(bad, bc5); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc6 = kcli::CommandSpec { parent: 0, .. }; bc6.name = "completion";
    let _ = kcli::app_add_command(bad, bc6); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bc7a = kcli::CommandSpec { parent: 0, .. }; bc7a.name = "sub"; bc7a.alias = "s";
    var bc7b = kcli::CommandSpec { parent: 0, .. }; bc7b.name = "other"; bc7b.alias = "s";
    let _ = kcli::app_add_command(bad, bc7a);
    let _ = kcli::app_add_command(bad, bc7b);
    assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf0 = kcli::FlagSpec { command: 5, .. }; bf0.name = "x";
    let _ = kcli::app_add_flag(bad, bf0); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf1 = kcli::FlagSpec { command: 0, .. }; bf1.name = "version";
    let _ = kcli::app_add_flag(bad, bf1); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf2 = kcli::FlagSpec { command: 0, short: '!', .. }; bf2.name = "ok";
    let _ = kcli::app_add_flag(bad, bf2); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf3 = kcli::FlagSpec { command: 0, kind: 99, .. }; bf3.name = "ok";
    let _ = kcli::app_add_flag(bad, bf3); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf4 = kcli::FlagSpec { command: 0, kind: kcli::KIND_CHOICE, .. }; bf4.name = "ok";
    let _ = kcli::app_add_flag(bad, bf4); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf5 = kcli::FlagSpec { command: 0, kind: kcli::KIND_INTEGER, has_default: true, .. };
    bf5.name = "ok"; bf5.default_value = "bad";
    let _ = kcli::app_add_flag(bad, bf5); assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf6a = kcli::FlagSpec { command: 0, .. }; bf6a.name = "dup";
    var bf6b = kcli::FlagSpec { command: 0, .. }; bf6b.name = "dup";
    let _ = kcli::app_add_flag(bad, bf6a);
    let _ = kcli::app_add_flag(bad, bf6b);
    assert(!kcli::validate_app(bad, err));

    kcli::app_init(bad, "ok");
    var bf7a = kcli::FlagSpec { command: 0, short: 'd', .. }; bf7a.name = "d1";
    var bf7b = kcli::FlagSpec { command: 0, short: 'd', .. }; bf7b.name = "d2";
    let _ = kcli::app_add_flag(bad, bf7a);
    let _ = kcli::app_add_flag(bad, bf7b);
    assert(!kcli::validate_app(bad, err));

    // Invalid schema handled via run_app returns EXIT_ERR
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    let empty_argv: (const u8[:])[0] = [];
    let empty_cfg: kcli::ConfigEntry[0] = [];
    let rc_schema = kcli::run_app(bad, ctx, empty_argv[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    };
    assert(rc_schema == kcli::EXIT_ERR && find(ctx.err_buf[..], "schema error") >= 0);

    // Invalid app -> complete_words returns empty, generate_completion_script fails on empty app
    var comp_out: u8[>..] = [];
    kcli::complete_words(bad, empty_argv[..], comp_out);
    assert(comp_out.len == 0);
    var empty_app = kcli::AppSpec { .. };
    assert(!kcli::generate_completion_script(empty_app, "bash", comp_out));
    kcli::app_init(empty_app, "my-app");
    assert(!kcli::generate_completion_script(empty_app, "unknown", comp_out));
    kcli::render_help(empty_app, -1, 80, false, comp_out);
    assert(comp_out.len == 0);

    // Diagnostics: sensitive token redaction, control char sanitization, >80 byte truncation
    var inv = kcli::Invocation { .. };
    let _ = kcli::set_diag(inv, "test", "bad", "raw-secret", "", true);
    assert(find(inv.error[..], "<redacted>") >= 0 && find(inv.error[..], "raw-secret") < 0);
    let _ = kcli::set_diag(inv, "test", "bad",
        "012345678901234567890123456789012345678901234567890123456789012345678901234567890\x07extra");
    assert(find(inv.error[..], "...") >= 0);
    assert(kcli::resolved_source(inv, -1) == kcli::SRC_NONE);
    assert(!kcli::resolved_present(inv, -1));
    assert(kcli::resolved_count(inv, -1) == 0);
    assert(kcli::resolved_text(inv, -1) == "");
    assert(kcli::resolved_occurrence(inv, 0, 99) == "");
    assert(kcli::positional_text(inv, -1) == "");
    assert(kcli::lookup_config_entry(empty_cfg[..], "") == -1);
}

fn test_all_derive_help_completion_branches() {
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "kapp", "1.0.0", "Full derive E2E app");
    app.commands[0].require_subcommand = true;
    kcli::register_fields_of<E2eGlobal>(app, 0, true);
    let c_start = kcli::register_command<E2eServe>(app, "s", "  kapp server start -p 9000", 0, false);
    let c_stop  = kcli::register_command<E2eStop>(app);
    let c_note  = kcli::register_command<E2eNote>(app, "", "", 0, true); // hidden
    // Also exercise ensure_command_path on existing path and root path
    let _ = kcli::ensure_command_path(app, "", "Full derive E2E app", "", "  kapp --help", 0, false);
    let _ = kcli::ensure_command_path(app, "server start", "Start API server", "s", "  kapp server start -p 9000", 0, false);
    let c_exec = kcli::register_command_struct<E2eNote>(app, "exec", "Forward", "", "", 1, false);
    assert(c_exec > c_note);

    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, true, 52);
    var cfg: kcli::ConfigEntry[1] = [kcli::ConfigEntry { .. }; 1];
    cfg[0].key = "srv.port"; cfg[0].val = "8082";

    // Execute server start with repeatable --tag, allow_dash --filter, f64 --rate, i32 --workers, choices --mode, etc.
    let a1: (const u8[:])[16] = [
        "--json", "-vv", "server", "start",
        "--workers", "8", "--rate", "0.75", "--mode=prod",
        "--filter", "-raw", "--tag", "t1", "--tag", "t2", "custom.kcl",
    ];
    let rc1 = kcli::run_app(app, ctx, a1[..], cfg[..]) { spec, c, inv =>
        assert(inv.command == c_start);
        var g = E2eGlobal { .. }; assert(kcli::bind_struct(spec, inv, g));
        var s = E2eServe { .. };  assert(kcli::bind_struct(spec, inv, s));
        assert(g.json_out && g.verbose == 2);
        assert(s.port == 8082 && s.workers == 8 && s.rate > 0.74 && s.rate < 0.76 && s.mode[..] == "prod");
        assert(s.filter[..] == "-raw" && s.tag[..] == "t2" && s.config[..] == "custom.kcl");
        let tag_idx = kcli::find_flag_by_name(spec, inv.command, "tag");
        assert(kcli::resolved_occurrence(inv, tag_idx, 0) == "t1");
        assert(kcli::resolved_occurrence(inv, tag_idx, 1) == "t2");
        var rep: u8[>..] = [];
        kcli::format_sources_report(spec, inv, rep);
        assert(find(rep[..], "--token=<unset>") >= 0);
        kcli::ctx_write_out(c, "ok\n");
        kcli::EXIT_OK
    };
    assert(rc1 == kcli::EXIT_OK);

    // Bind error on positional overflow + colored error output
    kcli::ctx_init_memory(ctx, true, 80);
    let a_pos_ovf: (const u8[:])[3] = ["server", "stop", "way-too-long-target-name-overflow"];
    let rc_ovf = kcli::run_app(app, ctx, a_pos_ovf[..], cfg[..]) { spec, c, inv =>
        assert(inv.command == c_stop);
        var st = E2eStop { .. };
        var rcode: i32 = kcli::EXIT_OK;
        if !kcli::bind_struct(spec, inv, st) {
            rcode = kcli::handle_builtin_or_error(spec, c, inv, false);
        }
        rcode
    };
    assert(rc_ovf == kcli::EXIT_USAGE && find(ctx.err_buf[..], "\x1b[1;31merror:\x1b[0m") >= 0);

    // Bind i32 counter (-RRR)
    kcli::ctx_init_memory(ctx, false, 80);
    let a_cnt: (const u8[:])[4] = ["server", "stop", "-RRR", "web"];
    assert(kcli::run_app(app, ctx, a_cnt[..], cfg[..]) { spec, c, inv =>
        var st = E2eStop { .. };
        assert(kcli::bind_struct(spec, inv, st));
        assert(st.retries == 3 && st.target[..] == "web");
        let _ = c;
        kcli::EXIT_OK
    } == kcli::EXIT_OK);

    // Help for root, group, subcommand, unknown help target
    let h_bad: (const u8[:])[2] = ["help", "servre"];
    assert(kcli::run_app(app, ctx, h_bad[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_USAGE);

    let h_sub: (const u8[:])[3] = ["help", "server", "start"];
    assert(kcli::run_app(app, ctx, h_sub[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_OK);

    // Unknown flag typo triggers flag_hint
    let bad_f: (const u8[:])[3] = ["server", "start", "--prot"];
    assert(kcli::run_app(app, ctx, bad_f[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_USAGE);
    assert(find(ctx.err_buf[..], "Did you mean '--port'?") >= 0);

    // Completion edge cases: empty words, short -, literal --, attached & pending choice values, missing shell arg
    var out: u8[>..] = [];
    let cw0: (const u8[:])[0] = [];
    kcli::complete_words(app, cw0[..], out);
    assert(find(out[..], "server\n") >= 0);

    let cw_sh: (const u8[:])[3] = ["server", "start", "-"];
    kcli::complete_words(app, cw_sh[..], out);
    assert(find(out[..], "-p\n") >= 0 && find(out[..], "-h\n") >= 0);

    let cw_ch1: (const u8[:])[3] = ["server", "start", "--mode=p"];
    kcli::complete_words(app, cw_ch1[..], out);
    assert(out[..] == "--mode=prod\n");

    let cw_ch2: (const u8[:])[4] = ["server", "start", "--mode", "d"];
    kcli::complete_words(app, cw_ch2[..], out);
    assert(out[..] == "dev\n");

    let cw_lit: (const u8[:])[4] = ["server", "start", "--", "--p"];
    kcli::complete_words(app, cw_lit[..], out);
    assert(out.len == 0);

    // Dynamic __complete via run_app + bash/zsh/fish scripts via run_app
    let cw_run: (const u8[:])[4] = ["__complete", "server", "start", "--mode=p"];
    kcli::ctx_init_memory(ctx, false, 80);
    assert(kcli::run_app(app, ctx, cw_run[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "--mode=prod\n");

    let sh_run: (const u8[:])[2] = ["completion", "bash"];
    kcli::ctx_init_memory(ctx, false, 80);
    assert(kcli::run_app(app, ctx, sh_run[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_OK);
    assert(find(ctx.out_buf[..], "__complete") >= 0);

    // Bind dynamic root struct E2eNote
    let a_note: (const u8[:])[4] = ["note", "--body", "dynamic-e2e-body", "it1"];
    kcli::ctx_init_memory(ctx, false, 80);
    assert(kcli::run_app(app, ctx, a_note[..], cfg[..]) { spec, c, inv =>
        var nt = E2eNote { .. };
        assert(kcli::bind_struct(spec, inv, nt));
        assert(nt.body[..] == "dynamic-e2e-body" && nt.items[..] == "it1");
        let _ = c;
        kcli::EXIT_OK
    } == kcli::EXIT_OK);

    // Direct invalid-value bind_field checks (f64 bad, i32 overflow, bool bad, i64 bad)
    var fb_err: u8[>..] = [];
    var bv_f = false; assert(!kcli::bind_field(bv_f, "nope", 1, false, "--b", false, fb_err));
    var iv_f: i64 = 0; assert(!kcli::bind_field(iv_f, "nope", 1, false, "--i", false, fb_err));
    var i32_f: i32 = 0; assert(!kcli::bind_field(i32_f, "9999999999", 1, false, "--i32", false, fb_err));
    assert(!kcli::bind_field(i32_f, "true", 2147483648, true, "--cnt", false, fb_err));
    var fl_f: f64 = 0.0; assert(!kcli::bind_field(fl_f, "nan", 1, false, "--f", false, fb_err));

    let c_miss: (const u8[:])[1] = ["completion"];
    assert(kcli::run_app(app, ctx, c_miss[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_USAGE);

    // Cancellation in run_app
    kcli::ctx_init_memory(ctx, false, 80);
    ctx.mock_canceled = true;
    let a_ok: (const u8[:])[3] = ["server", "stop", "web"];
    assert(kcli::run_app(app, ctx, a_ok[..], cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_OK
    } == kcli::EXIT_CANCELED);
}

fn main() {
    let argv = args();
    if argv.len >= 2 && argv[1] == "--os-smoke" {
        var os_ctx = kcli::Context { .. };
        kcli::ctx_init_stdio(os_ctx);
        assert(!kcli::ctx_cancelled(os_ctx));
        var tmp: u8[>..] = [];
        let _ = kcli::ctx_get_env(os_ctx, "PATH", tmp);
        var line: u8[>..] = [];
        if argv.len >= 3 && argv[2] == "--read-stdin" {
            assert(kcli::ctx_read_line(os_ctx, line, false));
            kcli::ctx_write_out(os_ctx, str("ECHO:", line[..], "\n"));
        } else {
            kcli::ctx_write_out(os_ctx, "OS_SMOKE_OK\n");
        }
        kcli::ctx_write_err(os_ctx, "OS_ERR_OK\n");
        kcli::ctx_flush(os_ctx);
        return;
    }
    test_all_context_and_ui_branches();
    test_all_schema_parse_merge_branches();
    test_all_derive_help_completion_branches();
    print("E2E_ALL_OK");
}
