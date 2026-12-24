# L4D2 Witch Immunity

A SourceMod plugin for Left 4 Dead 2 that fixes two witch exploits (found on Dead Center 4,
`c1m4_atrium`, but the fixes work on every map).

1. **Sniping.** Survivors far away, for example jumping on a ladder or a higher floor, shoot a
   calm witch and she runs up the ladders after them. A witch that is not angry yet now ignores
   damage and bile from survivors farther away than `l4d_witch_immunity_range` or standing in a
   saferoom. She can't be hurt or startled from there. Once she is angry, anyone can shoot her.
2. **Saferoom.** The survivor she is after runs back into the saferoom and she loses focus. When
   that happens she calms down again: she is replaced by a calm witch with the same health, at
   the spot where she first spawned. Until then, while her target is in the saferoom, no
   survivor can hurt her, so the others can't kill her while she waits at the door.

Requires [left4dhooks](https://forums.alliedmods.net/showthread.php?t=321696) and the
[Actions](https://forums.alliedmods.net/showthread.php?t=336374) extension.

## ConVars

| ConVar | Default | Description |
| --- | --- | --- |
| `l4d_witch_immunity_enable` | `1` | 1 = on, 0 = off. |
| `l4d_witch_immunity_range` | `600` | A calm witch ignores damage and bile from survivors farther away than this (units). 0 = no range limit. |
| `l4d_witch_immunity_saferoom` | `1` | A calm witch also ignores damage and bile from survivors standing in a saferoom. |
| `l4d_witch_immunity_hiding_immune` | `1` | An angry witch can't be hurt by any survivor while her target is standing in a saferoom. |
| `l4d_witch_immunity_calm` | `1` | Calm an angry witch down again when she loses focus on her target. |
| `l4d_witch_immunity_calm_delay` | `2.0` | Seconds her target must stay in a saferoom before she calms down. |
| `l4d_witch_immunity_calm_spot` | `0` | Where the calmed witch sits: 0 = where she first spawned, 1 = where she is now. |
| `l4d_witch_immunity_log` | `1` | Write blocked hits and calm-downs to the server log. |

The plugin shows players nothing.

## Build

`./build.sh` compiles, copies the `.smx` to the server and reloads it. `./build.sh --no-push`
only compiles.

Because the name has no `l4d2_` prefix, `build.sh` pushes to and reloads on **both** the L4D2 server
(`left4dead2`) and the L4D server (`left4dead`). It always compiles with the L4D2 server's compiler and
includes. `SERVER_SM=/path/to/addons/sourcemod` pushes to that one server only; `SERVER_SCREEN=name`
names its screen session.
