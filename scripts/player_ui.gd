class_name PlayerUI
extends PanelContainer
## The whole window UI, built in code.

signal hide_requested
signal quit_requested
signal settings_changed

const ACCENT := Color("4f9dff")
const DIM := Color("8b8f9c")

var player: Player
var library: Library

var _cover: TextureRect
var _title: Label
var _artist: Label
var _album: Label
var _seek: HSlider
var _pos_lbl: Label
var _len_lbl: Label
var _btn_play: Button
var _btn_shuffle: Button
var _btn_repeat: Button
var _vol: HSlider
var _queue_list: SongList
var _lib_list: SongList
var _queue_title: Label
var _lib_title: Label
var _search: LineEdit
var _chk_dupes: CheckBox
var _status: Label
var _dir_dialog: FileDialog
var _file_dialog: FileDialog
var _seeking := false
var _cover_default: Texture2D
var active := false      # true while the window is on screen (set by main.gd)


func setup(p: Player, l: Library) -> void:
	player = p
	library = l
	_cover_default = Icons.default_cover()
	_build()
	player.queue_changed.connect(_refresh_queue)
	player.track_changed.connect(_on_track_changed)
	player.state_changed.connect(_on_state_changed)
	player.failed.connect(_set_status)
	library.changed.connect(_refresh_library)
	library.songs_removed.connect(_on_library_removed)
	library.scan_progress.connect(func(n: int) -> void: _set_status("Scanning… %d files" % n))
	library.scan_finished.connect(func(a: int) -> void: _set_status("Added %d new song%s" % [a, "" if a == 1 else "s"]))
	sync_from_state()


## Re-reads everything from player/library (used after loading saved state).
func sync_from_state() -> void:
	_btn_shuffle.set_pressed_no_signal(player.shuffle)
	_chk_dupes.set_pressed_no_signal(library.hide_duplicates)
	_update_repeat_btn()
	_vol.set_value_no_signal(player.volume)
	_refresh_library()
	_refresh_queue()
	_on_track_changed(player.current)
	_on_state_changed(player.state)


# ================================================================ build

