# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

A SourceMod plugin (SourcePawn) for Left 4 Dead 2 only. It fixes two witch exploits from Dead
Center 4 (`c1m4_atrium`) on every map. See `README.md` for the ConVars. The single source file is
`addons/sourcemod/scripting/l4d_witch_immunity.sp`. Requires left4dhooks and the Actions
extension (`actions.ext.2.l4d2.so`, include `actions.inc`), both installed on the server.

## Build

`./build.sh` compiles with the server's own `spcomp`/`spcomp64`, writes the `.smx` to
`addons/sourcemod/plugins/`, copies it to the server and sends `sm plugins reload
l4d_witch_immunity` to the `left4dead2` screen session. `./build.sh --no-push` compiles only.
There are no tests -- verify in-game. `.gitignore` is a whitelist: add new tracked files to it.

Because the name has no `l4d2_` prefix, `build.sh` pushes to and reloads on **both** the L4D2 server
(`left4dead2`) and the L4D server (`left4dead`). It always compiles with the L4D2 server's compiler and
includes. `SERVER_SM=/path/to/addons/sourcemod` pushes to that one server only; `SERVER_SCREEN=name`
names its screen session.

## Plugin Architecture

- **Tracking** -- every `witch` entity is tracked from `SpawnPost` by index, with its entity
  reference in `g_iWitchRef` so stale data is never used for a reused index. Her spawn position
  and angles are stored. `witch_harasser_set` marks her angry and records her target (userid).
- **Fix 1, sniping** -- `SDKHook_OnTakeDamage` on the witch and left4dhooks'
  `L4D2_Infected_HitByVomitJar` block the hit while she is not angry and the survivor attacker
  is farther than `_range` (3D, feet to feet) or in a saferoom (`L4D_IsPositionIn{First,Last}Checkpoint`).
  Blocking `OnTakeDamage` keeps the NextBot `OnInjured` event from firing, so she isn't startled.
  Once angry, damage is normal, except that with `_hiding_immune` no survivor can hurt her
  (or bile her) while her target is standing in a saferoom (`IsTargetHiding`), so the others
  can't kill her while she waits at the door before she is calmed.
- **Fix 2, lost focus** -- two triggers, both only while her target is alive and standing (not
  incapped or hanging): (a) `Timer_Check` (every 0.25 s) sees the target in a saferoom for
  `_calm_delay` seconds; (b) Actions' `OnActionCreated` sees the witch start `WitchRetreat`,
  `WitchIdle` or `WitchWander` (she gave up). A retreat after incapping or killing her target is
  normal and ignored. The exact cause of the original saferoom bug is unknown; (a) and (b) cover
  both "she keeps attacking but can't reach" and "she gives up".
- **Calming** -- next frame (never inside an AI callback), the witch is removed and
  `L4D2_SpawnWitch` spawns a fresh one with the same model, health and max health, `m_rage` 0,
  at her first spawn spot (or her current spot with `_calm_spot 1`). The new witch keeps the
  first spawn spot. Witch AI internals (`WitchAttack`, `WitchRetreat`, ...) were read from the
  symbols in `bin/server_srv.so`.

## Conventions (shared with sibling plugins in `~/Projects`)

- **Bump `PLUGIN_VERSION` with every change.** SourceMod won't reload a plugin binary whose
  version string is unchanged.
- ConVars use the `l4d_witch_immunity_` prefix. `AutoExecConfig` writes
  `cfg/sourcemod/l4d_witch_immunity.cfg`. No `FCVAR_NOTIFY`.
- No player-facing output. Logging (`LogMessage`) is behind `_log`.
- **Use only ASCII in `.sp` files**, including comments.
- `#pragma semicolon 1` and `#pragma newdecls required` are on.
