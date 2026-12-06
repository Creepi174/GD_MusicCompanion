class_name TagReader
extends RefCounted
## Reads title/artist/album, embedded cover art, duration and a quality score.
## MP3: ID3v2.3/2.4 (+ID3v1 fallback).  OGG Vorbis: Vorbis comments / METADATA_BLOCK_PICTURE.  WAV: header.

const COVER_NAMES := ["cover", "folder", "front", "album", "albumart"]
const COVER_EXTS := ["jpg", "jpeg", "png", "webp"]
const MP3_BR_V1 := [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
const MP3_BR_V2 := [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
const MP3_SR := {3: [44100, 48000, 32000], 2: [22050, 24000, 16000], 0: [11025, 12000, 8000]}

# the UI and the OS-media code both ask for the cover of the current song: decode it once
static var _cache_path := ""
static var _cache_tags: Dictionary = {}


## Returns {"title","artist","album","cover","cover_size"}; cover is an Image or null.
static func read_tags(path: String, want_cover := false) -> Dictionary:
	if want_cover and path == _cache_path:
		return _cache_tags
	var tags := {"title": "", "artist": "", "album": "", "cover": null, "cover_size": 0}
	match path.get_extension().to_lower():
		"mp3":
			_read_id3(path, tags, want_cover)
		"ogg":
			_read_ogg(path, tags, want_cover)
	if tags["title"] == "":
		tags["title"] = path.get_file().get_basename()
	if want_cover and tags["cover"] == null:
		tags["cover"] = find_folder_cover(path)
	if want_cover:
		_cache_path = path
		_cache_tags = tags
	return tags


## Everything the library stores per song:
## title, artist, album, dur (seconds), q (quality score), size (bytes), cover (bytes of embedded art)
static func read_info(path: String) -> Dictionary:
	var t := read_tags(path, false)
	var info := {"title": t["title"], "artist": t["artist"], "album": t["album"],
		"dur": 0.0, "q": 0.0, "size": 0, "cover": t["cover_size"]}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return info
	info["size"] = f.get_length()
	match path.get_extension().to_lower():
		"mp3":
			_audio_mp3(f, info)
		"ogg":
			_audio_ogg(f, info)
		"wav":
			_audio_wav(f, info)
	return info


static func find_folder_cover(path: String) -> Image:
	var dir := path.get_base_dir()
	for n in COVER_NAMES:
		for e in COVER_EXTS:
			var p := dir.path_join("%s.%s" % [n, e])
			if FileAccess.file_exists(p):
				var img := Image.load_from_file(p)
				if img != null and not img.is_empty():
					return img
	return null


static func image_from_bytes(b: PackedByteArray) -> Image:
	if b.size() < 4:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if b[0] == 0xFF and b[1] == 0xD8:
		err = img.load_jpg_from_buffer(b)
	elif b[0] == 0x89 and b[1] == 0x50:
		err = img.load_png_from_buffer(b)
	elif b[0] == 0x52 and b[1] == 0x49:
		err = img.load_webp_from_buffer(b)
	elif b[0] == 0x42 and b[1] == 0x4D:
		err = img.load_bmp_from_buffer(b)
	if err != OK or img.is_empty():
		return null
	return img


# ---------------------------------------------------------------- audio info

static func _audio_mp3(f: FileAccess, info: Dictionary) -> void:
	var total := f.get_length()
	f.seek(0)
	var head := f.get_buffer(10)
	var start := 0
	if head.size() == 10 and head.slice(0, 3).get_string_from_ascii() == "ID3":
		start = 10 + _syncsafe(head, 6)
		if (head[5] & 0x10) != 0:
			start += 10
	f.seek(start)
	var b := f.get_buffer(16384)
	var found := -1
	var i := 0
	while i + 4 <= b.size():
		if b[i] == 0xFF and (b[i + 1] & 0xE0) == 0xE0:
			var vb := (b[i + 1] >> 3) & 3
			var lb := (b[i + 1] >> 1) & 3
			var bi := (b[i + 2] >> 4) & 0xF
			var si := (b[i + 2] >> 2) & 3
			if vb != 1 and lb != 0 and bi != 0 and bi != 15 and si != 3:
				found = i
				break
		i += 1
	if found < 0:
		return
	var ver_bits := (b[found + 1] >> 3) & 3
	var layer_bits := (b[found + 1] >> 1) & 3
	if layer_bits != 1:                      # only layer III is analysed
		info["q"] = 128.0
		return
	var mpeg1 := ver_bits == 3
	var table: Array = MP3_BR_V1 if mpeg1 else MP3_BR_V2
	var kbps: int = table[(b[found + 2] >> 4) & 0xF]
	var rates: Array = MP3_SR[ver_bits]
	var rate: int = rates[(b[found + 2] >> 2) & 3]
	var spf := 1152 if mpeg1 else 576
	var mono := ((b[found + 3] >> 6) & 3) == 3
	var side := 0
	if mpeg1:
		side = 17 if mono else 32
	else:
		side = 9 if mono else 17
	var audio_bytes := maxi(total - start, 1)
	var dur := audio_bytes * 8.0 / (kbps * 1000.0)
	var avg := float(kbps)
	var xo := found + 4 + side
	if xo + 12 <= b.size():
		var tag := b.slice(xo, xo + 4).get_string_from_ascii()
		if tag == "Xing" or tag == "Info":
			var flags := _be32(b, xo + 4)
			if (flags & 1) != 0:
				var frames := _be32(b, xo + 8)
				if frames > 0:
					dur = frames * float(spf) / rate
					avg = audio_bytes * 8.0 / dur / 1000.0
	info["dur"] = dur
	info["q"] = avg


static func _audio_ogg(f: FileAccess, info: Dictionary) -> void:
	var total := f.get_length()
	f.seek(0)
	var h := f.get_buffer(27)
	if h.size() < 27 or h.slice(0, 4).get_string_from_ascii() != "OggS":
		return
	f.get_buffer(h[26])                      # segment table
	var body := f.get_buffer(40)
	if body.size() < 30 or body[0] != 1 or body.slice(1, 7).get_string_from_ascii() != "vorbis":
		return
	var rate := body.decode_u32(12)
	var nominal := body.decode_s32(20)
	if rate <= 0:
		return
	var tail_len := mini(total, 65536)
	f.seek(total - tail_len)
	var tail := f.get_buffer(tail_len)
	var idx := -1
	var i := tail.size() - 14
	while i >= 0:
		if tail[i] == 0x4F and tail[i + 1] == 0x67 and tail[i + 2] == 0x67 and tail[i + 3] == 0x53:
			idx = i
			break
		i -= 1
	if idx < 0:
		return
	var granule := tail.decode_s64(idx + 6)
	if granule <= 0:
		return
	var dur := float(granule) / rate
	var kbps := total * 8.0 / dur / 1000.0
	if nominal > 0:
		kbps = nominal / 1000.0
	info["dur"] = dur
	info["q"] = kbps * 1.25                  # vorbis is more efficient than mp3 at the same bitrate


static func _audio_wav(f: FileAccess, info: Dictionary) -> void:
	var total := f.get_length()
	f.seek(0)
	var head := f.get_buffer(12)
	if head.size() < 12 or head.slice(0, 4).get_string_from_ascii() != "RIFF":
		return
	var rate := 0
	var bits := 0
	var ch := 0
	var dsize := 0
	var pos := 12
	while pos + 8 <= total:
		f.seek(pos)
		var chunk := f.get_buffer(8)
		if chunk.size() < 8:
			break
		var id := chunk.slice(0, 4).get_string_from_ascii()
		var sz := chunk.decode_u32(4)
		if id == "fmt ":
			var fm := f.get_buffer(16)
			if fm.size() < 16:
				break
			ch = fm.decode_u16(2)
			rate = fm.decode_u32(4)
			bits = fm.decode_u16(14)
		elif id == "data":
			dsize = mini(sz, total - pos - 8)
			break
		pos += 8 + sz + (sz & 1)
	if rate <= 0 or ch <= 0 or bits <= 0 or dsize <= 0:
		return
	info["dur"] = dsize / (float(rate) * ch * bits / 8.0)
	info["q"] = 100000.0 + rate * bits * ch / 1000.0    # uncompressed always beats lossy


# ---------------------------------------------------------------- ID3

static func _read_id3(path: String, tags: Dictionary, want_cover: bool) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var head := f.get_buffer(10)
	if head.size() < 10 or head.slice(0, 3).get_string_from_ascii() != "ID3":
		_read_id3v1(f, tags)
		return
	var ver := head[3]
	if ver < 3:
		return
	var flags := head[5]
	var end := 10 + _syncsafe(head, 6)
	var pos := 10
	if (flags & 0x40) != 0:
		var eh := f.get_buffer(4)
		if eh.size() < 4:
			return
		if ver == 4:
			pos += _syncsafe(eh, 0)
		else:
			pos += _be32(eh, 0) + 4
	while pos + 10 <= end:
		f.seek(pos)
		var fh := f.get_buffer(10)
		if fh.size() < 10 or fh[0] == 0:
			break
		var id := fh.slice(0, 4).get_string_from_ascii()
		var fsize := _syncsafe(fh, 4) if ver == 4 else _be32(fh, 4)
		if fsize <= 0 or pos + 10 + fsize > end:
			break
		var data_indicator := ver == 4 and (fh[9] & 0x01) != 0
		var unsynced := ver == 4 and (fh[9] & 0x02) != 0
		if id == "TIT2" or id == "TPE1" or id == "TALB":
			var body := f.get_buffer(fsize)
			if data_indicator and body.size() > 4:
				body = body.slice(4)
			var text := _id3_text(body)
			if id == "TIT2":
				tags["title"] = text
			elif id == "TPE1":
				tags["artist"] = text
			else:
				tags["album"] = text
		elif id == "APIC":
			tags["cover_size"] = fsize
			if want_cover and tags["cover"] == null:
				var body2 := f.get_buffer(fsize)
				if data_indicator and body2.size() > 4:
					body2 = body2.slice(4)
				if unsynced:                 # undo 0xFF 0x00 stuffing, else the JPEG is corrupt
					body2 = _unsync(body2)
				tags["cover"] = _parse_apic(body2)
		pos += 10 + fsize
	f.close()


static func _unsync(b: PackedByteArray) -> PackedByteArray:
	var n := b.size()
	var out := PackedByteArray()
	out.resize(n)
	var o := 0
	var i := 0
	while i < n:
		out[o] = b[i]
		o += 1
		if b[i] == 0xFF and i + 1 < n and b[i + 1] == 0:
			i += 1
		i += 1
	out.resize(o)
	return out


static func _read_id3v1(f: FileAccess, tags: Dictionary) -> void:
	if f.get_length() < 128:
		return
	f.seek(f.get_length() - 128)
	var b := f.get_buffer(128)
	if b.slice(0, 3).get_string_from_ascii() != "TAG":
		return
	tags["title"] = _latin1(b.slice(3, 33)).strip_edges()
	tags["artist"] = _latin1(b.slice(33, 63)).strip_edges()
	tags["album"] = _latin1(b.slice(63, 93)).strip_edges()


static func _parse_apic(body: PackedByteArray) -> Image:
	if body.size() < 4:
		return null
	var enc := body[0]
	var mend := _find_term(body, 1, false)
	if mend < 0:
		return null
	var p := mend + 2                       # terminator + picture-type byte
	var wide := enc == 1 or enc == 2
	var dend := _find_term(body, p, wide)
	if dend < 0:
		return null
	p = dend + (2 if wide else 1)
	return image_from_bytes(body.slice(p))


static func _id3_text(body: PackedByteArray) -> String:
	if body.size() < 2:
		return ""
	var enc := body[0]
	var data := body.slice(1)
	var end := _find_term(data, 0, enc == 1 or enc == 2)
	if end >= 0:
		data = data.slice(0, end)
	match enc:
		0:
			return _latin1(data).strip_edges()
		1:
			if data.size() >= 2 and data[0] == 0xFE and data[1] == 0xFF:
				return _utf16(data.slice(2), true).strip_edges()
			if data.size() >= 2 and data[0] == 0xFF and data[1] == 0xFE:
				return _utf16(data.slice(2), false).strip_edges()
			return _utf16(data, false).strip_edges()
		2:
			return _utf16(data, true).strip_edges()
	return data.get_string_from_utf8().strip_edges()


static func _find_term(data: PackedByteArray, start: int, wide: bool) -> int:
	if wide:
		var i := start
		while i + 1 < data.size():
			if data[i] == 0 and data[i + 1] == 0:
				return i
			i += 2
		return -1
	for j in range(start, data.size()):
		if data[j] == 0:
			return j
	return -1


static func _latin1(data: PackedByteArray) -> String:
	var s := ""
	for c in data:
		s += char(c)
	return s


static func _utf16(data: PackedByteArray, big_endian: bool) -> String:
	var d := data.duplicate()
	if big_endian:
		for i in range(0, d.size() - 1, 2):
			var t := d[i]
			d[i] = d[i + 1]
			d[i + 1] = t
	return d.get_string_from_utf16()


static func _syncsafe(b: PackedByteArray, o: int) -> int:
	return ((b[o] & 0x7F) << 21) | ((b[o + 1] & 0x7F) << 14) | ((b[o + 2] & 0x7F) << 7) | (b[o + 3] & 0x7F)


static func _be32(b: PackedByteArray, o: int) -> int:
	return (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]


# ---------------------------------------------------------------- OGG

static func _read_ogg(path: String, tags: Dictionary, want_cover: bool) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var packets: Array = []
	var cur := PackedByteArray()
	var guard := 0
	while packets.size() < 2 and guard < 5000:
		guard += 1
		var h := f.get_buffer(27)
		if h.size() < 27 or h.slice(0, 4).get_string_from_ascii() != "OggS":
			break
		var segs := f.get_buffer(h[26])
		var total := 0
		for s in segs:
			total += s
		var body := f.get_buffer(total)
		var off := 0
		for s in segs:
			cur.append_array(body.slice(off, off + s))
			off += s
			if s < 255:
				packets.append(cur)
				cur = PackedByteArray()
				if packets.size() >= 2:
					break
	f.close()
	if packets.size() < 2:
		return
	var c: PackedByteArray = packets[1]
	if c.size() < 8 or c[0] != 3 or c.slice(1, 7).get_string_from_ascii() != "vorbis":
		return
	var p := 7
	p += 4 + c.decode_u32(p)               # vendor string
	if p + 4 > c.size():
		return
	var count := c.decode_u32(p)
	p += 4
	for _i in count:
		if p + 4 > c.size():
			break
		var l := c.decode_u32(p)
		p += 4
		if p + l > c.size():
			break
		var start := p
		p += l
		if l > 2000 and not want_cover:
			var probe := c.slice(start, start + 24).get_string_from_utf8().to_upper()
			if probe.begins_with("METADATA_BLOCK_PICTURE"):
				tags["cover_size"] = l
			continue
		var line := c.slice(start, start + l).get_string_from_utf8()
		var eq := line.find("=")
		if eq < 0:
			continue
		var key := line.substr(0, eq).to_upper()
		var value := line.substr(eq + 1)
		match key:
			"TITLE": tags["title"] = value
			"ARTIST": tags["artist"] = value
			"ALBUM": tags["album"] = value
			"METADATA_BLOCK_PICTURE":
				tags["cover_size"] = l
				if want_cover and tags["cover"] == null:
					tags["cover"] = _parse_flac_picture(Marshalls.base64_to_raw(value))
			"COVERART":
				tags["cover_size"] = l
				if want_cover and tags["cover"] == null:
					tags["cover"] = image_from_bytes(Marshalls.base64_to_raw(value))


static func _parse_flac_picture(b: PackedByteArray) -> Image:
	if b.size() < 32:
		return null
	var p := 4
	p += 4 + _be32(b, p)                    # mime
	if p + 4 > b.size():
		return null
	p += 4 + _be32(b, p)                    # description
	p += 16                                 # w, h, depth, colors
	if p + 4 > b.size():
		return null
	var n := _be32(b, p)
	p += 4
	if p + n > b.size():
		return null
	return image_from_bytes(b.slice(p, p + n))
