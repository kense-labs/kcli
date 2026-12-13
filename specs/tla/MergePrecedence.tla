---- MODULE MergePrecedence ----
\* sync: b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
\* Formal model of kcli's 4-layer configuration merge (CLI > Env > Config > Default),
\* switch active-vs-present semantics (e.g. --tls=false --insecure),
\* constraint enforcement (Required, Conflicts, Requires), and multi-channel sensitive redaction.

EXTENDS Naturals, FiniteSets

CONSTANTS
    Flags,          \* Set of flag IDs
    SwitchFlags,    \* Subset of Flags with KIND_SWITCH ("true" | "false")
    ReqFlags,       \* Subset of Flags marked @Required
    SensFlags,      \* Subset of Flags marked @Sensitive
    ConflictPair,   \* Pair {f1, f2} of mutually conflicting flags
    DepFrom,        \* Flag that requires DepTo
    DepTo           \* Dependency target flag

\* Priority ranks matching src/core/schema.k:19-23
SRC_NONE    == 0
SRC_DEFAULT == 1
SRC_CONFIG  == 2
SRC_ENV     == 3
SRC_CLI     == 4

DiagChannels == {"source_report", "bind_err", "help_default"}

VARIABLES
    def_val,        \* anchor def_val: src/core/merge.k:79@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    cfg_val,        \* anchor cfg_val: src/core/merge.k:76-77@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    env_val,        \* anchor env_val: src/core/merge.k:71-72@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    cli_val,        \* anchor cli_val: src/core/merge.k:50-68@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    resolved_src,   \* anchor resolved_src: src/core/merge.k:80-122@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    resolved_val,   \* anchor resolved_val: src/core/merge.k:86-120@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    present,        \* anchor present: src/core/merge.k:85-118@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    active,         \* anchor active: src/core/merge.k:87-119@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    emitted_plain,  \* anchor emitted_plain: src/core/merge.k:205-217@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
    phase           \* anchor phase: model-only — models collect -> resolve -> check -> emit -> done lifecycle

vars == <<def_val, cfg_val, env_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain, phase>>

ExpectedRank(f) ==
    IF cli_val[f] /= "none" THEN SRC_CLI
    ELSE IF env_val[f] /= "none" THEN SRC_ENV
    ELSE IF cfg_val[f] /= "none" THEN SRC_CONFIG
    ELSE IF def_val[f] /= "none" THEN SRC_DEFAULT
    ELSE SRC_NONE

ExpectedVal(f) ==
    IF cli_val[f] /= "none" THEN cli_val[f]
    ELSE IF env_val[f] /= "none" THEN env_val[f]
    ELSE IF cfg_val[f] /= "none" THEN cfg_val[f]
    ELSE def_val[f]

AllowedValues(f) == IF f \in SwitchFlags THEN {"true", "false"} ELSE {"val"}

Init ==
    /\ def_val       = [f \in Flags |-> "none"]
    /\ cfg_val       = [f \in Flags |-> "none"]
    /\ env_val       = [f \in Flags |-> "none"]
    /\ cli_val       = [f \in Flags |-> "none"]
    /\ resolved_src  = [f \in Flags |-> SRC_NONE]
    /\ resolved_val  = [f \in Flags |-> "none"]
    /\ present       = [f \in Flags |-> FALSE]
    /\ active        = [f \in Flags |-> FALSE]
    /\ emitted_plain = {}
    /\ phase         = "collect"

\* anchor SupplyDefault: src/core/merge.k:79@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
SupplyDefault(f) ==
    /\ phase = "collect"
    /\ def_val[f] = "none"
    /\ \E v \in AllowedValues(f) :
        def_val' = [def_val EXCEPT ![f] = v]
    /\ UNCHANGED <<cfg_val, env_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain, phase>>

\* anchor SupplyConfig: src/core/merge.k:75-77@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
SupplyConfig(f) ==
    /\ phase = "collect"
    /\ cfg_val[f] = "none"
    /\ \E v \in AllowedValues(f) :
        cfg_val' = [cfg_val EXCEPT ![f] = v]
    /\ UNCHANGED <<def_val, env_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain, phase>>

\* anchor SupplyEnv: src/core/merge.k:71-72@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
SupplyEnv(f) ==
    /\ phase = "collect"
    /\ env_val[f] = "none"
    /\ \E v \in AllowedValues(f) :
        env_val' = [env_val EXCEPT ![f] = v]
    /\ UNCHANGED <<def_val, cfg_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain, phase>>

\* anchor SupplyCli: src/core/merge.k:50-68@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
SupplyCli(f) ==
    /\ phase = "collect"
    /\ cli_val[f] = "none"
    /\ \E v \in AllowedValues(f) :
        cli_val' = [cli_val EXCEPT ![f] = v]
    /\ UNCHANGED <<def_val, cfg_val, env_val, resolved_src, resolved_val, present, active, emitted_plain, phase>>

