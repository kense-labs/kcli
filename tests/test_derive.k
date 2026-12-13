// Comprehensive tests for compile-time derive decorators, strong typed binding, root structs, global opts, and multi-cmd dispatch.
import std;
import kcli from "..";

struct GlobalOpts {
    @kcli::Flag("json", "JSON output mode")
    @kcli::Global
    json_out: bool = false,

    @kcli::Flag("verbose", "Increase verbosity")
    @kcli::Short('v')
    @kcli::Count
    @kcli::Global
    verbose: i64 = 0,
}

@kcli::Command("server start", "Start the API server")
struct ServeArgs {
    @kcli::Flag("host", "Bind host")
    @kcli::Short('H')
    @kcli::Env("KCLI_HOST")
    @kcli::ValueName("ADDR")
    host: u8[..15] = "127.0.0.1",

    @kcli::Flag("port", "Listen port")
    @kcli::Short('p')
    @kcli::Env("KCLI_PORT")
    @kcli::ConfigKey("srv.port")
    port: i64 = 8080,

    @kcli::Flag("workers", "Worker count")
    workers: i32 = 4,

    @kcli::Flag("rate", "Sample rate")
    rate: f64 = 0.25,

    @kcli::Flag("mode", "Run mode")
    @kcli::Choices("dev|prod")
    mode: u8[..15] = "dev",

    @kcli::Flag("token", "Secret API token")
    @kcli::Env("KCLI_TOKEN")
    @kcli::Sensitive
    token: u8[..15] = "",

    @kcli::Flag("tls", "Enable TLS")
    @kcli::Requires("cert")
    @kcli::Conflicts("plain")
    tls: bool = false,

    @kcli::Flag("cert", "TLS certificate")
    cert: u8[..63] = "",

    @kcli::Flag("plain", "Plaintext mode")
    @kcli::Conflicts("tls")
    plain: bool = false,

    @kcli::Positional("CONFIG", "Optional config path")
    config: u8[..63] = "app.kcl",
}

@kcli::Command("server stop", "Stop the API server")
struct StopArgs {
    @kcli::Flag("force", "Force stop")
    @kcli::Short('F')
    force: bool = false,

    @kcli::Positional("TARGET", "Target name")
    @kcli::Required
    target: u8[..31] = "",
}

@kcli::Command("note", "Store dynamic note in root struct")
root struct NoteArgs {
    @kcli::Skip
    internal_id: i64 = 777,

    @kcli::Flag("body", "Dynamic body")
    body: u8[>..] = [],

    @kcli::Flag("num", "Repeatable numbers")
    @kcli::Repeatable
    nums: i64[>..] = [],

    @kcli::Flag("tag", "Repeatable tags")
    @kcli::Repeatable
    tags: (u8[..63])[>..] = [],

    @kcli::Positional("ITEMS", "Variadic items")
    @kcli::Variadic
    items: (u8[..63])[>..] = [],
}

fn test_derive_single_command_and_all_types() {
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    kcli::ctx_set_env(ctx, "KCLI_HOST", "0.0.0.0");

    var cfg: kcli::ConfigEntry[1] = [kcli::ConfigEntry { .. }; 1];
    cfg[0].key = "srv.port"; cfg[0].val = "9001";

    let argv: (const u8[:])[10] = [
        "--workers", "16", "--rate", "0.75", "--mode=prod",
        "--token", "tok_12345", "--tls", "--cert", "c.pem",
    ];
    let rc = kcli::run_single<ServeArgs>("mycli", "2.0.0", "Single command CLI",
        ctx, argv[..], cfg[..]) { c, args, inv =>
        assert(args.host[..] == "0.0.0.0");     // from Env
        assert(args.port == 9001);              // from Config
        assert(args.workers == 16);             // from CLI i32
        assert(args.rate > 0.74 && args.rate < 0.76);
        assert(args.mode[..] == "prod");
        assert(args.token[..] == "tok_12345");
        assert(args.tls && args.cert[..] == "c.pem");
        assert(args.config[..] == "app.kcl");   // default positional
        let _ = inv;
        kcli::ctx_write_out(c, "OK\n");
        kcli::EXIT_OK
    };
    assert(rc == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "OK\n");
}

