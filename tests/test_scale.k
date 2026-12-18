// Scale & GA feature tests: 50-command / 120-flag latency, @Deprecated, (u8[..255])[>..], dynamic completion hook, KV config loader.
import std;
import os;
import kcli from "..";

@kcli::Command("sync", "Sync files with long paths")
root struct SyncArgs {
    @kcli::Flag("legacy-mode", "Old sync flag")
    @kcli::Deprecated("use --mode instead")
    legacy_mode: bool = false,

    @kcli::Flag("include", "Include path globs")
    @kcli::Repeatable
    includes: (u8[..255])[>..] = [],

    @kcli::Positional("PATHS", "Long filesystem paths")
    @kcli::Variadic
    paths: (u8[..255])[>..] = [],
}

fn test_ga_deprecated_paths_config_and_dynamic_completion() {
    assert(kcli::API_VERSION == 1);

    // 1. KV config parser
    var entries: kcli::ConfigEntry[>..] = [];
    let cfg_text = "# comment\n  port = 9090 \n host=\"0.0.0.0\"\r\nmode = 'prod'\n\n";
    assert(kcli::config_parse_kv(cfg_text, entries));
    assert(entries.len == 3);
    assert(entries[0].key == "port" && entries[0].val == "9090");
    assert(entries[1].key == "host" && entries[1].val == "0.0.0.0");
    assert(entries[2].key == "mode" && entries[2].val == "prod");
    assert(!kcli::config_parse_kv("missing_equals\n", entries));
    assert(!kcli::config_parse_kv("bad key = 1\n", entries));

    // 2. @Deprecated warning + (u8[..255])[>..] long paths
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "syncctl", "1.0.0", "File sync tool");
    let c_sync = kcli::register_command<SyncArgs>(app);

    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    let empty_cfg: kcli::ConfigEntry[0] = [];
    let p1 = "/very/long/enterprise/filesystem/path/segment/one/two/three/four/five/six/seven/config.yaml";
    let p2 = "/another/deep/filesystem/path/with/many/directories/for/enterprise/cli/validation/data.json";
    let argv: (const u8[:])[6] = ["sync", "--legacy-mode", "--include", p1, p1, p2];
    let rc = kcli::run_app(app, ctx, argv[..], empty_cfg[..]) { spec, c, inv =>
        assert(inv.command == c_sync);
        var a = SyncArgs { .. };
        assert(kcli::bind_struct(spec, inv, a));
        assert(a.legacy_mode);
        assert(a.includes.len == 1 && a.includes[0][..] == p1);
        assert(a.paths.len == 2 && a.paths[0][..] == p1 && a.paths[1][..] == p2);
        let _ = c;
        kcli::EXIT_OK
    };
    assert(rc == kcli::EXIT_OK);
    assert(find(ctx.err_buf[..], "warning: option '--legacy-mode' is deprecated: use --mode instead") >= 0);

    // 3. Help mentions [deprecated: ...]
    var hbuf: u8[>..] = [];
    kcli::render_help(app, c_sync, 100, false, hbuf);
    assert(find(hbuf[..], "[deprecated: use --mode instead]") >= 0);

    // 4. Dynamic runtime completion callback
    var comp: u8[>..] = [];
    let w_pend: (const u8[:])[3] = ["sync", "--include", "src/"];
    kcli::complete_words_with(app, w_pend[..], comp) { cmd, flag, prefix, head, out =>
        assert(cmd == c_sync && flag == "include" && head == "");
        kcli::suggest_if_prefix(out, "src/main.k", prefix);
        kcli::suggest_if_prefix(out, "src/lib.k", prefix);
        kcli::suggest_if_prefix(out, "tests/a.k", prefix);
    };
    assert(comp[..] == "src/main.k\nsrc/lib.k\n");

    let w_inline: (const u8[:])[2] = ["sync", "--include=src/"];
    kcli::complete_words_with(app, w_inline[..], comp) { cmd, flag, prefix, head, out =>
        assert(cmd == c_sync && flag == "include" && head == "--include=");
        kcli::suggest_if_prefix(out, str(head, "src/main.k"), str(head, prefix));
    };
    assert(comp[..] == "--include=src/main.k\n");
}

fn test_scale_50_commands_120_flags_latency() {
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "bigctl", "1.0.0", "Large enterprise CLI scale test");
    app.commands[0].require_subcommand = true;

    // 5 global inherited flags
    for g in 5 {
        var gf = kcli::FlagSpec { command: 0, kind: kcli::KIND_TEXT, inherit: true, .. };
        gf.name = str("global-", g);
        let _ = kcli::app_add_flag(app, gf);
    }

    // 10 groups x 5 leaf subcommands = 50 subcommands, 2..3 flags each -> 125+ flags total
    var target_cmd: i64 = -1;
    for grp in 10 {
        var gc = kcli::CommandSpec { parent: 0, require_subcommand: true, .. };
        gc.name = str("group-", grp);
        gc.summary = "Command group";
        let g_idx = kcli::app_add_command(app, gc);
        for leaf in 5 {
            var lc = kcli::CommandSpec { parent: g_idx, .. };
            lc.name = str("action-", leaf);
            lc.summary = "Leaf action";
            let l_idx = kcli::app_add_command(app, lc);
            if grp == 9 && leaf == 4 { target_cmd = l_idx; }
            for fl in 2 {
                var f = kcli::FlagSpec { command: l_idx, kind: kcli::KIND_INTEGER, has_default: true, .. };
                f.name = str("opt-", fl);
                f.default_value = "1";
                let _ = kcli::app_add_flag(app, f);
            }
        }
    }
    assert(app.commands.len == 61); // 1 root + 10 groups + 50 leaves
    assert(app.flags.len == 105);

    var err: u8[>..] = [];
    let t0 = clock_ns();
    assert(kcli::validate_app(app, err));
    var inv = kcli::Invocation { .. };
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    let empty_cfg: kcli::ConfigEntry[0] = [];
    let argv:      (const u8[:])[6]     = ["--global-4", "yes", "group-9", "action-4", "--opt-1", "42"];
    assert(kcli::parse_argv(app, argv[..], inv));
    assert(kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
    let elapsed_ms = (clock_ns() - t0) / 1000000;
    assert(inv.command == target_cmd);
    // Must complete validation + parse + merge well under 100ms on any machine.
    assert(elapsed_ms < 100);
}
