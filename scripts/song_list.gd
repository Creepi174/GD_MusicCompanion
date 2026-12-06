class_name SongList
extends ItemList
## Multi-select song list with drag & drop between lists.
## Drag payload: {"kind":"songs","source":<list_name>,"paths":[...],"indices":[...]}

signal songs_dropped(data: Dictionary, index: int)
signal delete_pressed

const NORMAL := Color("d8dae2")
const ACCENT := Color("4f9dff")

var list_name := ""
var accepts: Array = []         # list_names this list accepts drops from
var paths: Array = []           # path of each row (parallel to items)


func _init() -> void:
	select_mode = ItemList.SELECT_MULTI
	allow_reselect = true
	same_column_width = true
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	gui_input.connect(_on_gui_input)


func set_songs(list: Array, label_fn: Callable, current := -1) -> void:
	var bar := get_v_scroll_bar()
	var scroll := bar.value
	clear()
	paths = []
	for i in list.size():
		var p: String = list[i]
		var idx := add_item(label_fn.call(p))
		set_item_metadata(idx, p)
		set_item_tooltip(idx, p)
		paths.append(p)
	highlight(current)
	bar.set_deferred("value", scroll)


func highlight(current: int) -> void:
	for i in item_count:
		set_item_custom_fg_color(i, ACCENT if i == current else NORMAL)


func selected_indices() -> Array:
	return Array(get_selected_items())


func selected_paths() -> Array:
	var out: Array = []
	for i in get_selected_items():
		out.append(paths[i])
	return out


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_DELETE:
			delete_pressed.emit()
			accept_event()
		elif event.keycode == KEY_A and event.is_command_or_control_pressed():
			for i in item_count:
				select(i, false)
			accept_event()


func _get_drag_data(at_position: Vector2) -> Variant:
	var idx := get_item_at_position(at_position, true)
	if idx < 0:
		return null
	if not is_selected(idx):
		deselect_all()
		select(idx, true)
	var sel := selected_indices()
	var out: Array = []
	for i in sel:
		out.append(paths[i])
	var box := PanelContainer.new()
	var label := Label.new()
	label.text = "%d song%s" % [out.size(), "" if out.size() == 1 else "s"]
	box.add_child(label)
	set_drag_preview(box)
	return {"kind": "songs", "source": list_name, "paths": out, "indices": sel}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.get("kind", "") == "songs" \
		and accepts.has(data.get("source", ""))


func _drop_data(at_position: Vector2, data: Variant) -> void:
	songs_dropped.emit(data, _drop_index(at_position))


func _drop_index(at: Vector2) -> int:
	if item_count == 0:
		return 0
	var idx := get_item_at_position(at, false)
	if idx < 0:
		return item_count
	var r := get_item_rect(idx)
	return idx + 1 if at.y > r.position.y + r.size.y * 0.5 else idx
