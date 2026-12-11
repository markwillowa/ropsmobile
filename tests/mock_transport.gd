class_name MockTransport
extends ClientTransport
## Deterministic in-memory transport double for unit-testing GameSession.
## Records outgoing bytes and allows tests to inject fragmented/combined server chunks.

var is_open: bool = false
var last_host: String = ""
var last_port: int = 0
var sent_packets: Array[PackedByteArray] = []
var auto_connect: bool = true


func connect_to_host(host: String, port: int, _timeout_sec: float = 10.0) -> void:
	last_host = host
	last_port = port
	is_open = true
	if auto_connect:
		connected.emit()


func send_bytes(data: PackedByteArray) -> Error:
	if not is_open:
		return ERR_CONNECTION_ERROR
	sent_packets.append(data.duplicate())
	return OK


func close(reason: String = "Closed by client") -> void:
	var was_open := is_open
	is_open = false
	if was_open and not reason.is_empty():
		disconnected.emit(reason)


func is_connected_ok() -> bool:
	return is_open


func push_server_bytes(chunk: PackedByteArray) -> void:
	data_received.emit(chunk)


func simulate_drop(reason: String = "Simulated TCP drop") -> void:
	is_open = false
	disconnected.emit(reason)