\* anchor ResolveLayers: src/core/merge.k:13-19@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
\* anchor ResolveLayers: src/core/merge.k:80-122@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
ResolveLayers ==
    /\ phase = "collect"
    /\ LET rsrc == [f \in Flags |->
                IF cli_val[f] /= "none" THEN SRC_CLI
                ELSE IF env_val[f] /= "none" THEN SRC_ENV
                ELSE IF cfg_val[f] /= "none" THEN SRC_CONFIG
                ELSE IF def_val[f] /= "none" THEN SRC_DEFAULT
                ELSE SRC_NONE]
           rval == [f \in Flags |->
                IF cli_val[f] /= "none" THEN cli_val[f]
                ELSE IF env_val[f] /= "none" THEN env_val[f]
                ELSE IF cfg_val[f] /= "none" THEN cfg_val[f]
                ELSE def_val[f]]
           pres == [f \in Flags |-> rsrc[f] \in {SRC_CLI, SRC_ENV, SRC_CONFIG}]
           act  == [f \in Flags |->
                IF f \in SwitchFlags THEN (pres[f] /\ rval[f] = "true")
                ELSE pres[f]]
       IN /\ resolved_src' = rsrc
          /\ resolved_val' = rval
          /\ present'      = pres
          /\ active'       = act
    /\ phase' = "resolved"
    /\ UNCHANGED <<def_val, cfg_val, env_val, cli_val, emitted_plain>>

MissingRequired == \E f \in ReqFlags : ~present[f]
HasConflict     == \A f \in ConflictPair : active[f]
MissingDep      == active[DepFrom] /\ ~active[DepTo]

\* anchor CheckAndExecute: src/core/merge.k:126-158@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
CheckAndExecute ==
    /\ phase = "resolved"
    /\ ~MissingRequired
    /\ ~HasConflict
    /\ ~MissingDep
    /\ phase' = "executed"
    /\ UNCHANGED <<def_val, cfg_val, env_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain>>

\* anchor CheckAndReject: src/core/merge.k:131-155@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
CheckAndReject ==
    /\ phase = "resolved"
    /\ (MissingRequired \/ HasConflict \/ MissingDep)
    /\ phase' = "rejected"
    /\ UNCHANGED <<def_val, cfg_val, env_val, cli_val, resolved_src, resolved_val, present, active, emitted_plain>>

\* anchor EmitReport: src/core/merge.k:205-217@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
\* anchor EmitReport: src/core/help.k:225-234@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
\* anchor EmitReport: src/derive/bind.k:184-189@b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa
EmitReport(f, ch) ==
    /\ phase \in {"executed", "rejected"}
    /\ ch \in DiagChannels
    /\ emitted_plain' = IF f \notin SensFlags THEN emitted_plain \cup {<<f, ch>>} ELSE emitted_plain
    /\ phase' = "reported"
    /\ UNCHANGED <<def_val, cfg_val, env_val, cli_val, resolved_src, resolved_val, present, active>>

\* anchor Done: model-only — terminal stutter action for deadlock checking
Done ==
    /\ phase = "reported"
    /\ UNCHANGED vars

Next ==
    \/ \E f \in Flags : SupplyDefault(f)
    \/ \E f \in Flags : SupplyConfig(f)
    \/ \E f \in Flags : SupplyEnv(f)
    \/ \E f \in Flags : SupplyCli(f)
    \/ ResolveLayers
    \/ CheckAndExecute
    \/ CheckAndReject
    \/ \E f \in Flags, ch \in DiagChannels : EmitReport(f, ch)
    \/ Done

Spec == Init /\ [][Next]_vars

\* --- Invariants ---

StrictPrecedence ==
    (phase \in {"resolved", "executed", "rejected", "reported"}) =>
        \A f \in Flags : resolved_src[f] = ExpectedRank(f) /\ resolved_val[f] = ExpectedVal(f)

ActiveSemantics ==
    (phase \in {"resolved", "executed", "rejected", "reported"}) =>
        \A f \in Flags :
            active[f] = (IF f \in SwitchFlags THEN (present[f] /\ resolved_val[f] = "true") ELSE present[f])

NoSensitiveLeak ==
    \A pair \in emitted_plain : pair[1] \notin SensFlags

ConflictSoundness ==
    (phase = "executed") => ~(\A f \in ConflictPair : active[f])

RequireSoundness ==
    (phase = "executed") =>
        (/\ (\A f \in ReqFlags : present[f])
         /\ (active[DepFrom] => active[DepTo]))

====
