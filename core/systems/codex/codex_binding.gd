# codex_binding.gd
# Godot version: 4.6.1
#
# Binds the existing Player to ONE record of the unified Codex export
# (codex_export.json, contract codex.export.v0-prototype). Read-only consumer:
# it never writes the export and never changes movement, input, camera or rooms.
#
# Three things stay separate:
#   identity          who the record is: record_ref, title, aliases, document ref,
#                     and entity_id, which stays unresolved (only EngAInOS mints it).
#   design_stats      gameplay design values (stats_*, spells). Reported exactly as
#                     the Codex has them; nothing is invented. This project has no
#                     stats system, so nothing is applied.
#   visual_assignment sprite textures for SpriteActor's idle/run/jump roles. Applied
#                     only when EVERY assigned role resolves to a compatible texture;
#                     otherwise the scene's existing working textures stay untouched.
#
# Optional profile channels (fields named after what this project's working character
# consumes). Each channel is all-or-nothing over the fields the record declares;
# fields the record leaves out keep the scene's own values, so a minimal record still binds:
#   physical          physical_collision_radius / _height -> the CapsuleShape3D
#   movement          movement_step_distance / _move_duration / _allow_diagonal /
#                     _max_step_height -> the GridActor
#   actions           declared action names, checked against what the scene supports
#   runtime_binding   runtime_scene "<pack>:<path>.tscn", checked against the scene this
#                     binding actually lives in
# A channel value needs basis design or world_fact (the compiler enforces evidence for world_fact).
#
# Inventory is deliberately NOT populated: historical possession in the Codex is a
# world fact, not live gameplay inventory.
#
# Scene placement: must be the FIRST child of Player so _ready() runs before
# SpriteActor._ready(), which is where SpriteActor first reads its textures.
extends Node
class_name CodexBinding

signal bound(record_ref: String)
signal binding_failed(reason: String)

const CONTRACT := "codex.export.v0-prototype"
## Codex asset references are "<pack>:<path relative to the pack root>".
## This project is registered as the "godot-dream" pack; its root is res://.
const ASSET_PACK := "godot-dream"
const ASSET_DIR_PREFIX := "core/assets/"
## Codex sprite-role field -> [SpriteActor texture property, SpriteActor hframes property]
const SPRITE_ROLES := {
	"asset_sprite_idle": ["idle_texture", "idle_hframes"],
	"asset_sprite_run": ["run_texture", "run_hframes"],
	"asset_sprite_jump": ["jump_texture", "jump_hframes"],
}

@export_global_file("*.json") var codex_export_path := "/mnt/data-drive/Ob-Scene-EngAIn/unified-codex-prototype/out/codex_export.json"
@export var record_ref := "proposed.char.geralt"
@export var sprite_actor_path: NodePath = ^"../VisualRoot/SpriteActor"
@export var report_to_feedback := true
@export var collision_shape_path: NodePath = ^"../CollisionShape3D"

var identity: Dictionary = {}
var design_stats: Dictionary = {}
var visual_assignment: Dictionary = {}
var physical: Dictionary = {}
var movement: Dictionary = {}
var actions: Dictionary = {}
var runtime_binding: Dictionary = {}
var is_bound := false
var last_error := ""


func _ready() -> void:
	bind()


## Reads the export and binds the record. Safe to call again (e.g. after a recompile).
func bind() -> bool:
	is_bound = false
	identity = {}
	design_stats = {}
	visual_assignment = {}
	physical = {}
	movement = {}
	actions = {}
	runtime_binding = {}
	last_error = ""

	var data = _read_export()
	if data == null:
		return _fail(last_error)
	var record := _find_record(data)
	if record.is_empty():
		return _fail("record %s not found in Codex export" % record_ref)
	if record.get("category") != "character":
		return _fail("record %s is a %s, not a character" % [record_ref, str(record.get("category"))])

	var props: Dictionary = record.get("properties", {})
	var entity_id = record.get("entity_id")
	identity = {
		"record_ref": record_ref,
		"title": str(record.get("title", "")),
		"aliases": props.get("aliases", []) if props.get("aliases") is Array else [],
		"document_ref": record.get("document_ref", {}),
		"entity_id": entity_id,
		"entity_id_status": "unresolved (minted only by EngAInOS)" if entity_id == null else "present",
		"faction": props.get("faction"),
	}
	design_stats = _design_stats(props)
	visual_assignment = _apply_visuals(props)
	physical = _apply_physical(props)
	movement = _apply_movement(props)
	actions = _check_actions(props)
	runtime_binding = _check_runtime_scene(props)
	is_bound = true
	_report("Codex: bound %s [%s] · entity id %s · stats %s · sprites: %s · physical: %s · movement: %s · actions: %s · runtime: %s" % [
		identity["title"], record_ref,
		"unresolved" if entity_id == null else str(entity_id),
		_stats_summary(), visual_assignment.get("outcome", "unchanged"),
		physical["outcome"], movement["outcome"], actions["outcome"], runtime_binding["outcome"]])
	bound.emit(record_ref)
	return true


