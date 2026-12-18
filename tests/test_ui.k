// Unit tests for optional lightweight UI components: style, UTF-8 table, progress bar, and prompts.
import std;
import kcli from "..";

fn test_style_and_utf8_table() {
    var out: u8[>..] = [];
    kcli::style_green(out, true, "OK");
    assert(out[..] == "\x1b[32mOK\x1b[0m");
    out.clear();
    kcli::style_green(out, false, "OK");
    assert(out[..] == "OK");

    assert(kcli::utf8_display_width("abc") == 3);
    assert(kcli::utf8_display_width("中文") == 4);
    assert(kcli::utf8_display_width("a中b") == 4);

    var t = kcli::Table { .. };
    let hdrs: (const u8[:])[2] = ["Name", "Status"];
    kcli::table_init(t, hdrs[..]);
    let r1: (const u8[:])[2] = ["api", "ready"];
    let r2: (const u8[:])[2] = ["服务", "ok"];
    kcli::table_add_row(t, r1[..]);
    kcli::table_add_row(t, r2[..]);

    var pipe_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(pipe_ctx, false, 80);
    kcli::table_render(t, pipe_ctx);
    assert(find(pipe_ctx.out_buf[..], "\x1b[") < 0);
    assert(find(pipe_ctx.out_buf[..], "Name  Status\n----  ------\n") >= 0);
    assert(find(pipe_ctx.out_buf[..], "api   ready\n") >= 0);
    assert(find(pipe_ctx.out_buf[..], "服务  ok\n") >= 0);

    var tty_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(tty_ctx, true, 80);
    kcli::table_render(t, tty_ctx);
    assert(find(tty_ctx.out_buf[..], "\x1b[1mName\x1b[0m") >= 0);

    // Fluent Table + Context builder API
    var fctx = kcli::Context { .. };
    let _ = fctx.init_memory(false, 80).with_env("APP_ENV", "prod").with_stdin("line1\n");
    var env_val: u8[>..] = [];
    assert(fctx.get_env("APP_ENV", env_val) && env_val[..] == "prod" && !fctx.cancelled());
    var line_val: u8[>..] = [];
    assert(fctx.read_line_into(line_val) && line_val[..] == "line1");
    var ftbl = kcli::Table { .. };
    ftbl.with_headers(hdrs[..]).add_row(r1[..]).add_row(r2[..]).render_to(fctx);
    assert(find(fctx.out_buf[..], "api   ready\n") >= 0);
}

fn test_progress_bar_tty_vs_pipe() {
    // Non-TTY: suppresses intermediate updates, emits only final line on stderr (stdout stays clean!)
    var pipe_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(pipe_ctx, false, 80);
    var pb1 = kcli::progress_new(10, "build", 10);
    assert(kcli::progress_update(pb1, 5, pipe_ctx));
    assert(pipe_ctx.err_buf.len == 0 && pipe_ctx.out_buf.len == 0);
    assert(!kcli::progress_update(pb1, 4, pipe_ctx)); // backward rejected
    assert(!kcli::progress_update(pb1, 11, pipe_ctx)); // past total rejected
    assert(kcli::progress_update(pb1, 10, pipe_ctx));
    assert(pipe_ctx.err_buf[..] == "build [##########] 10/10 (100%)\n");
    assert(!kcli::progress_update(pb1, 10, pipe_ctx)); // after done rejected

    // TTY: live \r updates
    var tty_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(tty_ctx, true, 80);
    var pb2 = kcli::progress_new(4, "dl", 4);
    assert(kcli::progress_update(pb2, 2, tty_ctx));
    assert(find(tty_ctx.err_buf[..], "\rdl [##--] 2/4 (50%)") >= 0);
    assert(kcli::progress_update(pb2, 4, tty_ctx));
    assert(find(tty_ctx.err_buf[..], "\rdl [####] 4/4 (100%)\n") >= 0);

    // Quiet mode: emits nothing
    var q_ctx = kcli::Context { .. };
    kcli::ctx_init_memory(q_ctx, true, 80);
    q_ctx.quiet = true;
    var pb3 = kcli::progress_new(2, "q", 4);
    assert(kcli::progress_update(pb3, 2, q_ctx));
    assert(q_ctx.err_buf.len == 0);
}

fn test_prompts() {
    var ctx = kcli::Context { .. };
    kcli::ctx_init_memory(ctx, false, 80);
    kcli::ctx_set_stdin(ctx, "alice\r\n\ns3cr3t\nyes\nno\nmaybe\n");

    var ans: u8[>..] = [];
    assert(kcli::prompt_ask(ctx, "User", "guest", 32, ans) && ans[..] == "alice");
    assert(kcli::prompt_ask(ctx, "User", "guest", 32, ans) && ans[..] == "guest");
    assert(kcli::prompt_ask_secret(ctx, "Password", 32, ans) && ans[..] == "s3cr3t");

    var ok_yn = false;
    assert(kcli::prompt_confirm(ctx, "Proceed", false, ok_yn) && ok_yn);
    assert(kcli::prompt_confirm(ctx, "Proceed", true, ok_yn) && !ok_yn);
    assert(!kcli::prompt_confirm(ctx, "Proceed", false, ok_yn)); // "maybe" invalid

    // EOF uses fallback for confirm
    assert(kcli::prompt_confirm(ctx, "DefaultYes", true, ok_yn) && ok_yn);
    // Prompts always go to stderr, never stdout
    assert(ctx.out_buf.len == 0 && ctx.err_buf.len > 0);
}
