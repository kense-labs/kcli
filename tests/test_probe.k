// Phase 0: Compiler capability probe verified against the real kcli decorators & binders.
namespace kcli_probe_cmds;

import std;
import kcli from "..";

@kcli::Command("serve", "Start server")
@kcli::Alias("s")
struct ServeCmd {
    @kcli::Flag("port", "Listen port")
    @kcli::Short('p')
    @kcli::Env("APP_PORT")
    port: i64 = 8080,

    @kcli::Flag("workers", "Worker count")
    workers: i32 = 4,

    @kcli::Flag("ratio", "Sample ratio")
    ratio: f64 = 0.5,

    @kcli::Flag("debug", "Enable debug")
    debug: bool = false,

    @kcli::Flag("host", "Bind host")
    host: u8[..31] = "127.0.0.1",
}

@kcli::Command("dyn", "Root struct test")
root struct DynCmd {
    @kcli::Flag("note", "Dynamic note")
    @kcli::Sensitive
    note: u8[>..] = [],
}

fn execute(args: const ServeCmd&) -> i64 {
    return args.port + args.workers;
}

fn execute(args: const DynCmd&) -> i64 {
    return args.note.len;
}

fn dispatch_probe(cmd_name: const u8[:], argv: const (const u8[:])[:]) -> i64 {
    const for <N, T, M> in decorated<kcli::Command, namespace kcli_probe_cmds> {
        if M.path == cmd_name {
            var app = kcli::AppSpec { .. };
            kcli::app_init(app, "probe", "0.1.0");
            kcli::register_fields_of<T>(app, 0, false);
            var ctx = kcli::Context { .. };
            kcli::ctx_init_memory(ctx, false, 80);
            var inv = kcli::Invocation { .. };
            let empty_cfg: kcli::ConfigEntry[0] = [];
            assert(kcli::parse_argv(app, argv, inv));
            assert(kcli::resolve_and_check(app, ctx, empty_cfg[..], inv));
            var inst = T { .. };
            assert(kcli::bind_struct(app, inv, inst));
            return execute(inst);
        }
    }
    return -1;
}

fn test_probe_compile_time_derive_and_dispatch() {
    let a1: (const u8[:])[4] = ["--port", "9000", "--workers", "12"];
    assert(dispatch_probe("serve", a1[..]) == 9012);
    let a2: (const u8[:])[2] = ["--note", "secret-hello"];
    assert(dispatch_probe("dyn", a2[..]) == 12);
}
