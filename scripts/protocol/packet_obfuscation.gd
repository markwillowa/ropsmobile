class_name PacketObfuscation
extends RefCounted
## rAthena client-to-server packet ID obfuscation (3-key LCG).
##
## IMPORTANT: Packet obfuscation is NOT transport encryption. It only XORs the
## 2-byte outgoing packet ID to match rAthena's clif_parse obfuscation check.
## Never use obfuscation as a substitute for TLS on untrusted networks.

var enabled: bool = false
var keys: Array[int] = [0, 0, 0]
var _cur_key: int = 0
var _packets_sent: int = 0
var obfuscate_first_packet: bool = true


func configure(is_enabled: bool, k0: int, k1: int, k2: int, obf_first: bool = true) -> void:
	enabled = is_enabled
	keys = [k0 & 0xFFFFFFFF, k1 & 0xFFFFFFFF, k2 & 0xFFFFFFFF]
	obfuscate_first_packet = obf_first
	reset()


func reset() -> void:
	_cur_key = keys[0] & 0xFFFFFFFF if keys.size() >= 1 else 0
	_packets_sent = 0


## Advances the LCG key and returns the obfuscated 16-bit packet ID if active.
func transform_outgoing_id(packet_id: int) -> int:
	var raw_id := packet_id & 0xFFFF
	var idx := _packets_sent
	_packets_sent += 1
	if not enabled:
		return raw_id
	if idx == 0 and not obfuscate_first_packet:
		return raw_id
	_cur_key = _lcg_step(_cur_key, keys[1], keys[2])
	var mask := (_cur_key >> 16) & 0x7FFF
	return (raw_id ^ mask) & 0xFFFF


func transform_packet(packet_bytes: PackedByteArray) -> PackedByteArray:
	if packet_bytes.size() < 2:
		return packet_bytes
	var raw_id := packet_bytes[0] | (packet_bytes[1] << 8)
	var new_id := transform_outgoing_id(raw_id)
	if new_id == raw_id:
		return packet_bytes
	var out := packet_bytes.duplicate()
	out[0] = new_id & 0xFF
	out[1] = (new_id >> 8) & 0xFF
	return out


## Exact 32-bit unsigned (a * b + c) & 0xFFFFFFFF without 64-bit signed overflow.
static func _lcg_step(cur: int, mul_k: int, add_k: int) -> int:
	var prod := _mul_u32(cur & 0xFFFFFFFF, mul_k & 0xFFFFFFFF)
	return (prod + (add_k & 0xFFFFFFFF)) & 0xFFFFFFFF


static func _mul_u32(a: int, b: int) -> int:
	var a_lo := a & 0xFFFF
	var a_hi := (a >> 16) & 0xFFFF
	var b_lo := b & 0xFFFF
	var b_hi := (b >> 16) & 0xFFFF
	var lo := a_lo * b_lo
	var mid := ((a_hi * b_lo + a_lo * b_hi) & 0xFFFF) << 16
	return (lo + mid) & 0xFFFFFFFF