func _read_export():
	if not FileAccess.file_exists(codex_export_path):
		last_error = "Codex export not found: %s" % codex_export_path
		return null
	var text := FileAccess.get_file_as_string(codex_export_path)
	if text.is_empty():
		last_error = "Codex export unreadable (%s): %s" % [error_string(FileAccess.get_open_error()), codex_export_path]
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		last_error = "Codex export is not valid JSON (line %d): %s" % [json.get_error_line(), json.get_error_message()]
		return null
	var data = json.data
	if not (data is Dictionary):
		last_error = "Codex export is not a JSON object"
		return null
	if data.get("contract") != CONTRACT:
		last_error = "unsupported Codex contract %s (expected %s)" % [str(data.get("contract")), CONTRACT]
		return null
	var validation = data.get("validation", {})
	if not (validation is Dictionary) or validation.get("ok") != true:
		last_error = "Codex export failed validation; refusing to bind"
		return null
	return data


func _find_record(data: Dictionary) -> Dictionary:
	for r in data.get("records", []):
		if r is Dictionary and r.get("record_ref") == record_ref:
			return r
	return {}


func _design_stats(props: Dictionary) -> Dictionary:
	var out := {}
	for key in props.keys():
		var k := str(key)
		if (k.begins_with("stats_") or k == "spells") and not k.ends_with("_basis") and not k.ends_with("_note"):
			var v = props[key]
			out[k] = {"value": v, "basis": props.get(k + "_basis"), "status": "unassigned" if v == null else "assigned"}
	return out


func _stats_summary() -> String:
	var assigned := 0
	for k in design_stats:
		if design_stats[k]["status"] == "assigned":
			assigned += 1
	return "%d/%d assigned" % [assigned, design_stats.size()]


## Resolves every assigned sprite role first; applies them only if all are valid.
func _apply_visuals(props: Dictionary) -> Dictionary:
	var result := {"roles": {}, "status": props.get("asset_assignment_status"), "outcome": "unchanged"}
	var actor := get_node_or_null(sprite_actor_path) as SpriteActor
	if actor == null:
		result["outcome"] = "unchanged (no SpriteActor at %s)" % sprite_actor_path
		return result

	var resolved := {}
	var any_assigned := false
	var any_invalid := false
	for field in SPRITE_ROLES:
		var ref = props.get(field)
		if ref == null or str(ref).is_empty():
			result["roles"][field] = {"ref": null, "state": "unassigned"}
			continue
		any_assigned = true
		var r := _resolve_texture(str(ref), props.get(field + "_basis"), actor, SPRITE_ROLES[field][1])
		result["roles"][field] = r
		if r["state"] == "valid":
			resolved[field] = r["texture"]
		else:
			any_invalid = true

	if not any_assigned:
		result["outcome"] = "unchanged (no sprite roles assigned in Codex)"
	elif any_invalid:
		result["outcome"] = "unchanged (invalid assignment kept existing visuals)"
		push_warning("CodexBinding: invalid sprite assignment for %s; existing visuals kept: %s" % [record_ref, str(result["roles"])])
	else:
		for field in resolved:
			actor.set(SPRITE_ROLES[field][0], resolved[field])
		result["outcome"] = "applied %d role(s) (temporary design assignment)" % resolved.size()
	return result


func _resolve_texture(ref: String, basis, actor: SpriteActor, hframes_property: String) -> Dictionary:
	var out := {"ref": ref, "state": "invalid", "detail": ""}
	if basis != "design":
		out["detail"] = "asset assignments must be design (basis: design)"
		return out
	var prefix := ASSET_PACK + ":"
	if not ref.begins_with(prefix):
		out["detail"] = "not in asset pack %s" % ASSET_PACK
		return out
	var rel := ref.substr(prefix.length())
	if not rel.begins_with(ASSET_DIR_PREFIX) or ".." in rel.split("/") or not rel.ends_with(".png"):
		out["detail"] = "path outside %s or not a .png" % ASSET_DIR_PREFIX
		return out
	var path := "res://" + rel
	if not ResourceLoader.exists(path, "Texture2D"):
		out["detail"] = "texture not found: %s" % path
		return out
	var tex := load(path) as Texture2D
	if tex == null:
		out["detail"] = "not a Texture2D: %s" % path
		return out
	var hframes: int = actor.get(hframes_property)
	if tex.get_height() % actor.vframes != 0 or tex.get_width() % hframes != 0:
		out["detail"] = "layout %dx%d does not divide into %d cols x %d rows" % [tex.get_width(), tex.get_height(), hframes, actor.vframes]
		return out
	out["state"] = "valid"
	out["path"] = path
	out["texture"] = tex
	return out


## Collects the declared fields of one channel; returns {fields, invalid} where invalid
## lists "<field>: <why>". `checks` maps field -> Callable(value) -> String ("" = valid).
func _declared(props: Dictionary, checks: Dictionary) -> Dictionary:
	var fields := {}
	var invalid: Array[String] = []
	for field in checks:
		var v = props.get(field)
		if v == null:
			continue
		var basis = props.get(field + "_basis")
		var why: String = "basis must be design or world_fact" if not (basis in ["design", "world_fact"]) else checks[field].call(v)
		if why.is_empty():
			fields[field] = v
		else:
			invalid.append("%s: %s" % [field, why])
	return {"fields": fields, "invalid": invalid}


