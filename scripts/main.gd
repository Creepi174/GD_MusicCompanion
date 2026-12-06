extends Control
## App shell: system-tray icon, fixed borderless window that pops up above the tray,
## hide-on-close, drag & drop of files into the library, and saving/loading state.

const BASE_SIZE := Vector2i(440, 700)
const GAP := 8
const SAVE_PATH := "user://state.json"

var player: Player
var library: Library
var ui: PlayerUI
var tray: StatusIndicator
var os_media: OsMedia
var _menu: PopupMenu
var _save_timer: Timer
var _shown := false

const OFFSCREEN := Vector2i(-10000, -10000)


func _ready() -> void:
	get_tree().auto_accept_quit = false          # closing the window must not quit
	var win := get_window()
	win.borderless = true
	win.unresizable = true
	win.always_on_top = true
	DisplayServer.set_icon(Icons.app_icon())
	# the main window can't be hidden in Godot, so hide_window() parks it off-screen

	player = Player.new()
	add_child(player)
	library = Library.new()
	ui = PlayerUI.new()
	add_child(ui)
	ui.setup(player, library)
	ui.hide_requested.connect(hide_window)
	ui.quit_requested.connect(quit_app)

	_setup_tray()
	win.files_dropped.connect(_on_files_dropped)

	_load_state()
	ui.sync_from_state()
	library.add_paths([])        # fills in length/quality for songs saved by older versions

	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 1.0
	_save_timer.timeout.connect(_save_state)
	add_child(_save_timer)
	player.queue_changed.connect(_request_save)
	library.changed.connect(_request_save)
	ui.settings_changed.connect(_request_save)
	player.track_changed.connect(_on_track_changed)
	player.state_changed.connect(_push_os_state)
	player.seeked.connect(func(t: float) -> void: os_media.set_timeline(t, player.length))

	# operating-system media controls (media keys, Windows media flyout, lock screen ...)
	os_media = OsMedia.new()
	add_child(os_media)
	os_media.command.connect(_on_os_command)
	os_media.start()
	if os_media.enabled:
		os_media.configure_shell(
			DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, 0),
			OS.get_executable_path())

	hide_window.call_deferred()                  # start hidden in the tray


# ================================================================ tray

func _setup_tray() -> void:
	tray = StatusIndicator.new()
	tray.icon = ImageTexture.create_from_image(Icons.app_icon())
	tray.tooltip = "Tray Music Player"
	tray.pressed.connect(_on_tray_pressed)
	add_child(tray)

	_menu = PopupMenu.new()
	_menu.add_item("Open / close player", 0)
	_menu.add_item("Play / Pause", 1)
	_menu.add_item("Previous", 2)
	_menu.add_item("Next", 3)
	_menu.add_item("Keep tray icon visible…", 5)
	_menu.add_separator()
	_menu.add_item("Quit", 9)
	_menu.id_pressed.connect(_on_menu_item)
	add_child(_menu)
	_menu.focus_exited.connect(_menu.hide)       # close when clicking elsewhere
	tray.visible = true


func _on_tray_pressed(button: int, pos: Vector2i) -> void:
	match button:
		MOUSE_BUTTON_LEFT:
			_toggle_window(pos)
		MOUSE_BUTTON_MIDDLE:
			player.toggle()
		MOUSE_BUTTON_RIGHT:
			_show_tray_menu(pos)


## Regular Godot popup (the native tray menu blocks the whole main loop while open).
func _show_tray_menu(anchor: Vector2i) -> void:
	if anchor == Vector2i.ZERO:
		anchor = DisplayServer.mouse_get_position()
	var screen := _screen_at(anchor)
	var full := Rect2i(DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen))
	var s := clampf(DisplayServer.screen_get_dpi(screen) / 96.0, 1.0, 3.0)
	_menu.content_scale_factor = s
	_menu.reset_size()
	var sz := Vector2i((Vector2(_menu.get_contents_minimum_size()) * s).ceil())
	var pos := Vector2i(anchor.x - int(sz.x * 0.5), anchor.y - sz.y - GAP)
	if anchor.y < full.get_center().y:           # taskbar at the top
		pos.y = anchor.y + GAP
	pos.x = clampi(pos.x, full.position.x + GAP, maxi(full.end.x - sz.x - GAP, full.position.x + GAP))
	pos.y = clampi(pos.y, full.position.y + GAP, maxi(full.end.y - sz.y - GAP, full.position.y + GAP))
	_menu.popup(Rect2i(pos, sz))


func _on_menu_item(id: int) -> void:
	match id:
		0: _toggle_window(Vector2i.ZERO)
		1: player.toggle()
		2: player.prev()
		3: player.next()
		5: _open_tray_settings()
		9: quit_app()


## Windows lets only the user decide that a tray icon stays out of the hidden-icons flyout
## (and remembers it per exe). Open the page where that is switched on.
func _open_tray_settings() -> void:
	var parts := OS.get_version().split(".")
	var build := int(parts[parts.size() - 1]) if parts.size() > 0 else 0
	if build >= 22000:                           # Windows 11
		OS.shell_open("ms-settings:taskbar")
	else:                                        # Windows 10: "Notification Area Icons"
		OS.create_process("explorer.exe", ["shell:::{05d7b0f4-2121-4eff-bf6b-ed3f69b894d9}"])


func _on_track_changed(idx: int) -> void:
	_push_os_track(idx)
	if idx >= 0 and idx < player.queue.size():
		tray.tooltip = library.display_name(player.queue[idx]).left(100)
	else:
		tray.tooltip = "Tray Music Player"


# ================================================================ OS media controls

