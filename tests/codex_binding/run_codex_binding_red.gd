# run_codex_binding_red.gd
# Godot version: 4.6.1
#
# Headless checks for CodexBinding (core/systems/codex/codex_binding.gd).
# Exports are produced by the Codex compiler; pass them as user args:
#   godot --headless --path . -s res://tests/codex_binding/run_codex_binding_red.gd -- \
#     --export-set1=<json> --export-set2=<json> --export-unassigned=<json> \
#     --export-invalid=<json> --export-rejected=<json>
# The workflow driver /mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/integration/godot_dream/run_binding_workflow.py
# compiles those from Obsidian-style property edits and runs this file.
# Without args, only the checks against the real export run; the rest are BLOCKED.

extends SceneTree

const SHELL_SCENE := "res://core/akashic.tscn"
const REAL_EXPORT := "/mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/out/codex_export.json"
const SET1 := ["res://core/assets/proof_sprites/player/stand.png", "res://core/assets/proof_sprites/player/run.png", "res://core/assets/proof_sprites/player/jump.png"]
const SET2 := ["res://core/assets/proof_sprites/player/stand2.png", "res://core/assets/proof_sprites/player/run2.png", "res://core/assets/proof_sprites/player/jump2.png"]
const SCENE_DEFAULT := SET1  # textures assigned in akashic.tscn

var _pass := 0
var _fail := 0
var _blocked := 0
var _args := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("=== CODEX BINDING -- godot-dream consumes codex_export.json ===")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--export-") and "=" in a:
			var kv := a.substr(9).split("=", true, 1)
			_args[kv[0]] = kv[1]

	await _check_real_export()
	for variant in ["set1", "set2", "unassigned", "invalid"]:
		await _check_variant(variant)
	await _check_rejected_export()
	await _check_missing_file_and_record()
	await _check_movement_and_animation()

	print("")
	print("=== Summary ===")
	print("PASS:    %d" % _pass)
	print("FAIL:    %d" % _fail)
	print("BLOCKED: %d (export variant not supplied)" % _blocked)
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool) -> void:
	if ok:
		_pass += 1
		print("PASS: " + name)
	else:
		_fail += 1
		print("FAIL: " + name)


func _blocked_check(name: String) -> void:
	_blocked += 1
	print("[BLOCKED] " + name)


## Instantiates the shell with CodexBinding pointed at `export_path` BEFORE it enters the tree.
func _spawn(export_path: String, record := "proposed.char.geralt") -> Dictionary:
	var shell := (load(SHELL_SCENE) as PackedScene).instantiate()
	var binding := shell.get_node("Player/CodexBinding") as CodexBinding
	binding.codex_export_path = export_path
	binding.record_ref = record
	binding.report_to_feedback = false
	root.add_child(shell)
	await process_frame
	await physics_frame
	return {"shell": shell, "binding": binding, "player": shell.get_node("Player"),
		"actor": shell.get_node("Player/VisualRoot/SpriteActor") as SpriteActor}


func _despawn(s: Dictionary) -> void:
	s["shell"].queue_free()
	await process_frame


func _textures_are(s: Dictionary, expected: Array) -> bool:
	var a: SpriteActor = s["actor"]
	return a.idle_texture != null and a.idle_texture.resource_path == expected[0] \
		and a.run_texture != null and a.run_texture.resource_path == expected[1] \
		and a.jump_texture != null and a.jump_texture.resource_path == expected[2] \
		and a.sprite.texture == a.idle_texture  # SpriteActor._ready() picked up the bound idle texture


