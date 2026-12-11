class_name PacketBuffer
extends RefCounted
## TCP byte-stream framing buffer for rAthena packets.
##
## Treats TCP strictly as an unstructured byte stream:
## - Buffers partial reads across multiple TCP read calls
## - Splits combined packets received in a single TCP read
## - Validates variable-length headers (length >= 4 and <= MAX_PACKET_SIZE)
## - Fails fast on unknown packet IDs instead of silently corrupting framing

const MAX_PACKET_SIZE: int = 65535

var _buf := PackedByteArray()


func clear() -> void:
	_buf.clear()


func available_bytes() -> int:
	return _buf.size()


func push_bytes(chunk: PackedByteArray) -> void:
	if chunk.is_empty():
		return
	_buf.append_array(chunk)


## Consumes an exact raw byte count (used for unframed 4-byte account ID echoes).
func pop_raw_bytes(count: int) -> Dictionary:
	if count < 0:
		return {"status": "error", "error": "Negative raw byte count requested"}
	if _buf.size() < count:
		return {"status": "need_more"}
	var raw := _buf.slice(0, count)
	_buf = _buf.slice(count)
	return {"status": "ok", "data": raw}


## Extracts the next complete packet using packet_lengths: { packet_id: int_len }.
## int_len == -1 indicates a variable-length packet with uint16 total length at [2..4).
func pop_next_packet(packet_lengths: Dictionary) -> Dictionary:
	if _buf.size() < 2:
		return {"status": "need_more"}

	var packet_id: int = _buf[0] | (_buf[1] << 8)
	if not packet_lengths.has(packet_id):
		return {
			"status": "error",
			"packet_id": packet_id,
			"error": "Unknown packet ID 0x%04X (cannot safely determine packet length)" % packet_id,
		}

	var expected_len: int = int(packet_lengths[packet_id])
	if expected_len == -1:
		if _buf.size() < 4:
			return {"status": "need_more"}
		var var_len: int = _buf[2] | (_buf[3] << 8)
		if var_len < 4 or var_len > MAX_PACKET_SIZE:
			return {
				"status": "error",
				"packet_id": packet_id,
				"error": "Invalid variable-length size %d for packet 0x%04X" % [var_len, packet_id],
			}
		if _buf.size() < var_len:
			return {"status": "need_more"}
		var payload := _buf.slice(0, var_len)
		_buf = _buf.slice(var_len)
		return {"status": "ok", "packet_id": packet_id, "payload": payload}

	if expected_len < 2 or expected_len > MAX_PACKET_SIZE:
		return {
			"status": "error",
			"packet_id": packet_id,
			"error": "Invalid configured fixed length %d for packet 0x%04X" % [expected_len, packet_id],
		}

	if _buf.size() < expected_len:
		return {"status": "need_more"}

	var fixed_payload := _buf.slice(0, expected_len)
	_buf = _buf.slice(expected_len)
	return {"status": "ok", "packet_id": packet_id, "payload": fixed_payload}