func _positive(v) -> String:
	return "" if (v is float or v is int) and is_finite(float(v)) and float(v) > 0.0 else "must be a positive number"


func _apply_physical(props: Dictionary) -> Dictionary:
	var d := _declared(props, {"physical_collision_radius": _positive, "physical_collision_height": _positive})
	var out := {"fields": d["fields"], "invalid": d["invalid"], "outcome": "unchanged (not declared)"}
	if d["fields"].is_empty() and d["invalid"].is_empty():
		return out
	var holder := get_node_or_null(collision_shape_path) as CollisionShape3D
	var capsule := holder.shape as CapsuleShape3D if holder != null else null
	if capsule == null:
		out["outcome"] = "unchanged (no CapsuleShape3D at %s)" % collision_shape_path
		return out
	var radius := float(d["fields"].get("physical_collision_radius", capsule.radius))
	var height := float(d["fields"].get("physical_collision_height", capsule.height))
	if d["invalid"].is_empty() and height < 2.0 * radius:
		d["invalid"].append("physical_collision_height: %s is less than twice the radius %s" % [height, radius])
	if not d["invalid"].is_empty():
		out["outcome"] = "unchanged (invalid: %s)" % ", ".join(d["invalid"])
		push_warning("CodexBinding: %s physical channel refused: %s" % [record_ref, out["invalid"]])
		return out
	capsule.radius = radius
	capsule.height = height
	holder.position.y = height / 2.0  # capsule base stays on the actor's ground point
	out["outcome"] = "applied %d field(s)" % d["fields"].size()
	return out


func _apply_movement(props: Dictionary) -> Dictionary:
	var d := _declared(props, {
		"movement_step_distance": _positive,
		"movement_move_duration": func(v): return "" if (v is float or v is int) and float(v) >= 0.02 and float(v) <= 1.0 else "must be a number from 0.02 to 1.0",
		"movement_allow_diagonal": func(v): return "" if v is bool else "must be true or false",
		"movement_max_step_height": func(v): return "" if (v is float or v is int) and is_finite(float(v)) and float(v) >= 0.0 else "must be a number >= 0",
	})
	var out := {"fields": d["fields"], "invalid": d["invalid"], "outcome": "unchanged (not declared)"}
	if d["fields"].is_empty() and d["invalid"].is_empty():
		return out
	var actor := get_parent() as GridActor
	if actor == null:
		out["outcome"] = "unchanged (parent is not a GridActor)"
		return out
	if not d["invalid"].is_empty():
		out["outcome"] = "unchanged (invalid: %s)" % ", ".join(d["invalid"])
		push_warning("CodexBinding: %s movement channel refused: %s" % [record_ref, out["invalid"]])
		return out
	for field in d["fields"]:
		actor.set(str(field).trim_prefix("movement_"), d["fields"][field])
	out["outcome"] = "applied %d field(s)" % d["fields"].size()
	return out


## What this scene can actually do, by the capabilities it is built from.
func _supported_actions() -> Dictionary:
	var actor := get_parent()
	return {
		"move": actor != null and actor.has_method("request_move"),
		"jump": actor != null and actor.has_method("request_jump_step"),
		"carry": actor != null and actor.get_node_or_null("Inventory") is Inventory,
	}


func _check_actions(props: Dictionary) -> Dictionary:
	var supported := _supported_actions()
	var declared = props.get("actions")
	var out := {"declared": [], "supported": supported, "unsupported": [], "outcome": "not declared"}
	if declared == null:
		return out
	if not (declared is Array):
		out["outcome"] = "invalid (actions must be a list)"
		return out
	for a in declared:
		out["declared"].append(str(a))
		if not supported.get(str(a), false):
			out["unsupported"].append(str(a))
	out["outcome"] = "all %d supported" % declared.size() if out["unsupported"].is_empty() \
		else "unsupported by this scene: %s" % ", ".join(out["unsupported"])
	return out


func _check_runtime_scene(props: Dictionary) -> Dictionary:
	var actual := get_parent().scene_file_path if get_parent() != null else ""
	var ref = props.get("runtime_scene")
	var out := {"ref": ref, "scene": actual, "outcome": "not declared"}
	if ref == null:
		return out
	var prefix := ASSET_PACK + ":"
	var declared := "res://" + str(ref).substr(prefix.length()) if str(ref).begins_with(prefix) else ""
	out["outcome"] = "matched" if not declared.is_empty() and declared == actual \
		else "mismatch (record names %s, this binding lives in %s)" % [str(ref), actual if not actual.is_empty() else "an unsaved scene"]
	return out


func _fail(reason: String) -> bool:
	last_error = reason
	push_warning("CodexBinding: " + reason)
	_report("Codex binding failed: %s (existing character kept)" % reason)
	binding_failed.emit(reason)
	return false


func _report(text: String) -> void:
	print(text)
	if not report_to_feedback:
		return
	var feedback := get_node_or_null("/root/GameFeedback")
	if feedback != null and feedback.has_method("show_message"):
		feedback.show_message(text)
