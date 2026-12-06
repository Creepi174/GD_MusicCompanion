class_name Icons
extends RefCounted
## Procedurally drawn icons, so the project needs no image assets.

const S := 24
static var _cache := {}


static func play() -> Texture2D:
	return _icon("play", func(p: Vector2) -> bool:
		return Geometry2D.point_is_inside_triangle(p, Vector2(7, 4), Vector2(7, 20), Vector2(20, 12)))


static func pause() -> Texture2D:
	return _icon("pause", func(p: Vector2) -> bool:
		return Rect2(6, 4, 4, 16).has_point(p) or Rect2(14, 4, 4, 16).has_point(p))


static func next() -> Texture2D:
	return _icon("next", func(p: Vector2) -> bool:
		return Geometry2D.point_is_inside_triangle(p, Vector2(5, 5), Vector2(5, 19), Vector2(16, 12)) \
			or Rect2(16, 5, 3, 14).has_point(p))


static func prev() -> Texture2D:
	return _icon("prev", func(p: Vector2) -> bool:
		return Geometry2D.point_is_inside_triangle(p, Vector2(19, 5), Vector2(19, 19), Vector2(8, 12)) \
			or Rect2(5, 5, 3, 14).has_point(p))


static func close() -> Texture2D:
	return _icon("close", func(p: Vector2) -> bool:
		if p.x < 5 or p.x > 19 or p.y < 5 or p.y > 19:
			return false
		return absf(p.x - p.y) < 1.4 or absf(p.x + p.y - 24.0) < 1.4)


static func _icon(key: String, fn: Callable) -> Texture2D:
	if _cache.has(key):
		return _cache[key]
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	for y in S:
		for x in S:
			if fn.call(Vector2(x + 0.5, y + 0.5)):
				img.set_pixel(x, y, Color(0.92, 0.93, 0.96))
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Tray / window icon: blue disc with a white play triangle.
static func app_icon(n := 32) -> Image:
	var k := n / 32.0
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var accent := Color("3b82f6")
	for y in n:
		for x in n:
			var disc := 0.0
			var tri := 0.0
			for sy in 3:
				for sx in 3:
					var p := Vector2(x + (sx + 0.5) / 3.0, y + (sy + 0.5) / 3.0) / k
					if p.distance_to(Vector2(16, 16)) <= 15.0:
						disc += 1.0
					if Geometry2D.point_is_inside_triangle(p, Vector2(12, 8), Vector2(12, 24), Vector2(25, 16)):
						tri += 1.0
			var c := accent
			c.a = disc / 9.0
			c = c.lerp(Color.WHITE, tri / 9.0)
			img.set_pixel(x, y, c)
	return img


## Placeholder cover art.
static func default_cover() -> Texture2D:
	var n := 128
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color("2a2d36"))
	var c := Vector2(64, 64)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d < 7.0:
				img.set_pixel(x, y, Color("4f9dff"))
			elif d < 52.0:
				img.set_pixel(x, y, Color("17181c") if int(d) % 6 != 0 else Color("22242b"))
	return ImageTexture.create_from_image(img)