func _push_os_track(idx: int) -> void:
	if not os_media.enabled or idx < 0 or idx >= player.queue.size():
		return
	var tags := TagReader.read_tags(player.queue[idx], true)
	var cover_path := ""
	var img: Image = tags["cover"]
	if img != null and not img.is_empty():
		var longest := maxi(img.get_width(), img.get_height())
		if longest > 512:
			var k := 512.0 / longest
			img.resize(int(img.get_width() * k), int(img.get_height() * k), Image.INTERPOLATE_BILINEAR)
		cover_path = ProjectSettings.globalize_path("user://os_cover.png")
		if img.save_png(cover_path) != OK:
			cover_path = ""
	os_media.set_track(tags["title"], tags["artist"], tags["album"], cover_path)
	os_media.set_timeline(0.0, player.length)


func _push_os_state(s: int) -> void:
	if not os_media.enabled:
		return
	var status := "closed"
	match s:
		Player.State.PLAYING:
			status = "playing"
		Player.State.PAUSED:
			status = "paused"
		_:
			status = "stopped" if player.current >= 0 else "closed"
	os_media.set_timeline(player.get_position_sec(), player.length)
	os_media.set_status(status)


func _on_os_command(cmd: String, value: float) -> void:
	match cmd:
		"play":
			if player.state != Player.State.PLAYING:
				player.toggle()
		"pause":
			if player.state == Player.State.PLAYING:
				player.toggle()
		"toggle":
			player.toggle()
		"stop":
			player.stop()
		"next":
			player.next()
		"previous":
			player.prev()
		"seek":
			player.seek(value)


# ================================================================ window

func _toggle_window(anchor: Vector2i) -> void:
	if _shown:
		hide_window()
	else:
		show_window(anchor)


func hide_window() -> void:
	_save_state()
	_shown = false
	ui.active = false
	get_window().position = OFFSCREEN


func quit_app() -> void:
	_save_state()
	os_media.shutdown()
	get_tree().quit()


## Shows the (fixed-size) window next to the tray icon, above a bottom taskbar.
func show_window(anchor: Vector2i) -> void:
	var win := get_window()
	if anchor == Vector2i.ZERO:
		anchor = DisplayServer.mouse_get_position()
	var screen := _screen_at(anchor)
	var usable := DisplayServer.screen_get_usable_rect(screen)
	var full := Rect2i(DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen))

	# scale for HiDPI, but never taller than the free screen area
	var dpi_scale := clampf(DisplayServer.screen_get_dpi(screen) / 96.0, 1.0, 3.0)
	var fit := minf((usable.size.x - GAP * 2) / float(BASE_SIZE.x), (usable.size.y - GAP * 2) / float(BASE_SIZE.y))
	var s := minf(dpi_scale, fit)
	var wsize := Vector2i((Vector2(BASE_SIZE) * s).round())
	win.size = wsize

	# which edge is the taskbar on?
	var edge := "bottom"
	if usable.end.y < full.end.y:
		edge = "bottom"
	elif usable.position.y > full.position.y:
		edge = "top"
	elif usable.position.x > full.position.x:
		edge = "left"
	elif usable.end.x < full.end.x:
		edge = "right"
	elif anchor.y < full.get_center().y:
		edge = "top"

	var pos := Vector2i.ZERO
	match edge:
		"bottom":
			pos = Vector2i(anchor.x - int(wsize.x * 0.5), usable.end.y - wsize.y - GAP)
		"top":
			pos = Vector2i(anchor.x - int(wsize.x * 0.5), usable.position.y + GAP)
		"left":
			pos = Vector2i(usable.position.x + GAP, anchor.y - int(wsize.y * 0.5))
		"right":
			pos = Vector2i(usable.end.x - wsize.x - GAP, anchor.y - int(wsize.y * 0.5))
	pos.x = clampi(pos.x, usable.position.x + GAP, maxi(usable.end.x - wsize.x - GAP, usable.position.x + GAP))
	pos.y = clampi(pos.y, usable.position.y + GAP, maxi(usable.end.y - wsize.y - GAP, usable.position.y + GAP))

	win.position = pos
	_shown = true
	ui.active = true
	win.grab_focus()


func _screen_at(p: Vector2i) -> int:
	for i in DisplayServer.get_screen_count():
		var r := Rect2i(DisplayServer.screen_get_position(i), DisplayServer.screen_get_size(i))
		if r.has_point(p):
			return i
	return DisplayServer.get_primary_screen()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:    # Alt+F4 etc. -> just hide
		hide_window()


func _unhandled_input(event: InputEvent) -> void:
	if _shown and event.is_action_pressed("ui_cancel"):
		hide_window()


func _on_files_dropped(files: PackedStringArray) -> void:
	library.add_paths(Array(files))


# ================================================================ persistence

func _request_save() -> void:
	if _save_timer:
		_save_timer.start()


func _save_state() -> void:
	var current_path := ""
	if player.current >= 0 and player.current < player.queue.size():
		current_path = player.queue[player.current]
	var data := {
		"library": library.to_dict(),
		"queue": player.queue,
		"current_path": current_path,
		"volume": player.volume,
		"shuffle": player.shuffle,
		"repeat": player.repeat_mode,
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))


func _load_state() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not parsed is Dictionary:
		return
	library.from_dict(parsed.get("library", {}))
	var q: Array = []
	for p in parsed.get("queue", []):
		if library.meta.has(p):
			q.append(p)
	player.restore(q, str(parsed.get("current_path", "")))
	player.set_volume(float(parsed.get("volume", 0.8)))
	player.shuffle = bool(parsed.get("shuffle", false))
	player.repeat_mode = clampi(int(parsed.get("repeat", 0)), 0, 2)