func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("1b1c21")
	style.border_color = Color("3a3d47")
	style.set_border_width_all(1)
	style.set_content_margin_all(10)
	add_theme_stylebox_override("panel", style)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	# --- header
	var header := HBoxContainer.new()
	root.add_child(header)
	var app_title := Label.new()
	app_title.text = "Tray Music Player"
	app_title.add_theme_color_override("font_color", DIM)
	app_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(app_title)
	var quit_btn := _btn("Quit", quit_requested.emit, "Quit the app completely")
	quit_btn.flat = true
	header.add_child(quit_btn)
	var close_btn := _icon_btn(Icons.close(), hide_requested.emit, "Hide to tray")
	close_btn.flat = true
	header.add_child(close_btn)

	# --- now playing
	var now := HBoxContainer.new()
	now.add_theme_constant_override("separation", 12)
	root.add_child(now)
	_cover = TextureRect.new()
	_cover.custom_minimum_size = Vector2(96, 96)
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.clip_contents = true
	_cover.texture = _cover_default
	now.add_child(_cover)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	now.add_child(info)
	_title = _info_label(17, Color.WHITE)
	_artist = _info_label(13, Color("c3c6d0"))
	_album = _info_label(12, DIM)
	info.add_child(_title)
	info.add_child(_artist)
	info.add_child(_album)

	# --- seek bar
	var seek_row := HBoxContainer.new()
	root.add_child(seek_row)
	_pos_lbl = Label.new()
	_pos_lbl.text = "0:00"
	seek_row.add_child(_pos_lbl)
	_seek = HSlider.new()
	_seek.max_value = 1.0
	_seek.step = 0.01
	_seek.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seek.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_seek.drag_started.connect(_on_seek_started)
	_seek.drag_ended.connect(_on_seek_ended)
	seek_row.add_child(_seek)
	_len_lbl = Label.new()
	_len_lbl.text = "0:00"
	seek_row.add_child(_len_lbl)

	# --- transport
	var ctrl := HBoxContainer.new()
	ctrl.add_theme_constant_override("separation", 6)
	root.add_child(ctrl)
	_btn_shuffle = _btn("Shuffle", _on_shuffle_pressed, "Random order")
	_btn_shuffle.toggle_mode = true
	ctrl.add_child(_btn_shuffle)
	ctrl.add_child(_icon_btn(Icons.prev(), player.prev, "Previous"))
	_btn_play = _icon_btn(Icons.play(), player.toggle, "Play / Pause")
	ctrl.add_child(_btn_play)
	ctrl.add_child(_icon_btn(Icons.next(), player.next, "Next"))
	_btn_repeat = _btn("Repeat: off", _cycle_repeat, "Repeat mode")
	ctrl.add_child(_btn_repeat)
	var vol_lbl := Label.new()
	vol_lbl.text = "Vol"
	vol_lbl.add_theme_color_override("font_color", DIM)
	ctrl.add_child(vol_lbl)
	_vol = HSlider.new()
	_vol.max_value = 1.0
	_vol.step = 0.01
	_vol.value = player.volume
	_vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_vol.value_changed.connect(_on_volume_changed)
	ctrl.add_child(_vol)

	# --- lists
	var split := VSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(split)

	# playback list
	var qbox := VBoxContainer.new()
	qbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(qbox)
	var qhead := HBoxContainer.new()
	qbox.add_child(qhead)
	_queue_title = Label.new()
	_queue_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	qhead.add_child(_queue_title)
	qhead.add_child(_btn("Remove", _remove_selected_from_queue, "Remove selected from playback list (Del)"))
	qhead.add_child(_btn("Clear", player.clear, "Empty the playback list"))
	_queue_list = SongList.new()
	_queue_list.list_name = "playback"
	_queue_list.accepts = ["library", "playback"]
	_queue_list.custom_minimum_size.y = 90
	_queue_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_queue_list.item_activated.connect(func(i: int) -> void: player.play_index(i))
	_queue_list.songs_dropped.connect(_on_queue_drop)
	_queue_list.delete_pressed.connect(_remove_selected_from_queue)
	qbox.add_child(_queue_list)

	# library list
	var lbox := VBoxContainer.new()
	lbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(lbox)
	var lhead := HBoxContainer.new()
	lbox.add_child(lhead)
	_lib_title = Label.new()
	_lib_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lhead.add_child(_lib_title)
	_search = LineEdit.new()
	_search.placeholder_text = "Search library…"
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 170
	_search.text_changed.connect(func(_t: String) -> void: _refresh_library())
	lhead.add_child(_search)
	_chk_dupes = CheckBox.new()
	_chk_dupes.text = "Hide duplicates (keep best quality)"
	_chk_dupes.tooltip_text = "Same artist + title and about the same length = same song.\nOnly the file with the best quality stays visible."
	_chk_dupes.focus_mode = Control.FOCUS_NONE
	_chk_dupes.toggled.connect(_on_dupes_toggled)
	lbox.add_child(_chk_dupes)
	var lbtns := HBoxContainer.new()
	lbox.add_child(lbtns)
	lbtns.add_child(_btn("+ Folder", func() -> void: _dir_dialog.popup_centered(), "Scan a folder (and sub-folders)"))
	lbtns.add_child(_btn("+ Files", func() -> void: _file_dialog.popup_centered(), "Add individual files"))
	lbtns.add_child(_btn("Rescan", _rescan, "Rescan known folders"))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbtns.add_child(spacer)
	lbtns.add_child(_btn("Add to playback", _add_selected_to_queue, "Append selected songs to the playback list"))
	lbtns.add_child(_btn("Remove", _remove_selected_from_library, "Remove selected from library (Del)"))
	_lib_list = SongList.new()
	_lib_list.list_name = "library"
	_lib_list.accepts = ["playback"]            # dropping playback songs here removes them
	_lib_list.custom_minimum_size.y = 90
	_lib_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_lib_list.item_activated.connect(_on_library_activated)
	_lib_list.songs_dropped.connect(_on_library_drop)
	_lib_list.delete_pressed.connect(_remove_selected_from_library)
	lbox.add_child(_lib_list)

	# --- status line
	_status = Label.new()
	_status.text = "Drop audio files or folders onto this window to add them."
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", DIM)
	_status.clip_text = true
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	root.add_child(_status)

	# --- file dialogs (native OS dialogs)
	_dir_dialog = FileDialog.new()
	_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dir_dialog.use_native_dialog = true
	_dir_dialog.title = "Select a music folder"
	_dir_dialog.dir_selected.connect(func(d: String) -> void: library.add_paths([d]))
	add_child(_dir_dialog)
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.title = "Select audio files"
	_file_dialog.filters = PackedStringArray(["*.mp3, *.ogg, *.wav ; Audio files"])
	_file_dialog.files_selected.connect(func(ps: PackedStringArray) -> void: library.add_paths(Array(ps)))
	add_child(_file_dialog)


