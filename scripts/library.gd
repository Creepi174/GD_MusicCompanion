class_name Library
extends RefCounted
## The "library list": every known song file + its tags. Persisted by main.gd.

signal changed
signal songs_removed(paths: Array)
signal scan_progress(found: int)
signal scan_finished(added: int)

const EXTENSIONS := ["mp3", "ogg", "wav"]
const LENGTH_TOLERANCE := 3.0      # seconds: songs whose length differs more are not duplicates

var songs: Array = []          # ordered file paths
var meta: Dictionary = {}      # path -> {title, artist, album, dur, q, size, cover}
var folders: Array = []        # folders that were scanned (for "Rescan")
var hide_duplicates := false
var busy := false

var _pending: Array = []
var _last_yield := 0
var _unique: Array = []
var _unique_dirty := true

static var _non_alnum: RegEx
static var _track_prefix: RegEx


static func is_supported(path: String) -> bool:
	return EXTENSIONS.has(path.get_extension().to_lower())


static func normalize(path: String) -> String:
	return path.replace("\\", "/")


func display_name(path: String) -> String:
	var m: Dictionary = meta.get(path, {})
	var title: String = m.get("title", path.get_file().get_basename())
	var artist: String = m.get("artist", "")
	return "%s — %s" % [artist, title] if artist != "" else title


# ================================================================ scanning

## Accepts files and/or folders (folders are scanned recursively). Non-blocking:
## yields to the engine regularly so the UI stays responsive.
## Also fills in missing info (length, quality) for songs saved by older versions.
func add_paths(paths: Array) -> void:
	for p in paths:
		_pending.append(normalize(str(p)))
	if busy:
		return
	busy = true
	_last_yield = Time.get_ticks_msec()
	var found := 0
	var added := 0
	while true:
		while not _pending.is_empty():
			var p: String = _pending.pop_front()
			var files: Array = []
			if DirAccess.dir_exists_absolute(p):
				if not folders.has(p):
					folders.append(p)
				_collect(p, files)
			elif is_supported(p) and FileAccess.file_exists(p):
				files.append(p)
			for f in files:
				found += 1
				if not meta.has(f):
					meta[f] = TagReader.read_info(f)
					songs.append(f)
					added += 1
				await _tick(found)
		var todo: Array = []
		for s in songs:
			if not meta[s].has("q"):
				todo.append(s)
		if todo.is_empty() and _pending.is_empty():
			break
		for s in todo:
			if meta.has(s):
				meta[s] = TagReader.read_info(s)
			found += 1
			await _tick(found)
	_sort()
	_unique_dirty = true
	busy = false
	changed.emit()
	scan_finished.emit(added)


func remove_paths(paths: Array) -> void:
	if paths.is_empty():
		return
	var gone := {}
	for p in paths:
		gone[p] = true
	var keep: Array = []
	for s in songs:
		if not gone.has(s):
			keep.append(s)
	songs = keep
	for p in paths:
		meta.erase(p)
	_unique_dirty = true
	songs_removed.emit(paths)
	changed.emit()


func prune_missing() -> void:
	var missing: Array = []
	for s in songs:
		if not FileAccess.file_exists(s):
			missing.append(s)
	remove_paths(missing)


func to_dict() -> Dictionary:
	return {"songs": songs, "meta": meta, "folders": folders, "hide_duplicates": hide_duplicates}


func from_dict(d: Dictionary) -> void:
	songs = []
	meta = {}
	folders = d.get("folders", [])
	hide_duplicates = bool(d.get("hide_duplicates", false))
	var m: Dictionary = d.get("meta", {})
	for p in d.get("songs", []):
		if FileAccess.file_exists(p):
			songs.append(p)
			meta[p] = m.get(p, {"title": p.get_file().get_basename(), "artist": "", "album": ""})
	_unique_dirty = true


# ================================================================ duplicates

## Library without the inferior copies of the same song. Two files are the same song when
## artist + title match (ignoring case, punctuation, "01 - " track prefixes) and their
## lengths differ by <= 3 s. Of each group only the best file is kept:
## highest quality score (lossless > bitrate), then biggest file, then has embedded cover.
func unique_songs() -> Array:
	if not _unique_dirty:
		return _unique
	var groups := {}
	for p in songs:
		var m: Dictionary = meta.get(p, {})
		var key := _dup_key(m, p)
		var clusters: Array = groups.get(key, [])
		var placed := false
		for c in clusters:
			var first: Dictionary = meta.get(c[0], {})
			if _same_length(float(first.get("dur", 0.0)), float(m.get("dur", 0.0))):
				c.append(p)
				placed = true
				break
		if not placed:
			clusters.append([p])
		groups[key] = clusters
	var winners := {}
	for key in groups:
		for c in groups[key]:
			c.sort_custom(_is_better)
			winners[c[0]] = true
	_unique = []
	for p in songs:
		if winners.has(p):
			_unique.append(p)
	_unique_dirty = false
	return _unique


func hidden_duplicate_count() -> int:
	return songs.size() - unique_songs().size()


func _is_better(a: String, b: String) -> bool:
	var ma: Dictionary = meta.get(a, {})
	var mb: Dictionary = meta.get(b, {})
	var qa := float(ma.get("q", 0.0))
	var qb := float(mb.get("q", 0.0))
	if not is_equal_approx(qa, qb):
		return qa > qb
	var sa := int(ma.get("size", 0))
	var sb := int(mb.get("size", 0))
	if sa != sb:
		return sa > sb
	var ca := int(ma.get("cover", 0))
	var cb := int(mb.get("cover", 0))
	if ca != cb:
		return ca > cb
	return a < b


func _same_length(a: float, b: float) -> bool:
	if a <= 0.0 or b <= 0.0:
		return true                      # length unknown: don't block the match
	return absf(a - b) <= LENGTH_TOLERANCE


func _dup_key(m: Dictionary, path: String) -> String:
	var title := _norm(str(m.get("title", "")), true)
	if title.is_empty():
		return "path:" + path            # nothing to compare: never a duplicate
	return _norm(str(m.get("artist", "")), false) + "|" + title


static func _norm(s: String, strip_track_number: bool) -> String:
	if _non_alnum == null:
		_non_alnum = RegEx.new()
		_non_alnum.compile("[^\\p{L}\\p{N}]+")
		_track_prefix = RegEx.new()
		_track_prefix.compile("^\\d{1,3}\\s*[-._)]+\\s*")
	var t := s.strip_edges().to_lower()
	if strip_track_number:
		t = _track_prefix.sub(t, "")
	return _non_alnum.sub(t, "", true)


# ================================================================ internals

func _tick(found: int) -> void:
	if Time.get_ticks_msec() - _last_yield > 15:
		scan_progress.emit(found)
		await (Engine.get_main_loop() as SceneTree).process_frame
		_last_yield = Time.get_ticks_msec()


func _collect(dir: String, out: Array) -> void:
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	for f in files:
		if is_supported(f):
			out.append(dir.path_join(f))
	var dirs := Array(DirAccess.get_directories_at(dir))
	dirs.sort()
	for d in dirs:
		_collect(dir.path_join(d), out)


func _sort() -> void:
	songs.sort_custom(func(a: String, b: String) -> bool:
		return display_name(a).naturalnocasecmp_to(display_name(b)) < 0)
