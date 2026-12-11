class_name ClientTransport
extends RefCounted
## Abstract socket transport interface.
## Keeps TCP / TLS transport decoupled from packet framing and game state.

signal connected()
signal disconnected(reason: String)
signal data_received(bytes: PackedByteArray)
signal transport_error(message: String)


func connect_to_host(_host: String, _port: int, _timeout_sec: float = 10.0) -> void:
	pass


func send_bytes(_data: PackedByteArray) -> Error:
	return ERR_UNAVAILABLE


func poll(_delta: float = 0.0) -> void:
	pass


func close(_reason: String = "Closed by client") -> void:
	pass


func is_connected_ok() -> bool:
	return false


func get_state_name() -> String:
	return "UNINITIALIZED"
