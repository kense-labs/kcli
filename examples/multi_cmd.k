// Full multi-command CLI example: nested subcommands, global flags, Env/Config precedence,
// conflicts/requires, sensitive redaction, passthrough, JSON/table output, and completions.
import std;
import os;
import kcli from "..";

struct GlobalFlags {
    @kcli::Flag("json", "Emit JSON output")
    @kcli::Global
    json_out: bool = false,

    @kcli::Flag("verbose", "Increase verbosity")
    @kcli::Short('v')
    @kcli::Count
    @kcli::Global
    verbose: i64 = 0,
}

@kcli::Command("server start", "Start the service daemon")
struct StartArgs {
    @kcli::Flag("host", "Listen address")
    @kcli::Short('H')
    @kcli::Env("KCLI_DEMO_HOST")
    host: u8[..63] = "127.0.0.1",

    @kcli::Flag("port", "Listen port")
    @kcli::Short('p')
    @kcli::Env("KCLI_DEMO_PORT")
    port: i64 = 8080,

    @kcli::Flag("mode", "Execution mode")
    @kcli::Choices("dev|prod")
    mode: u8[..15] = "dev",

    @kcli::Flag("token", "Auth bearer token")
    @kcli::Env("KCLI_DEMO_TOKEN")
    @kcli::Sensitive
    token: u8[..15] = "",

    @kcli::Flag("tls", "Enable TLS")
    @kcli::Requires("cert")
    @kcli::Conflicts("insecure")
    tls: bool = false,

    @kcli::Flag("cert", "Path to TLS cert")
    cert: u8[..127] = "",

    @kcli::Flag("insecure", "Disable TLS checks")
    @kcli::Conflicts("tls")
    insecure: bool = false,
}

@kcli::Command("exec", "Forward arguments to a target command")
struct ExecArgs {
    @kcli::Positional("CMD", "Command to forward")
    @kcli::Required
    @kcli::Variadic
    cmd: u8[..63] = "",
}

@kcli::Command("status", "Show services in a table or JSON")
struct StatusArgs {
    @kcli::Flag("show-sources", "Print resolved option sources")
    show_sources: bool = false,
}

fn main() {
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "kcli-demo", "1.0.0", "Pure-K declarative multi-command CLI demo");
    app.commands[0].require_subcommand = true;
    kcli::register_fields_of<GlobalFlags>(app, 0, true);
    let cmd_start  = kcli::register_command<StartArgs>(app, "s", "  kcli-demo server start -p 9090 --mode prod");
    let cmd_exec   = kcli::register_command<ExecArgs>(app, "", "", 1, false);
    let cmd_status = kcli::register_command<StatusArgs>(app);

    var ctx = kcli::Context { .. };
    kcli::ctx_init_stdio(ctx);

    // Optional baseline config layer (CLI > Env > Config > Default).
    var cfg: kcli::ConfigEntry[1] = [kcli::ConfigEntry { .. }; 1];
    cfg[0].key = "port"; cfg[0].val = "8081";

    let argv = args();
    let rc = kcli::run_app(app, ctx, argv[1..], cfg[..]) { spec, c, inv =>
        var out_rc: i32 = kcli::EXIT_ERR;
        var g = GlobalFlags { .. };
        if !kcli::bind_struct(spec, inv, g) {
            out_rc = kcli::handle_builtin_or_error(spec, c, inv, false);
        } else if inv.command == cmd_start {
            var a = StartArgs { .. };
            if !kcli::bind_struct(spec, inv, a) {
                out_rc = kcli::handle_builtin_or_error(spec, c, inv, false);
            } else {
                if g.json_out {
                    var out: u8[>..] = [];
                    format(out, "{\"host\":\"", a.host[..], "\",\"port\":", a.port,
                           ",\"mode\":\"", a.mode[..], "\",\"verbose\":", g.verbose,
                           ",\"has_token\":", if a.token.len > 0 { "true" } else { "false" }, "}\n");
                    kcli::ctx_write_out(c, out[..]);
                } else {
                    var out: u8[>..] = [];
                    format(out, "starting ", a.host[..], ":", a.port, " mode=", a.mode[..], " v=", g.verbose, "\n");
                    kcli::ctx_write_out(c, out[..]);
                }
                kcli::ctx_flush(c);
                out_rc = kcli::EXIT_OK;
            }
        } else if inv.command == cmd_exec {
            for i in inv.positionals.len {
                if i > 0 { kcli::ctx_write_out(c, " "); }
                kcli::ctx_write_out(c, kcli::positional_text(inv, i));
            }
            kcli::ctx_write_out(c, "\n");
            kcli::ctx_flush(c);
            out_rc = kcli::EXIT_OK;
        } else if inv.command == cmd_status {
            var st = StatusArgs { .. };
            if !kcli::bind_struct(spec, inv, st) {
                out_rc = kcli::handle_builtin_or_error(spec, c, inv, false);
            } else {
                if st.show_sources {
                    var rep: u8[>..] = [];
                    kcli::format_sources_report(spec, inv, rep);
                    kcli::ctx_write_out(c, rep[..]);
                } else if g.json_out {
                    kcli::ctx_write_out(c, "[{\"name\":\"api\",\"state\":\"up\"}]\n");
                } else {
                    var t = kcli::Table { .. };
                    let hdrs: (const u8[:])[2] = ["Service", "State"];
                    kcli::table_init(t, hdrs[..]);
                    let row: (const u8[:])[2] = ["api", "up"];
                    kcli::table_add_row(t, row[..]);
                    kcli::table_render(t, c);
                }
                kcli::ctx_flush(c);
                out_rc = kcli::EXIT_OK;
            }
        }
        out_rc
    };
    exit(rc);
}
