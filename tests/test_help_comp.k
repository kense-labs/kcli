// Tests for adaptive Help rendering (TTY color vs pipe plain, narrow wrapping), Context color env rules, and bash/zsh/fish completion.
import std;
import kcli from "..";

fn build_help_app(app: kcli::AppSpec&) {
    kcli::app_init(app, "ktool", "3.4.5", "A clean tool for testing help and completions");
    app.commands[0].require_subcommand = true;
    app.commands[0].examples = "  ktool deploy prod --region us-east";

    var c1 = kcli::CommandSpec { parent: 0, min_args: 1, max_args: 1, .. };
    c1.name = "deploy";
    c1.alias = "d";
    c1.summary = "Deploy a service with a deliberately long description that should wrap cleanly on narrow terminals";
    c1.arguments = "<ENV>";
    let _ = kcli::app_add_command(app, c1);

    var c_hid = kcli::CommandSpec { parent: 0, hidden: true, .. };
    c_hid.name = "secret-debug";
    c_hid.summary = "Hidden internal command";
    let _ = kcli::app_add_command(app, c_hid);

    var p1 = kcli::PositionalSpec { command: 1, required: true, .. };
    p1.name = "ENV";
    p1.summary = "Target environment";
    let _ = kcli::app_add_positional(app, p1);

    var f0 = kcli::FlagSpec { command: 0, short: 'r', kind: kcli::KIND_CHOICE, inherit: true, has_default: true, .. };
    f0.name = "region";
    f0.choices = "us-east|us-west|eu-central";
    f0.env_var = "KTOOL_REGION";
    f0.default_value = "us-east";
    f0.summary = "Cloud region";
    let _ = kcli::app_add_flag(app, f0);

    var f1 = kcli::FlagSpec { command: 1, kind: kcli::KIND_TEXT, sensitive: true, has_default: true, .. };
    f1.name = "api-key";
    f1.default_value = "default-secret-never-shown";
    f1.summary = "API secret key";
    let _ = kcli::app_add_flag(app, f1);
}

fn test_context_color_env_precedence() {
    var ctx = kcli::Context { .. };

    // Non-TTY default: color off
    kcli::ctx_init_memory(ctx, false, 80);
    assert(!ctx.color_out && !ctx.color_err);

    // CLICOLOR_FORCE=1 enables color even in non-TTY
    kcli::ctx_set_env(ctx, "CLICOLOR_FORCE", "1");
    assert(ctx.color_out && ctx.color_err);

    // NO_COLOR=1 overrides CLICOLOR_FORCE
    kcli::ctx_set_env(ctx, "NO_COLOR", "1");
    assert(!ctx.color_out && !ctx.color_err);

    // TTY with TERM=dumb disables color
    kcli::ctx_init_memory(ctx, true, 100);
    assert(ctx.color_out);
    kcli::ctx_set_env(ctx, "TERM", "dumb");
    assert(!ctx.color_out);
}

fn test_help_tty_vs_pipe_and_wrapping() {
    var app = kcli::AppSpec { .. };
    build_help_app(app);
    let empty_cfg: kcli::ConfigEntry[0] = [];

    // Pipe mode (tty=false): ZERO ANSI escapes, shows aliases/env/choices/examples, hides hidden commands
    var pipe_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(pipe_ctx, false, 60);
    let h_root: (const u8[:])[1] = ["--help"];
    let rc1 = kcli::run_app(app, pipe_ctx, h_root[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    };
    assert(rc1 == kcli::EXIT_OK);
    assert(find(pipe_ctx.out_buf[..], "\x1b[") < 0);
    assert(find(pipe_ctx.out_buf[..], "deploy, d") >= 0);
    assert(find(pipe_ctx.out_buf[..], "secret-debug") < 0);
    assert(find(pipe_ctx.out_buf[..], "[env: KTOOL_REGION]") >= 0);
    assert(find(pipe_ctx.out_buf[..], "[choices: us-east|us-west|eu-central]") >= 0);
    assert(find(pipe_ctx.out_buf[..], "Examples:") >= 0);

    // Subcommand help in TTY mode: HAS ANSI color AND redacts sensitive default value!
    var tty_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(tty_ctx, true, 50);
    let h_sub: (const u8[:])[2] = ["help", "deploy"];
    let rc2 = kcli::run_app(app, tty_ctx, h_sub[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    };
    assert(rc2 == kcli::EXIT_OK);
    assert(find(tty_ctx.out_buf[..], "\x1b[") >= 0);
    assert(find(tty_ctx.out_buf[..], "Arguments:") >= 0);
    assert(find(tty_ctx.out_buf[..], "[default: <redacted>]") >= 0);
    assert(find(tty_ctx.out_buf[..], "default-secret-never-shown") < 0);

    // --version prints app name and version
    kcli::ctx_init_memory(pipe_ctx, false, 80);
    let v_args: (const u8[:])[1] = ["--version"];
    let rc3 = kcli::run_app(app, pipe_ctx, v_args[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    };
    assert(rc3 == kcli::EXIT_OK && pipe_ctx.out_buf[..] == "ktool 3.4.5\n");
}

fn test_shell_completions_and_dynamic_candidates() {
    var app = kcli::AppSpec { .. };
    build_help_app(app);
    let empty_cfg: kcli::ConfigEntry[0] = [];
    var ctx = kcli::Context { .. };

    // bash / zsh / fish scripts
    let shells: (const u8[:])[3] = ["bash", "zsh", "fish"];
    for sh in shells {
        kcli::ctx_init_memory(ctx, false, 80);
        let argv: (const u8[:])[2] = ["completion", sh];
        let rc = kcli::run_app(app, ctx, argv[..], empty_cfg[..]) { s, c, i =>
            let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
        };
        assert(rc == kcli::EXIT_OK);
        assert(find(ctx.out_buf[..], "__complete") >= 0);
        assert(find(ctx.out_buf[..], "ktool") >= 0);
    }

    // __complete subcommand prefix (excludes hidden command)
    kcli::ctx_init_memory(ctx, false, 80);
    let c1: (const u8[:])[2] = ["__complete", "de"];
    assert(kcli::run_app(app, ctx, c1[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    } == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "deploy\n");

    // __complete hidden command NOT suggested
    kcli::ctx_init_memory(ctx, false, 80);
    let c_hid: (const u8[:])[2] = ["__complete", "sec"];
    assert(kcli::run_app(app, ctx, c_hid[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    } == kcli::EXIT_OK);
    assert(ctx.out_buf.len == 0);

    // __complete long flag prefix inside subcommand
    kcli::ctx_init_memory(ctx, false, 80);
    let c2: (const u8[:])[3] = ["__complete", "deploy", "--re"];
    assert(kcli::run_app(app, ctx, c2[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    } == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "--region\n");

    // __complete attached choice value (--region=us-)
    kcli::ctx_init_memory(ctx, false, 80);
    let c3: (const u8[:])[3] = ["__complete", "deploy", "--region=us-"];
    assert(kcli::run_app(app, ctx, c3[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    } == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "--region=us-east\n--region=us-west\n");

    // __complete pending choice value (--region <TAB>)
    kcli::ctx_init_memory(ctx, false, 80);
    let c4: (const u8[:])[4] = ["__complete", "deploy", "--region", "eu"];
    assert(kcli::run_app(app, ctx, c4[..], empty_cfg[..]) { s, c, i =>
        let _ = s; let _ = c; let _ = i; kcli::EXIT_ERR
    } == kcli::EXIT_OK);
    assert(ctx.out_buf[..] == "eu-central\n");
}
