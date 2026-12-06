class_name Player
extends Node
## Playback engine + the "playback list" (queue). Only songs in `queue` can be played.

signal queue_changed
signal track_changed(index: int)       # -1 = nothing selected
signal state_changed(new_state: int)
signal failed(message: String)
signal seeked(seconds: float)

enum State { STOPPED, PLAYING, PAUSED }
enum Repeat { OFF, ALL, ONE }

var queue: Array = []
var current := -1
var state: int = State.STOPPED
var shuffle := false
var repeat_mode: int = Repeat.OFF
var volume := 0.8
var length := 0.0

var _audio := AudioStreamPlayer.new()


func _ready() -> void:
	add_child(_audio)
	_audio.finished.connect(_on_finished)
	set_volume(volume)


# ------------------------------------------------------------ transport

func play_index(i: int) -> bool:
	if i < 0 or i >= queue.size():
		return false
	var path: String = queue[i]
	var stream := AudioLoader.load_stream(path)
	if stream == null:
		failed.emit("Can't play: %s" % path.get_file())
		return false
	current = i
	_audio.stream_paused = false
	_audio.stream = stream
	length = stream.get_length()
	_audio.play()
	track_changed.emit(current)
	_set_state(State.PLAYING)
	return true


func toggle() -> void:
	match state:
		State.PLAYING:
			_audio.stream_paused = true
			_set_state(State.PAUSED)
		State.PAUSED:
			_audio.stream_paused = false
			_set_state(State.PLAYING)
		_:
			if queue.is_empty():
				return
			if current >= 0:
				play_index(current)
			else:
				next()


func stop() -> void:
	_halt()
	_set_state(State.STOPPED)


func next(auto := false) -> void:
	_advance(1, auto)


func prev() -> void:
	if state != State.STOPPED and _audio.get_playback_position() > 3.0:
		seek(0.0)
		return
	_advance(-1, false)


func seek(seconds: float) -> void:
	if state != State.STOPPED:
		var t := clampf(seconds, 0.0, maxf(length - 0.05, 0.0))
		_audio.seek(t)
		seeked.emit(t)


func get_position_sec() -> float:
	if state == State.STOPPED:
		return 0.0
	return _audio.get_playback_position()


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	_audio.volume_db = linear_to_db(maxf(volume, 0.0001))


# ------------------------------------------------------------ playback list

## Inserts songs at `at` (-1 = end). Returns the index of the first inserted song.
func add(paths: Array, at := -1) -> int:
	if at < 0 or at > queue.size():
		at = queue.size()
	for i in paths.size():
		queue.insert(at + i, paths[i])
	if current >= at:
		current += paths.size()
	queue_changed.emit()
	return at


func remove(indices: Array) -> void:
	var idx := indices.duplicate()
	idx.sort()
	idx.reverse()
	var shift := 0
	var removed_current := false
	var old_current := current
	for i in idx:
		if i < 0 or i >= queue.size():
			continue
		queue.remove_at(i)
		if i < old_current:
			shift += 1
		elif i == old_current:
			removed_current = true
	if removed_current:
		var was_playing := state == State.PLAYING
		var slot := old_current - shift     # where the next surviving song now sits
		_halt()
		current = -1
		track_changed.emit(-1)
		_set_state(State.STOPPED)
		queue_changed.emit()
		if was_playing and not queue.is_empty():
			play_index(mini(slot, queue.size() - 1))
		return
	if current >= 0:
		current -= shift
	queue_changed.emit()


## Moves the songs at `indices` so they end up before original index `to`.
func move(indices: Array, to: int) -> void:
	var idx := indices.duplicate()
	idx.sort()
	var chosen := {}
	var moved: Array = []
	var moved_current := -1
	var removed_before := 0
	for k in idx.size():
		var i: int = idx[k]
		chosen[i] = true
		moved.append(queue[i])
		if i == current:
			moved_current = k
		if i < to:
			removed_before += 1
	var rest: Array = []
	var rest_current := -1
	for i in queue.size():
		if chosen.has(i):
			continue
		if i == current:
			rest_current = rest.size()
		rest.append(queue[i])
	var ins := clampi(to - removed_before, 0, rest.size())
	for k in moved.size():
		rest.insert(ins + k, moved[k])
	if moved_current >= 0:
		current = ins + moved_current
	elif rest_current >= 0:
		current = rest_current + (moved.size() if rest_current >= ins else 0)
	queue = rest
	queue_changed.emit()


func clear() -> void:
	_halt()
	queue.clear()
	current = -1
	track_changed.emit(-1)
	_set_state(State.STOPPED)
	queue_changed.emit()


## Used when loading saved state (does not start playback).
func restore(paths: Array, current_path: String) -> void:
	queue = paths
	current = queue.find(current_path) if current_path != "" else -1
	queue_changed.emit()


# ------------------------------------------------------------ internals

func _advance(dir: int, auto: bool) -> void:
	if queue.is_empty():
		return
	var idx := current
	for _n in queue.size():
		idx = _step(idx, dir, auto)
		if idx < 0:
			stop()
			return
		if play_index(idx):
			return
	stop()


func _step(from: int, dir: int, auto: bool) -> int:
	var n := queue.size()
	if shuffle and n > 1:
		var r := randi() % n
		if r == from:
			r = (r + 1) % n
		return r
	var nxt := from + dir
	if nxt >= n:
		if auto and repeat_mode == Repeat.OFF:
			return -1
		nxt = 0
	elif nxt < 0:
		nxt = n - 1
	return nxt


func _halt() -> void:
	_audio.stream_paused = false
	_audio.stop()
	_audio.stream = null
	length = 0.0


func _set_state(s: int) -> void:
	state = s
	state_changed.emit(s)


func _on_finished() -> void:
	if repeat_mode == Repeat.ONE and current >= 0:
		play_index(current)
	else:
		next(true)