fn test_derive_sensitive_overflow_and_bounds() {
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    let empty_cfg: kcli::ConfigEntry[0] = [];

    // Secret exceeds u8[..15]: MUST fail with EXIT_USAGE and NEVER echo plaintext secret!
    let secret = "SUPER_SECRET_RAW_TOKEN_VALUE_DO_NOT_LEAK";
    let argv1: (const u8[:])[2] = ["--token", secret];
    let rc1 = kcli::run_single<ServeArgs>("mycli", "2.0.0", "Demo",
        ctx, argv1[..], empty_cfg[..]) { c, args, inv =>
        let _ = c; let _ = args; let _ = inv;
        kcli::EXIT_OK
    };
    assert(rc1 == kcli::EXIT_USAGE);
    assert(find(ctx.err_buf[..], "<redacted>") >= 0);
    assert(find(ctx.err_buf[..], "SUPER_SECRET_RAW_TOKEN") < 0);

    // i32 overflow rejected during struct bind
    kcli::ctx_init_memory(ctx, false, 80);
    let argv2: (const u8[:])[2] = ["--workers", "3000000000"];
    let rc2 = kcli::run_single<ServeArgs>("mycli", "2.0.0", "Demo",
        ctx, argv2[..], empty_cfg[..]) { c, args, inv =>
        let _ = c; let _ = args; let _ = inv;
        kcli::EXIT_OK
    };
    assert(rc2 == kcli::EXIT_USAGE);
    assert(find(ctx.err_buf[..], "32-bit integer") >= 0);

    // Cancellation returns EXIT_CANCELED (130) before entering handler
    kcli::ctx_init_memory(ctx, false, 80);
    ctx.mock_canceled = true;
    let empty_argv: (const u8[:])[0] = [];
    let rc3 = kcli::run_single<ServeArgs>("mycli", "2.0.0", "Demo",
        ctx, empty_argv[..], empty_cfg[..]) { c, args, inv =>
        let _ = c; let _ = args; let _ = inv;
        kcli::EXIT_OK
    };
    assert(rc3 == kcli::EXIT_CANCELED);
}

fn test_derive_multi_command_and_root_struct() {
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "cloudctl", "1.0.0", "Multi-command cloud CLI");
    app.commands[0].require_subcommand = true;
    kcli::register_fields_of<GlobalOpts>(app, 0, true);
    let cmd_start = kcli::register_command<ServeArgs>(app, "s");
    let cmd_stop  = kcli::register_command<StopArgs>(app);
    let cmd_note  = kcli::register_command<NoteArgs>(app);

    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    let empty_cfg: kcli::ConfigEntry[0] = [];

    // 1. Nested subcommand with inherited GlobalOpts (-vvv --json)
    let argv1: (const u8[:])[6] = ["--json", "-vvv", "server", "s", "-p", "443"];
    let rc1 = kcli::run_app(app, ctx, argv1[..], empty_cfg[..]) { spec, c, inv =>
        var g = GlobalOpts { .. };
        assert(kcli::bind_struct(spec, inv, g));
        assert(g.json_out && g.verbose == 3);
        assert(inv.command == cmd_start);
        var s = ServeArgs { .. };
        assert(kcli::bind_struct(spec, inv, s));
        assert(s.port == 443);
        kcli::ctx_write_out(c, "started\n");
        kcli::EXIT_OK
    };
    assert(rc1 == kcli::EXIT_OK && ctx.out_buf[..] == "started\n");

    // 2. Subcommand with required positional argument
    kcli::ctx_init_memory(ctx, false, 80);
    let argv2: (const u8[:])[4] = ["server", "stop", "-F", "worker-1"];
    let rc2 = kcli::run_app(app, ctx, argv2[..], empty_cfg[..]) { spec, c, inv =>
        assert(inv.command == cmd_stop);
        var st = StopArgs { .. };
        assert(kcli::bind_struct(spec, inv, st));
        assert(st.force && st.target[..] == "worker-1");
        kcli::ctx_write_out(c, "stopped\n");
        kcli::EXIT_OK
    };
    assert(rc2 == kcli::EXIT_OK && ctx.out_buf[..] == "stopped\n");

    // 3. Root struct with @Skip, dynamic u8[>..], repeatable i64[>..], repeatable (u8[..63])[>..], and variadic list binding
    kcli::ctx_init_memory(ctx, false, 80);
    let argv3: (const u8[:])[13] = [
        "note", "--body", "arbitrary-long-dynamic-payload-in-root-struct",
        "--num", "10", "--num", "20", "--tag", "alpha", "--tag", "beta",
        "item1", "item2",
    ];
    let rc3 = kcli::run_app(app, ctx, argv3[..], empty_cfg[..]) { spec, c, inv =>
        assert(inv.command == cmd_note);
        var nt = NoteArgs { .. };
        assert(kcli::bind_struct(spec, inv, nt));
        assert(nt.internal_id == 777); // @Skip preserved untouched!
        assert(nt.body[..] == "arbitrary-long-dynamic-payload-in-root-struct");
        assert(nt.nums.len == 2 && nt.nums[0] == 10 && nt.nums[1] == 20);
        assert(nt.tags.len == 2 && nt.tags[0][..] == "alpha" && nt.tags[1][..] == "beta");
        assert(nt.items.len == 2 && nt.items[0][..] == "item1" && nt.items[1][..] == "item2");
        kcli::ctx_write_out(c, "noted\n");
        kcli::EXIT_OK
    };
    assert(rc3 == kcli::EXIT_OK && ctx.out_buf[..] == "noted\n");

    // 4. @Count reset with --verbose=false (-v -v --verbose=false -v => 1)
    kcli::ctx_init_memory(ctx, false, 80);
    let argv4: (const u8[:])[6] = ["-v", "-v", "--verbose=false", "-v", "server", "s"];
    let rc4 = kcli::run_app(app, ctx, argv4[..], empty_cfg[..]) { spec, c, inv =>
        var g = GlobalOpts { .. };
        assert(kcli::bind_struct(spec, inv, g));
        assert(g.verbose == 1);
        let _ = c;
        kcli::EXIT_OK
    };
    assert(rc4 == kcli::EXIT_OK);
}
