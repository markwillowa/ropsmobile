class_name TcpTransport
extends ClientTransport
## Godot StreamPeerTCP transport for private rAthena development testing.
## Can be swapped for a TLS-wrapped transport before public deployment.

var _peer := StreamPeerTCP.new()
var _connecting: bool = false
var _was_connected: bool = false
var _elapsed_connect: float = 0.0
var _timeout_sec: float = 10.0
var _target_host: String = ""
var _target_port: int = 0


func connect_to_host(host: String, port: int, timeout_sec: float = 10.0) -> void:
	close("")
	_target_host = host
	_target_port = port
	_timeout_sec = maxf(timeout_sec, 1.0)
	_elapsed_connect = 0.0
	_was_connected = false

	var err := _peer.connect_to_host(host, port)
	if err != OK:
		_connecting = false
		print("TcpTransport: cannot start a connection to %s:%d (err %d)" % [host, port, err])
		transport_error.emit("Could not start a connection to the server (error %d)." % err)
		return
	_connecting = true


func send_bytes(data: PackedByteArray) -> Error:
	if not is_connected_ok():
		return ERR_CONNECTION_ERROR
	var err := _peer.put_data(data)
	if err != OK:
		transport_error.emit("Socket write failed (err %d)" % err)
		close("Write failure")
	return err


func poll(delta: float = 0.0) -> void:
	if not _connecting and not _was_connected:
		return

	_peer.poll()
	var st := _peer.get_status()

	if _connecting:
		if st == StreamPeerTCP.STATUS_CONNECTED:
			_connecting = false
			_was_connected = true
			_peer.set_no_delay(true)
			connected.emit()
		elif st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			_connecting = false
			print("TcpTransport: could not connect to %s:%d" % [_target_host, _target_port])
			transport_error.emit("Could not connect to the server.")
			return
		else:
			_elapsed_connect += delta
			if _elapsed_connect >= _timeout_sec:
				_connecting = false
				_peer.disconnect_from_host()
				print("TcpTransport: %s:%d timed out after %.0f s" % [_target_host, _target_port, _timeout_sec])
				transport_error.emit("The server did not answer (timed out after %.0f s)." % _timeout_sec)
			return

	if _was_connected:
		if st == StreamPeerTCP.STATUS_CONNECTED:
			var avail := _peer.get_available_bytes()
			if avail > 0:
				var res := _peer.get_data(avail)
				if int(res[0]) == OK:
					var chunk: PackedByteArray = res[1]
					if not chunk.is_empty():
						data_received.emit(chunk)
				else:
					close("Socket read error (%d)" % int(res[0]))
		elif st == StreamPeerTCP.STATUS_NONE or st == StreamPeerTCP.STATUS_ERROR:
			_was_connected = false
			print("TcpTransport: connection lost to %s:%d" % [_target_host, _target_port])
			disconnected.emit("Connection to the server was lost.")


func close(reason: String = "Closed by client") -> void:
	var notify := (_was_connected or _connecting) and not reason.is_empty()
	_connecting = false
	_was_connected = false
	_peer.disconnect_from_host()
	_peer = StreamPeerTCP.new()
	if notify:
		disconnected.emit(reason)


func is_connected_ok() -> bool:
	return _was_connected and _peer.get_status() == StreamPeerTCP.STATUS_CONNECTED


func get_state_name() -> String:
	if _connecting:
		return "CONNECTING"
	if _was_connected:
		return "CONNECTED"
	return "DISCONNECTED"
