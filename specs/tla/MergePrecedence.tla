---- MODULE MergePrecedence ----
\* sync: 41a9f6ace45f7a932e73874bcda0b74b21d444e4
\* Formal model of kcli's 4-layer configuration merge (CLI > Env > Config > Default),
\* constraint enforcement (Required, Conflicts, Requires), and sensitive redaction.

EXTENDS Naturals, FiniteSets

CONSTANTS
    Flags,          \* Set of flag IDs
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

VARIABLES
    has_def,        \* anchor has_def: src/core/merge.k:64@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    has_cfg,        \* anchor has_cfg: src/core/merge.k:62@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    has_env,        \* anchor has_env: src/core/merge.k:57@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    has_cli,        \* anchor has_cli: src/core/merge.k:53@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    resolved_src,   \* anchor resolved_src: src/core/merge.k:65-99@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    present,        \* anchor present: src/core/merge.k:70-96@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    leaked,         \* anchor leaked: src/core/merge.k:179-185@41a9f6ace45f7a932e73874bcda0b74b21d444e4
    phase           \* anchor phase: model-only — models collect -> resolve -> check -> execute/reject lifecycle

vars == <<has_def, has_cfg, has_env, has_cli, resolved_src, present, leaked, phase>>

ExpectedRank(f) ==
    IF has_cli[f] THEN SRC_CLI
    ELSE IF has_env[f] THEN SRC_ENV
    ELSE IF has_cfg[f] THEN SRC_CONFIG
    ELSE IF has_def[f] THEN SRC_DEFAULT
    ELSE SRC_NONE

Init ==
    /\ has_def      = [f \in Flags |-> FALSE]
    /\ has_cfg      = [f \in Flags |-> FALSE]
    /\ has_env      = [f \in Flags |-> FALSE]
    /\ has_cli      = [f \in Flags |-> FALSE]
    /\ resolved_src = [f \in Flags |-> SRC_NONE]
    /\ present      = [f \in Flags |-> FALSE]
    /\ leaked       = FALSE
    /\ phase        = "collect"

\* anchor SupplyDefault: src/core/merge.k:64@41a9f6ace45f7a932e73874bcda0b74b21d444e4
SupplyDefault(f) ==
    /\ phase = "collect"
    /\ ~has_def[f]
    /\ has_def' = [has_def EXCEPT ![f] = TRUE]
    /\ UNCHANGED <<has_cfg, has_env, has_cli, resolved_src, present, leaked, phase>>

\* anchor SupplyConfig: src/core/merge.k:60-62@41a9f6ace45f7a932e73874bcda0b74b21d444e4
SupplyConfig(f) ==
    /\ phase = "collect"
    /\ ~has_cfg[f]
    /\ has_cfg' = [has_cfg EXCEPT ![f] = TRUE]
    /\ UNCHANGED <<has_def, has_env, has_cli, resolved_src, present, leaked, phase>>

\* anchor SupplyEnv: src/core/merge.k:56-57@41a9f6ace45f7a932e73874bcda0b74b21d444e4
SupplyEnv(f) ==
    /\ phase = "collect"
    /\ ~has_env[f]
    /\ has_env' = [has_env EXCEPT ![f] = TRUE]
    /\ UNCHANGED <<has_def, has_cfg, has_cli, resolved_src, present, leaked, phase>>

\* anchor SupplyCli: src/core/merge.k:45-53@41a9f6ace45f7a932e73874bcda0b74b21d444e4
SupplyCli(f) ==
    /\ phase = "collect"
    /\ ~has_cli[f]
    /\ has_cli' = [has_cli EXCEPT ![f] = TRUE]
    /\ UNCHANGED <<has_def, has_cfg, has_env, resolved_src, present, leaked, phase>>

\* anchor ResolveLayers: src/core/merge.k:13-19@41a9f6ace45f7a932e73874bcda0b74b21d444e4
\* anchor ResolveLayers: src/core/merge.k:65-99@41a9f6ace45f7a932e73874bcda0b74b21d444e4
ResolveLayers ==
    /\ phase = "collect"
    /\ resolved_src' = [f \in Flags |->
            IF has_cli[f] THEN SRC_CLI
            ELSE IF has_env[f] THEN SRC_ENV
            ELSE IF has_cfg[f] THEN SRC_CONFIG
            ELSE IF has_def[f] THEN SRC_DEFAULT
            ELSE SRC_NONE]
    /\ present' = [f \in Flags |-> has_cli[f] \/ has_env[f] \/ has_cfg[f]]
    /\ phase' = "resolved"
    /\ UNCHANGED <<has_def, has_cfg, has_env, has_cli, leaked>>

MissingRequired == \E f \in ReqFlags : ~present[f]
HasConflict     == \A f \in ConflictPair : present[f]
MissingDep      == present[DepFrom] /\ ~present[DepTo]

\* anchor CheckAndExecute: src/core/merge.k:103-132@41a9f6ace45f7a932e73874bcda0b74b21d444e4
CheckAndExecute ==
    /\ phase = "resolved"
    /\ ~MissingRequired
    /\ ~HasConflict
    /\ ~MissingDep
    /\ phase' = "executed"
    /\ UNCHANGED <<has_def, has_cfg, has_env, has_cli, resolved_src, present, leaked>>

\* anchor CheckAndReject: src/core/merge.k:108-129@41a9f6ace45f7a932e73874bcda0b74b21d444e4
CheckAndReject ==
    /\ phase = "resolved"
    /\ (MissingRequired \/ HasConflict \/ MissingDep)
    /\ phase' = "rejected"
    /\ UNCHANGED <<has_def, has_cfg, has_env, has_cli, resolved_src, present, leaked>>

\* anchor EmitReport: src/core/merge.k:175-186@41a9f6ace45f7a932e73874bcda0b74b21d444e4
EmitReport(f) ==
    /\ phase \in {"executed", "rejected"}
    /\ ~leaked
    /\ leaked' = IF f \in SensFlags THEN FALSE ELSE leaked
    /\ phase' = "reported"
    /\ UNCHANGED <<has_def, has_cfg, has_env, has_cli, resolved_src, present>>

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
    \/ \E f \in Flags : EmitReport(f)
    \/ Done

Spec == Init /\ [][Next]_vars

\* --- Invariants ---

StrictPrecedence ==
    (phase \in {"resolved", "executed", "rejected", "reported"}) =>
        \A f \in Flags : resolved_src[f] = ExpectedRank(f)

NoSensitiveLeak == ~leaked

ConflictSoundness ==
    (phase = "executed") => ~(\A f \in ConflictPair : present[f])

RequireSoundness ==
    (phase = "executed") =>
        (/\ (\A f \in ReqFlags : present[f])
         /\ (present[DepFrom] => present[DepTo]))

====
