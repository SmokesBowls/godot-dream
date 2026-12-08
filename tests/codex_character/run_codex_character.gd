# run_codex_character.gd
# Godot version: 4.6.1
#
# Headless checks for the reusable Codex character (core/characters/codex_character.tscn):
# one Codex profile, instantiated in two different environments (room_a, room_b) at once,
# keeps one identity and the same capabilities in both, and still moves in both.
#
# Exports come from the Codex compiler; the driver
#   /mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/integration/godot_dream/run_character_workflow.py
# compiles them from vault copies and runs:
#   godot --headless --path . -s res://tests/codex_character/run_codex_character.gd -- \
#     --export-profile=<json> --export-plugins=<json> --export-invalid=<json>
#   profile  Geralt with every channel declared in plain frontmatter (no plugins)
#   plugins  the same note, also carrying Sheetsmith / Windrose blocks in its body
#   invalid  the profile with physical_collision_radius = -1
# Without args only the real-export (minimal record) checks run; the rest are BLOCKED.

extends SceneTree

const CHARACTER_SCENE := "res://core/characters/codex_character.tscn"
const SHELL_SCENE := "res://core/akashic.tscn"
const ROOM_A := "res://core/scenes/world/room_a.tscn"
const ROOM_B := "res://core/scenes/world/room_b.tscn"
const REAL_EXPORT := "/mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/out/codex_export.json"
const RECORD := "proposed.char.geralt"
# The profile values run_character_workflow.py writes (kept equal by hand; the driver prints them).
const PROFILE := {"radius": 0.35, "height": 1.8, "step_distance": 0.5, "move_duration": 0.25,
	"allow_diagonal": false, "max_step_height": 0.6}
# The character scene's own values (codex_character.tscn and grid_actor.gd defaults).
const SCENE_DEFAULT := {"radius": 0.4, "height": 1.6, "move_duration": 0.18, "allow_diagonal": true}

var _pass := 0
var _fail := 0
var _blocked := 0
var _args := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("=== CODEX CHARACTER -- one profile, two environments ===")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--export-") and "=" in a:
			var kv := a.substr(9).split("=", true, 1)
			_args[kv[0]] = kv[1]

	await _check_minimal_record()
	await _check_two_environments()
	await _check_plugins_equivalent()
	await _check_invalid_channel()
	await _check_shell_uses_character_scene()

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


## Instantiates a room at `offset` and one character bound to `export_path`, placed at `entrance_id`.
func _spawn_in_room(room_path: String, entrance_id: StringName, export_path: String, offset: Vector3) -> Dictionary:
	var room: Node3D = (load(room_path) as PackedScene).instantiate()  # untyped: WorldRoom pulls autoload-dependent scripts into compile
	room.position = offset
	root.add_child(room)
	var character := (load(CHARACTER_SCENE) as PackedScene).instantiate() as GridActor
	var binding := character.get_node("CodexBinding") as CodexBinding
	binding.codex_export_path = export_path
	binding.record_ref = RECORD
	binding.report_to_feedback = false
	var sprite := character.get_node("VisualRoot/SpriteActor") as SpriteActor
	sprite.actor = character
	(character.get_node("VisualRoot/GroundShadow") as GroundShadow).actor = character
	room.add_child(character)
	var entrance = room.find_entrance(entrance_id)
	character.place_at_world_transform(room.global_transform * room.relative_entrance_transform(entrance))
	await process_frame
	await physics_frame
	return {"room": room, "character": character, "binding": binding,
		"capsule": (character.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D}


func _free(spawns: Array) -> void:
	for s in spawns:
		s["room"].queue_free()
	await process_frame


func _moves(character: GridActor) -> bool:
	var origin := character.global_position
	var accepted := false
	for dir in [Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1)]:
		if character.request_move(dir):
			accepted = true
			break
	for i in range(120):
		if not character.is_moving:
			break
		await physics_frame
	return accepted and not character.global_position.is_equal_approx(origin)


## The parts of a binding that make up the character's identity and capabilities.
func _summary(b: CodexBinding) -> Dictionary:
	return {"identity": b.identity, "physical": b.physical.get("fields"), "movement": b.movement.get("fields"),
		"actions": b.actions.get("declared"), "supported": b.actions.get("supported"),
		"runtime": b.runtime_binding.get("outcome"), "stats": b.design_stats}


func _check_minimal_record() -> void:
	var s := await _spawn_in_room(ROOM_A, &"start_entrance", REAL_EXPORT, Vector3.ZERO)
	var b: CodexBinding = s["binding"]
	var c: GridActor = s["character"]
	_check("minimal record: a profile without channels still binds", b.is_bound and b.identity.get("title") == "Geralt")
	_check("minimal record: undeclared channels keep the scene's own values",
		b.physical.get("outcome") == "unchanged (not declared)" and b.movement.get("outcome") == "unchanged (not declared)"
		and is_equal_approx(s["capsule"].radius, SCENE_DEFAULT["radius"]) and is_equal_approx(s["capsule"].height, SCENE_DEFAULT["height"])
		and is_equal_approx(c.move_duration, SCENE_DEFAULT["move_duration"]) and c.allow_diagonal == SCENE_DEFAULT["allow_diagonal"])
	_check("minimal record: scene capabilities are still reported (move, jump, carry)",
		b.actions.get("supported") == {"move": true, "jump": true, "carry": true} and b.actions.get("outcome") == "not declared")
	_check("minimal record: character moves", await _moves(c))
	await _free([s])


