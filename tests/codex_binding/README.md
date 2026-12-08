# Codex binding tests

`core/systems/codex/codex_binding.gd` binds the existing Player to one record of the unified Codex export
(`/mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/out/codex_export.json`, contract `codex.export.v0-prototype`).

It changes nothing in movement, input, camera, rooms or inventory. It keeps three things separate:
- **identity:** `entity_id` stays unresolved, because only EngAInOS mints it;
- **design statistics:** reported, never invented;
- **visual assignment:** idle, run and jump textures, applied all-or-nothing; anything invalid keeps the scene's textures.

## Run

Full workflow: Obsidian-style property edit → Codex compile → JSON → this runner.

```
cd /mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype
python3 integration/godot_dream/run_binding_workflow.py
```

Runner only. Variant checks are BLOCKED without `--export-*` args.

```
godot --headless --path . -s res://tests/codex_binding/run_codex_binding_red.gd
```

After adding or renaming a `class_name`, run `godot --headless --path . --import` once, so the global class cache knows `CodexBinding`.

## Codex asset references

Sprite roles are `asset_sprite_idle`, `asset_sprite_run` and `asset_sprite_jump`. Each value has the form `godot-dream:<path under core/assets/>`, for example `godot-dream:core/assets/proof_sprites/player/stand2.png`.

Both proof sets (`stand/run/jump.png` and `stand2/run2/jump2.png`) use the same layout:
- idle: 1 column × 5 rows;
- run: 6 columns × 5 rows;
- jump: 2 columns × 5 rows;
- every frame 100×100.

They are **temporary design assignments** borrowed from the Godot 2.5D demo. They are not canonical character art.
