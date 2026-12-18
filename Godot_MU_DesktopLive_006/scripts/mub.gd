## Reader for .mub files written by _analysis/mub.py (MUB2: json header, zlib geometry/animation blob, texture blob).
## Vertices are stored in MU space of the bone they are bound to (skinned meshes use identity binds).
class_name Mub
extends RefCounted

var js: Dictionary
var geo: PackedByteArray
var tex_blob: PackedByteArray
var _textures := {}
var _actions := {}


static func open(path: String) -> Mub:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot open " + path)
		return null
	var m := Mub.new()
	var magic := f.get_buffer(4).get_string_from_ascii()
	assert(magic == "MUB2", "bad mub " + path)
	var n := f.get_32()
	m.js = JSON.parse_string(f.get_buffer(n).get_string_from_utf8())
	var g: Array = m.js["geo"]
	var zbuf := f.get_buffer(int(g[0]))
	m.geo = zbuf.decompress(int(g[1]), FileAccess.COMPRESSION_DEFLATE) if int(g[1]) > 0 else PackedByteArray()
	m.tex_blob = f.get_buffer(f.get_length() - f.get_position())
	return m


func bone_count() -> int:
	return js.get("bones", []).size()


## Build a Skeleton3D with rest = first key of `rest_action`.
func build_skeleton(rest_action: int) -> Skeleton3D:
	var sk := Skeleton3D.new()
	var bones: Array = js["bones"]
	for b in bones.size():
		var bn: String = bones[b]["name"]
		if sk.find_bone(bn) >= 0:   # 3ds Max helpers can repeat a name ("Particle View 01" in Darkangel Scepter)
			bn = "%s_%d" % [bn, b]
		sk.add_bone(bn)
	for b in bones.size():
		var p := int(bones[b]["parent"])
		if p >= 0 and p < b:
			sk.set_bone_parent(b, p)
	var a := action(rest_action)
	if a.is_empty():
		a = action(int(js["actions"].keys()[0]))
	for b in bones.size():
		sk.set_bone_rest(b, Transform3D(Basis(a["rot"][b]), a["pos"][b]))
	sk.reset_bone_poses()
	return sk


func has_action(id: int) -> bool:
	return js.get("actions", {}).has(str(id))


## {keys, pos: PackedVector3Array[keys*nb], rot: Array[Quaternion]} decoded on demand and cached.
func action(id: int) -> Dictionary:
	if _actions.has(id):
		return _actions[id]
	var acts: Dictionary = js.get("actions", {})
	if not acts.has(str(id)):
		return {}
	var e: Dictionary = acts[str(id)]
	var nk := int(e["keys"])
	var nb := bone_count()
	var off := int(e["off"])
	var pos := PackedVector3Array()
	var rot: Array[Quaternion] = []
	pos.resize(nk * nb)
	rot.resize(nk * nb)
	var k := 0
	for i in nk * nb:
		var o := off + i * 16
		pos[k] = Vector3(geo.decode_half(o), geo.decode_half(o + 2), geo.decode_half(o + 4))
		rot[k] = Quaternion(geo.decode_s16(o + 8) / 32767.0, geo.decode_s16(o + 10) / 32767.0,
				geo.decode_s16(o + 12) / 32767.0, geo.decode_s16(o + 14) / 32767.0).normalized()
		k += 1
	var d := {"keys": nk, "pos": pos, "rot": rot}
	_actions[id] = d
	return d


func texture(i: int) -> Texture2D:
	if i < 0:
		return null
	if _textures.has(i):
		return _textures[i]
	var t: Dictionary = js["textures"][i]
	var bytes := tex_blob.slice(int(t["off"]), int(t["off"]) + int(t["len"]))
	var img := Image.new()
	match String(t["fmt"]):
		"jpg": img.load_jpg_from_buffer(bytes)
		"png": img.load_png_from_buffer(bytes)
		"webp": img.load_webp_from_buffer(bytes)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[i] = tex
	return tex


## -> Array of {mesh: ArrayMesh, blend: String, tex: Texture2D, texname: String, index: int}
func build_meshes(skinned: bool) -> Array:
	var out := []
	var mi := 0
	for e in js["meshes"]:
		var n := int(e["n"])
		var fp := geo.slice(int(e["pos"]), int(e["pos"]) + n * 12).to_float32_array()
		var fn := geo.slice(int(e["nrm"]), int(e["nrm"]) + n * 12).to_float32_array()
		var fu := geo.slice(int(e["uv"]), int(e["uv"]) + n * 8).to_float32_array()
		var idx := geo.slice(int(e["idx"]), int(e["idx"]) + int(e["ni"]) * 4).to_int32_array()
		var v := PackedVector3Array(); v.resize(n)
		var nr := PackedVector3Array(); nr.resize(n)
		var uv := PackedVector2Array(); uv.resize(n)
		for i in n:
			v[i] = Vector3(fp[i * 3], fp[i * 3 + 1], fp[i * 3 + 2])
			nr[i] = Vector3(fn[i * 3], fn[i * 3 + 1], fn[i * 3 + 2])
			uv[i] = Vector2(fu[i * 2], fu[i * 2 + 1])
		# MU winding is clockwise for front faces in its GL setup; Godot culls none for MU materials anyway
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = nr
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_INDEX] = idx
		var bi := PackedInt32Array()
		if skinned and e.has("bone"):
			bi = geo.slice(int(e["bone"]), int(e["bone"]) + n * 4).to_int32_array()
			var bones := PackedInt32Array(); bones.resize(n * 4)
			var w := PackedFloat32Array(); w.resize(n * 4)
			for i in n:
				bones[i * 4] = bi[i]
				w[i * 4] = 1.0
			arr[Mesh.ARRAY_BONES] = bones
			arr[Mesh.ARRAY_WEIGHTS] = w
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.set_meta("mu_src", [v, bi])   # CPU copy of the vertices (+ bone per vertex if skinned): posed bounds (pet_showcase)
		out.append({"mesh": mesh, "blend": e["blend"], "tex": texture(int(e["tex"])), "texname": e["texname"], "index": mi,
				"frames": e.get("frames", null), "fps": float(e.get("fps", 0.0)),
				"frame_count": int(e.get("frame_count", 0)), "scroll": e.get("scroll", null)})
		mi += 1
	return out
