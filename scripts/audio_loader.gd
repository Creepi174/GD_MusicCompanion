class_name AudioLoader
extends RefCounted
## Loads audio files from anywhere on disk at runtime (mp3, ogg, wav).


static func load_stream(path: String) -> AudioStream:
	match path.get_extension().to_lower():
		"mp3":
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				return null
			var mp3 := AudioStreamMP3.new()
			mp3.data = bytes
			return mp3
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return _load_wav(path)
	return null


## Minimal RIFF/WAVE parser (PCM 8/16 bit, mono/stereo).
static func _load_wav(path: String) -> AudioStreamWAV:
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() < 44 or b.slice(0, 4).get_string_from_ascii() != "RIFF":
		return null
	var tag := 0
	var channels := 0
	var rate := 0
	var bits := 0
	var data := PackedByteArray()
	var pos := 12
	while pos + 8 <= b.size():
		var id := b.slice(pos, pos + 4).get_string_from_ascii()
		var sz := b.decode_u32(pos + 4)
		var start := pos + 8
		if id == "fmt " and start + 16 <= b.size():
			tag = b.decode_u16(start)
			channels = b.decode_u16(start + 2)
			rate = b.decode_u32(start + 4)
			bits = b.decode_u16(start + 14)
			if tag == 0xFFFE and start + 26 <= b.size():
				tag = b.decode_u16(start + 24)
		elif id == "data":
			data = b.slice(start, mini(start + sz, b.size()))
		pos = start + sz + (sz & 1)
	if tag != 1 or channels < 1 or channels > 2 or data.is_empty():
		return null
	var wav := AudioStreamWAV.new()
	wav.mix_rate = rate
	wav.stereo = channels == 2
	if bits == 16:
		wav.format = AudioStreamWAV.FORMAT_16_BITS
	elif bits == 8:
		wav.format = AudioStreamWAV.FORMAT_8_BITS
		for i in data.size():          # unsigned -> signed
			data[i] = (data[i] + 128) & 0xFF
	else:
		return null
	wav.data = data
	return wav