func _check_two_environments() -> void:
	if not _args.has("profile"):
		_blocked_check("two environments with a complete profile")
		return
	var a := await _spawn_in_room(ROOM_A, &"start_entrance", _args["profile"], Vector3.ZERO)
	var b := await _spawn_in_room(ROOM_B, &"west_entrance", _args["profile"], Vector3(100, 0, 0))
	var ba: CodexBinding = a["binding"]
	var bb: CodexBinding = b["binding"]
	_check("two environments: both instances bind the same record",
		ba.is_bound and bb.is_bound and ba.identity.get("record_ref") == RECORD and bb.identity.get("record_ref") == RECORD)
	_check("two environments: identity and capabilities are identical",
		JSON.stringify(_summary(ba), "", true) == JSON.stringify(_summary(bb), "", true))
	_check("two environments: they really are two characters in two rooms",
		a["character"] != b["character"] and a["character"].get_parent().room_id == &"room_a" and b["character"].get_parent().room_id == &"room_b")
	for s in [a, b]:
		var c: GridActor = s["character"]
		var room := str(c.get_parent().room_id)
		_check("%s: physical channel applied (radius %s, height %s)" % [room, PROFILE["radius"], PROFILE["height"]],
			is_equal_approx(s["capsule"].radius, PROFILE["radius"]) and is_equal_approx(s["capsule"].height, PROFILE["height"])
			and is_equal_approx((c.get_node("CollisionShape3D") as Node3D).position.y, PROFILE["height"] / 2.0))
		_check("%s: movement channel applied" % room,
			is_equal_approx(c.step_distance, PROFILE["step_distance"]) and is_equal_approx(c.move_duration, PROFILE["move_duration"])
			and c.allow_diagonal == PROFILE["allow_diagonal"] and is_equal_approx(c.max_step_height, PROFILE["max_step_height"]))
		_check("%s: declared actions all supported, runtime scene matched" % room,
			s["binding"].actions.get("outcome") == "all 3 supported" and s["binding"].runtime_binding.get("outcome") == "matched")
		_check("%s: character moves" % room, await _moves(c))
	_check("two environments: each instance has its own collision shape",
		a["capsule"] != b["capsule"])
	await _free([a, b])


func _check_plugins_equivalent() -> void:
	if not _args.has("profile") or not _args.has("plugins"):
		_blocked_check("plugin-annotated note binds like the plain note")
		return
	var plain := await _spawn_in_room(ROOM_A, &"start_entrance", _args["profile"], Vector3.ZERO)
	var annotated := await _spawn_in_room(ROOM_B, &"west_entrance", _args["plugins"], Vector3(100, 0, 0))
	var sp := _summary(plain["binding"]).duplicate(true)
	var sa := _summary(annotated["binding"]).duplicate(true)
	# The plugin blocks change the note's bytes, so its content hash must differ; the note itself is the same.
	var hashes_differ: bool = sp["identity"]["document_ref"].get("sha256") != sa["identity"]["document_ref"].get("sha256")
	for s in [sp, sa]:
		s["identity"]["document_ref"] = s["identity"]["document_ref"].get("path")
	_check("plugins: a note carrying plugin blocks binds to the same character (same note path; content hash differs as it should)",
		annotated["binding"].is_bound and hashes_differ and JSON.stringify(sp, "", true) == JSON.stringify(sa, "", true))
	await _free([plain, annotated])


func _check_invalid_channel() -> void:
	if not _args.has("invalid"):
		_blocked_check("invalid physical channel")
		return
	var s := await _spawn_in_room(ROOM_A, &"start_entrance", _args["invalid"], Vector3.ZERO)
	var b: CodexBinding = s["binding"]
	_check("invalid channel: physical refused as a whole, scene shape kept",
		b.is_bound and str(b.physical.get("outcome")).begins_with("unchanged (invalid")
		and is_equal_approx(s["capsule"].radius, SCENE_DEFAULT["radius"]) and is_equal_approx(s["capsule"].height, SCENE_DEFAULT["height"]))
	_check("invalid channel: other channels still apply (movement)",
		str(b.movement.get("outcome")).begins_with("applied") and is_equal_approx(s["character"].move_duration, PROFILE["move_duration"]))
	await _free([s])


func _check_shell_uses_character_scene() -> void:
	var path: String = _args.get("profile", REAL_EXPORT)
	var shell := (load(SHELL_SCENE) as PackedScene).instantiate()
	var binding := shell.get_node("Player/CodexBinding") as CodexBinding
	binding.codex_export_path = path
	binding.report_to_feedback = false
	root.add_child(shell)
	await process_frame
	var player := shell.get_node("Player")
	_check("game shell: Player is an instance of the reusable character scene, plus PlayerInput",
		player.scene_file_path == CHARACTER_SCENE and player.get_node_or_null("PlayerInput") is GridActorPlayerInput and binding.is_bound)
	if _args.has("profile"):
		_check("game shell: runtime scene matched there too", binding.runtime_binding.get("outcome") == "matched")
	shell.queue_free()
	await process_frame
