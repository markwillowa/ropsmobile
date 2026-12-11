class_name ByteWriter
extends RefCounted
## Little-endian binary writer for rAthena packet serialization.

var _buf := PackedByteArray()


func to_bytes() -> PackedByteArray:
	return _buf.duplicate()


func size() -> int:
	return _buf.size()


func write_u8(v: int) -> void:
	_buf.append(v & 0xFF)


func write_u16(v: int) -> void:
	_buf.append(v & 0xFF)
	_buf.append((v >> 8) & 0xFF)


func write_i16(v: int) -> void:
	write_u16(v & 0xFFFF)


func write_u32(v: int) -> void:
	_buf.append(v & 0xFF)
	_buf.append((v >> 8) & 0xFF)
	_buf.append((v >> 16) & 0xFF)
	_buf.append((v >> 24) & 0xFF)


func write_bytes(data: PackedByteArray) -> void:
	_buf.append_array(data)


func write_fixed_string(text: String, length: int) -> void:
	var encoded := text.to_utf8_buffer()
	var out := PackedByteArray()
	out.resize(length)
	out.fill(0)
	var copy_len := mini(encoded.size(), maxi(length - 1, 0)) if length > 0 else 0
	for i in range(copy_len):
		out[i] = encoded[i]
	_buf.append_array(out)


## Overwrites the 2-byte packet ID at offset 0 (used for obfuscation without touching payload).
func patch_u16_at(offset: int, value: int) -> void:
	if offset < 0 or offset + 2 > _buf.size():
		return
	_buf[offset] = value & 0xFF
	_buf[offset + 1] = (value >> 8) & 0xFF
