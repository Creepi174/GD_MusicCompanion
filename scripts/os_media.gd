class_name OsMedia
extends Node
## Bridge to the operating system's media controls (Windows: System Media Transport Controls).
## - OS shows title / artist / album / cover / timeline of the current song
## - media keys, lock screen, Bluetooth headsets and the Windows media flyout can
##   play, pause, stop, skip and seek.
## Needs Godot 4.4+ (OS.execute_with_pipe). On other platforms/versions it silently does nothing.

signal command(name: String, value: float)   # play|pause|toggle|stop|next|previous|seek

var enabled := false

var _pid := -1
var _stdio: FileAccess
var _thread: Thread
var _mutex := Mutex.new()
var _inbox: Array = []
var _running := false


func start() -> void:
	if OS.get_name() != "Windows":
		return
	if not OS.has_method("execute_with_pipe"):
		push_warning("OS media controls need Godot 4.4 or newer.")
		return
	var f := FileAccess.open("user://smtc_helper.ps1", FileAccess.WRITE)
	if f == null:
		push_warning("OS media controls: cannot write helper script.")
		return
	f.store_string(SmtcScript.SOURCE)
	f.close()
	var script := ProjectSettings.globalize_path("user://smtc_helper.ps1")
	# icon shown next to the app name in the Windows media flyout
	Icons.app_icon(64).save_png("user://app_icon.png")
	var icon := ProjectSettings.globalize_path("user://app_icon.png")
	var args := ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
		"-WindowStyle", "Hidden", "-File", script, "-IconPath", icon]
	var info: Dictionary = OS.call("execute_with_pipe", "powershell.exe", args)
	if info.is_empty():
		push_warning("OS media controls: could not start PowerShell.")
		return
	_pid = info["pid"]
	_stdio = info["stdio"]
	_running = true
	_thread = Thread.new()
	_thread.start(_read_loop)
	enabled = true


func set_track(title: String, artist: String, album: String, cover_path: String) -> void:
	_send({"cmd": "meta", "title": title, "artist": artist, "album": album, "cover": cover_path})


## status: "playing" | "paused" | "stopped" | "closed"
func set_status(status: String) -> void:
	_send({"cmd": "status", "status": status})


func set_timeline(position: float, duration: float) -> void:
	_send({"cmd": "timeline", "pos": position, "dur": duration})


## Windows shell tweaks done by the helper (needs this window's handle and our exe path):
## - removes the taskbar button / Alt+Tab entry of the (parked) main window
## - asks Windows 11 to keep our tray icon visible instead of in the overflow menu
func configure_shell(hwnd: int, exe_path: String) -> void:
	_send({"cmd": "shell", "hwnd": hwnd, "exe": exe_path})


func shutdown() -> void:
	if not enabled:
		return
	_send({"cmd": "quit"})
	enabled = false
	_running = false
	if _pid > 0:
		OS.delay_msec(50)
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	if _thread:
		_thread.wait_to_finish()
		_thread = null


func _exit_tree() -> void:
	shutdown()


func _process(_delta: float) -> void:
	if not enabled:
		return
	_mutex.lock()
	var lines := _inbox.duplicate()
	_inbox.clear()
	_mutex.unlock()
	for line in lines:
		_handle(str(line))


func _handle(line: String) -> void:
	var parts := line.strip_edges().split(" ", false, 1)
	if parts.is_empty():
		return
	match parts[0]:
		"play", "pause", "toggle", "stop", "next", "previous":
			command.emit(parts[0], 0.0)
		"seek":
			if parts.size() > 1:
				command.emit("seek", parts[1].to_float())
		_:
			print("[os_media] ", line)


func _send(data: Dictionary) -> void:
	if not enabled or _stdio == null:
		return
	_stdio.store_line(JSON.stringify(data))
	_stdio.flush()


func _read_loop() -> void:           # runs on a thread: get_line() blocks
	while _running and _stdio != null:
		var line := _stdio.get_line()
		if line.is_empty():
			if not OS.is_process_running(_pid):
				break
			OS.delay_msec(20)
			continue
		_mutex.lock()
		_inbox.append(line)
		_mutex.unlock()
