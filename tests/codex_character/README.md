# Codex character tests

`core/characters/codex_character.tscn` is the reusable character: the former inline Player of `akashic.tscn`
(GridActor, CodexBinding, capsule, SpriteActor, GroundShadow, Inventory) without keyboard input. `akashic.tscn`
instances it as `Player` and adds `PlayerInput`, because control is a game decision, not part of the character.

`CodexBinding` reads optional profile channels. Each channel is all-or-nothing, and undeclared fields keep the scene's values:

| Channel | Codex properties | Applied to |
|---|---|---|
| physical | `physical_collision_radius`, `physical_collision_height` | the CapsuleShape3D (local to each instance) |
| movement | `movement_step_distance`, `movement_move_duration`, `movement_allow_diagonal`, `movement_max_step_height` | the GridActor |
| actions | `actions` (list) | checked against what the scene supports: move, jump, carry |
| runtime binding | `runtime_scene` (`godot-dream:<path>.tscn`) | checked against the scene the binding lives in |

Every channel value needs `<field>_basis` of `design` or `world_fact`.

## Run

Full workflow: profile in plain frontmatter, plus a plugin-annotated copy → Codex compile → this runner.

```
cd /mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype
python3 integration/godot_dream/run_character_workflow.py
```

Runner only (variant checks are BLOCKED without `--export-*` args):

```
godot --headless --path . -s res://tests/codex_character/run_codex_character.gd
```

Expected with the workflow: 21 PASS, 0 FAIL.