func _check_real_export() -> void:
	var s := await _spawn(REAL_EXPORT)
	var b: CodexBinding = s["binding"]
	_check("real export: record resolves to Geralt", b.is_bound and b.identity.get("record_ref") == "proposed.char.geralt" and b.identity.get("title") == "Geralt")
	_check("real export: entity id stays unresolved", b.identity.get("entity_id") == null and str(b.identity.get("entity_id_status")).begins_with("unresolved"))
	var hp: Dictionary = b.design_stats.get("stats_max_hp", {})
	_check("real export: unassigned statistics stay unassigned (nothing invented)",
		hp.get("value") == null and hp.get("status") == "unassigned" and hp.get("basis") == "design"
		and b.design_stats.get("stats_max_mp", {}).get("status") == "unassigned")
	_check("real export: identity, design stats and visuals are separate dictionaries",
		not b.identity.has("stats_max_hp") and not b.identity.has("asset_sprite_idle") and not b.design_stats.has("title")
		and b.visual_assignment.has("roles"))
	_check("real export: inventory is not populated from the Codex", (s["player"].get_node("Inventory") as Inventory).items.is_empty())
	var idle_ref = b.visual_assignment.get("roles", {}).get("asset_sprite_idle", {}).get("ref")
	if idle_ref == null:
		_check("real export: no sprite assignment keeps the scene's textures", _textures_are(s, SCENE_DEFAULT))
	else:
		_check("real export: SpriteActor idle texture follows the Codex assignment %s" % idle_ref,
			s["actor"].idle_texture.resource_path == "res://" + str(idle_ref).split(":", true, 1)[1])
	await _despawn(s)


func _check_variant(name: String) -> void:
	if not _args.has(name):
		_blocked_check("variant %s" % name)
		return
	var s := await _spawn(_args[name])
	_check("variant %s: binding outcome and SpriteActor textures as expected" % name, s["binding"].is_bound and _expected(name, s))
	await _despawn(s)


func _expected(name: String, s: Dictionary) -> bool:
	var va: Dictionary = s["binding"].visual_assignment
	match name:
		"set1":
			return _textures_are(s, SET1) and str(va["outcome"]).begins_with("applied 3")
		"set2":
			return _textures_are(s, SET2) and str(va["outcome"]).begins_with("applied 3")
		"unassigned":
			return _textures_are(s, SCENE_DEFAULT) and "no sprite roles" in str(va["outcome"])
		"invalid":
			return _textures_are(s, SCENE_DEFAULT) and "invalid" in str(va["outcome"]) \
				and va["roles"]["asset_sprite_run"]["state"] == "invalid"
	return false


func _check_rejected_export() -> void:
	if not _args.has("rejected"):
		_blocked_check("rejected export")
		return
	var s := await _spawn(_args["rejected"])
	_check("export that failed Codex validation is refused and visuals preserved",
		not s["binding"].is_bound and "validation" in s["binding"].last_error and _textures_are(s, SCENE_DEFAULT))
	await _despawn(s)


func _check_missing_file_and_record() -> void:
	var s := await _spawn("/nonexistent/codex_export.json")
	_check("missing export file fails safely, visuals preserved", not s["binding"].is_bound and _textures_are(s, SCENE_DEFAULT))
	await _despawn(s)
	s = await _spawn(REAL_EXPORT, "proposed.char.no_such_record")
	_check("unknown record fails safely, visuals preserved", not s["binding"].is_bound and _textures_are(s, SCENE_DEFAULT))
	await _despawn(s)


func _check_movement_and_animation() -> void:
	var path: String = _args.get("set2", REAL_EXPORT)
	var s := await _spawn(path)
	var player: GridActor = s["player"]
	var actor: SpriteActor = s["actor"]
	player.move_duration = 0.3
	var origin := player.global_position
	var accepted := false
	for dir in [Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1)]:
		if player.request_move(dir):
			accepted = true
			break
	for i in range(3):
		await process_frame
	var running_ok := actor.sprite.texture == actor.run_texture and actor.sprite.hframes == actor.run_hframes
	for i in range(120):
		if not player.is_moving:
			break
		await physics_frame
	for i in range(3):
		await process_frame
	_check("movement still works with a Codex-bound character", accepted and not player.global_position.is_equal_approx(origin))
	_check("run animation uses the bound run texture while moving", running_ok)
	_check("idle animation returns to the bound idle texture after moving",
		actor.sprite.texture == actor.idle_texture and actor.sprite.hframes == actor.idle_hframes)
	await _despawn(s)