func _btn(text: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _icon_btn(tex: Texture2D, cb: Callable, tip := "") -> Button:
	var b := _btn("", cb, tip)
	b.icon = tex
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(42, 34)
	return b


func _info_label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return l


# ================================================================ refresh

func _refresh_queue() -> void:
	_queue_list.set_songs(player.queue, library.display_name, player.current)
	_queue_title.text = "Playback list (%d)" % player.queue.size()


func _refresh_library() -> void:
	var base: Array = library.songs
	if library.hide_duplicates:
		base = library.unique_songs()
		_chk_dupes.text = "Hide duplicates (keep best quality) – %d hidden" % library.hidden_duplicate_count()
	else:
		_chk_dupes.text = "Hide duplicates (keep best quality)"
	var filter := _search.text.strip_edges().to_lower()
	var list: Array = base
	if filter != "":
		list = base.filter(func(p: String) -> bool:
			return library.display_name(p).to_lower().contains(filter))
	_lib_list.set_songs(list, library.display_name)
	if list.size() != library.songs.size():
		_lib_title.text = "Library (%d / %d)" % [list.size(), library.songs.size()]
	else:
		_lib_title.text = "Library (%d)" % library.songs.size()


func _on_dupes_toggled(on: bool) -> void:
	library.hide_duplicates = on
	_refresh_library()
	settings_changed.emit()


func _on_track_changed(idx: int) -> void:
	_queue_list.highlight(idx)
	if idx < 0 or idx >= player.queue.size():
		_title.text = "Nothing playing"
		_artist.text = ""
		_album.text = ""
		_cover.texture = _cover_default
		_len_lbl.text = "0:00"
		_seek.max_value = 1.0
		_seek.set_value_no_signal(0.0)
		return
	var path: String = player.queue[idx]
	var tags := TagReader.read_tags(path, true)
	_title.text = tags["title"]
	_artist.text = tags["artist"] if tags["artist"] != "" else "Unknown artist"
	_album.text = tags["album"]
	_cover.texture = _make_cover(tags["cover"])
	_seek.max_value = maxf(player.length, 0.01)
	_len_lbl.text = _fmt(player.length)


func _on_state_changed(s: int) -> void:
	_btn_play.icon = Icons.pause() if s == Player.State.PLAYING else Icons.play()


func _make_cover(img: Image) -> Texture2D:
	if img == null or img.is_empty():
		return _cover_default
	var w := img.get_width()
	var h := img.get_height()
	if maxi(w, h) > 512:
		var k := 512.0 / maxi(w, h)
		img.resize(int(w * k), int(h * k), Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(img)


func _process(_delta: float) -> void:
	if player == null or not active:
		return
	if _seeking:
		_pos_lbl.text = _fmt(_seek.value)
		return
	var t := player.get_position_sec()
	_seek.set_value_no_signal(t)
	_pos_lbl.text = _fmt(t)


func _fmt(sec: float) -> String:
	return "%d:%02d" % [floori(sec / 60.0), int(sec) % 60]


func _set_status(text: String) -> void:
	_status.text = text


# ================================================================ actions

func _on_seek_started() -> void:
	_seeking = true


func _on_seek_ended(_changed: bool) -> void:
	player.seek(_seek.value)
	_seeking = false


func _on_shuffle_pressed() -> void:
	player.shuffle = _btn_shuffle.button_pressed
	settings_changed.emit()


func _cycle_repeat() -> void:
	player.repeat_mode = (player.repeat_mode + 1) % 3
	_update_repeat_btn()
	settings_changed.emit()


func _update_repeat_btn() -> void:
	_btn_repeat.text = ["Repeat: off", "Repeat: all", "Repeat: one"][player.repeat_mode]


func _on_volume_changed(v: float) -> void:
	player.set_volume(v)
	settings_changed.emit()


func _add_selected_to_queue() -> void:
	var sel := _lib_list.selected_paths()
	if not sel.is_empty():
		player.add(sel)
		_set_status("Added %d song(s) to the playback list" % sel.size())


func _remove_selected_from_queue() -> void:
	player.remove(_queue_list.selected_indices())


func _remove_selected_from_library() -> void:
	library.remove_paths(_lib_list.selected_paths())


func _rescan() -> void:
	library.prune_missing()
	if library.folders.is_empty():
		_set_status("No scanned folders yet – use “+ Folder”.")
		return
	library.add_paths(library.folders.duplicate())


func _on_library_activated(i: int) -> void:
	var path: String = _lib_list.paths[i]
	var qi := player.queue.find(path)
	if qi < 0:
		qi = player.add([path])
	player.play_index(qi)


func _on_queue_drop(data: Dictionary, index: int) -> void:
	if data["source"] == "library":
		player.add(data["paths"], index)
	elif data["source"] == "playback":
		player.move(data["indices"], index)


func _on_library_drop(data: Dictionary, _index: int) -> void:
	if data["source"] == "playback":
		player.remove(data["indices"])


func _on_library_removed(paths: Array) -> void:
	var gone := {}
	for p in paths:
		gone[p] = true
	var idx: Array = []
	for i in player.queue.size():
		if gone.has(player.queue[i]):
			idx.append(i)
	if not idx.is_empty():
		player.remove(idx)
