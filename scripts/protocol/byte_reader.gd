class_name ByteReader
extends RefCounted
## Bounds-checked little-endian binary reader for rAthena packet payloads.

var _buf: PackedByteArray
var _pos: int = 0
var _overflowed: bool = false


func _init(data: PackedByteArray, start_offset: int = 0) -> void:
	_buf = data
	_pos = start_offset


func remaining() -> int:
	return maxi(_buf.size() - _pos, 0)


func position() -> int:
	return _pos


func has_error() -> bool:
	return _overflowed


func skip(count: int) -> void:
	if count < 0 or _pos + count > _buf.size():
		_overflowed = true
		_pos = _buf.size()
		return
	_pos += count


func read_u8() -> int:
	if _pos + 1 > _buf.size():
		_overflowed = true
		return 0
	var v := _buf[_pos]
	_pos += 1
	return v


func read_i8() -> int:
	var v := read_u8()
	return v - 256 if v >= 128 else v


func read_u16() -> int:
	if _pos + 2 > _buf.size():
		_overflowed = true
		return 0
	var v := _buf[_pos] | (_buf[_pos + 1] << 8)
	_pos += 2
	return v


func read_i16() -> int:
	var v := read_u16()
	return v - 65536 if v >= 32768 else v


func read_u32() -> int:
	if _pos + 4 > _buf.size():
		_overflowed = true
		return 0
	var v := _buf[_pos] | (_buf[_pos + 1] << 8) | (_buf[_pos + 2] << 16) | (_buf[_pos + 3] << 24)
	_pos += 4
	return v & 0xFFFFFFFF


func read_i32() -> int:
	var v := read_u32()
	return v - 4294967296 if v >= 2147483648 else v


func read_u64() -> int:
	if _pos + 8 > _buf.size():
		_overflowed = true
		return 0
	var lo := read_u32()
	var hi := read_u32()
	return lo | (hi << 32)


func read_bytes(count: int) -> PackedByteArray:
	if count < 0 or _pos + count > _buf.size():
		_overflowed = true
		return PackedByteArray()
	var slice := _buf.slice(_pos, _pos + count)
	_pos += count
	return slice


func read_fixed_string(length: int) -> String:
	var raw := read_bytes(length)
	if raw.is_empty():
		return ""
	var null_idx := raw.find(0)
	if null_idx >= 0:
		raw = raw.slice(0, null_idx)
	return raw.get_string_from_utf8()


static func ipv4_u32_to_string(ip_u32: int) -> String:
	# rAthena stores IPv4 in network byte order inside a little-endian uint32 (htonl(ip) or raw octets).
	var b0 := ip_u32 & 0xFF
	var b1 := (ip_u32 >> 8) & 0xFF
	var b2 := (ip_u32 >> 16) & 0xFF
	var b3 := (ip_u32 >> 24) & 0xFF
	return "%d.%d.%d.%d" % [b0, b1, b2, b3]
