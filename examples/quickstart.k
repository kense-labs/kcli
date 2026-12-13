// Minimal single-command declarative CLI example using kcli.
import std;
import os;
import kcli from "..";

struct GreetArgs {
    @kcli::Flag("times", "Number of greetings")
    @kcli::Short('n')
    @kcli::Env("GREET_TIMES")
    times: i64 = 1,

    @kcli::Flag("loud", "Uppercase excitement")
    @kcli::Short('l')
    loud: bool = false,

    @kcli::Positional("NAME", "Who to greet")
    name: u8[..63] = "world",
}

fn main() {
    var ctx = kcli::Context { .. };
    kcli::ctx_init_stdio(ctx);
    let argv = args();
    let empty_cfg: kcli::ConfigEntry[0] = [];
    let rc = kcli::run_single<GreetArgs>("greet", "0.1.0", "Minimal Pure-K greeting CLI",
        ctx, argv[1..], empty_cfg[..]) { c, a, inv =>
        let _ = inv;
        for _ in a.times {
            let line = if a.loud { str("HELLO, ", a.name[..], "!\n") } else { str("Hello, ", a.name[..], ".\n") };
            kcli::ctx_write_out(c, line[..]);
        }
        kcli::ctx_flush(c);
        kcli::EXIT_OK
    };
    exit(rc);
}
