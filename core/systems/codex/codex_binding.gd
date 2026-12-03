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

@export_global_file("*.json") var codex_export_path := "/mnt/data-drive/unified-codex-prototype/out/codex_export.json"
@export var record_ref := "proposed.char.geralt"
@export var sprite_actor_path: NodePath = ^"../VisualRoot/SpriteActor"
@export var report_to_feedback := true

var identity: Dictionary = {}
var design_stats: Dictionary = {}
var visual_assignment: Dictionary = {}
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
	}
	design_stats = _design_stats(props)
	visual_assignment = _apply_visuals(props)
	is_bound = true
	_report("Codex: bound %s [%s] · entity id %s · stats %s · sprites: %s" % [
		identity["title"], record_ref,
		"unresolved" if entity_id == null else str(entity_id),
		_stats_summary(), visual_assignment.get("outcome", "unchanged")])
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
