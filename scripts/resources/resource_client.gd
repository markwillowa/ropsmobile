class_name ResourceClient
extends Node
## Downloads files from the ROPS resource server (tools/resource_server, TCP 7338 by default).
##
## Requests run in HTTPRequest nodes polled from the main loop (use_threads off): with threads on,
## Godot's HTTP client is in blocking mode, and cancelling or timing out a request whose socket
## stalled makes the main thread wait for that thread for ever (the app froze on "Checking cached
## resources..."). Polled requests read DOWNLOAD_CHUNK bytes a frame and can always be cancelled.
##
## timeout_s is a stall timeout: a request that receives no new bytes for that long (including
## while connecting) is cancelled and retried, however long the whole file takes. At most
## max_concurrent downloads run at once, the same file is never fetched twice at the same time
## (later callers share the first request), failures are retried with backoff, and 404s are not
## retried.
##
## fetch(rel_path, dest_path, callback) calls callback.call(ok: bool, error: String, http_code: int)
## once, after the file is fully written to dest_path (or removed on failure).

signal download_started(rel_path: String)
signal download_progress(rel_path: String, bytes: int, total: int)
signal download_finished(rel_path: String, ok: bool, error: String)

const DEFAULT_PORT := 7338
const RETRY_DELAYS_S: Array[float] = [1.0, 3.0, 8.0]
const MAX_BODY_BYTES := 64 * 1024 * 1024
const DOWNLOAD_CHUNK := 512 * 1024

## Resource server address. Empty host = disabled (callers fall back to what is on disk).
var host: String = ""
var port: int = DEFAULT_PORT
## "https" for anything over the internet. "http" only for a development server you control.
var scheme: String = "https"
var enabled: bool = true
var max_concurrent: int = 4
var timeout_s: float = 20.0
var verbose: bool = false
## Optional PEM certificate to trust instead of the system CAs (a self-signed test server).
var trusted_cert_path: String = ""

var _queue: Array[Dictionary] = []
var _jobs: Dictionary = {}       # key -> job Dictionary (queued or active)
var _active: Dictionary = {}     # HTTPRequest -> job
var _seen: Dictionary = {}       # HTTPRequest -> [bytes received, ticks_msec when that changed]
var _idle: Array[HTTPRequest] = []
var _tls: TLSOptions = null


func configure(cfg: Dictionary) -> void:
	host = str(cfg.get("host", host)).strip_edges()
	port = int(cfg.get("port", port))
	scheme = str(cfg.get("scheme", scheme)).to_lower()
	enabled = bool(cfg.get("enabled", enabled))
	max_concurrent = clampi(int(cfg.get("max_concurrent", max_concurrent)), 1, 6)
	timeout_s = maxf(float(cfg.get("timeout_s", timeout_s)), 3.0)
	verbose = bool(cfg.get("verbose", verbose))
	trusted_cert_path = str(cfg.get("trusted_cert", trusted_cert_path))
	if scheme != "https" and scheme != "http":
		push_warning("[ResourceClient] unknown scheme %s, using https" % scheme)
		scheme = "https"
	_tls = null
	if scheme == "https" and not trusted_cert_path.is_empty():
		var cert := X509Certificate.new()
		if cert.load(trusted_cert_path) == OK:
			_tls = TLSOptions.client(cert)
		else:
			push_warning("[ResourceClient] could not load trusted certificate %s" % trusted_cert_path)
	if scheme == "http" and is_enabled():
		print("[ResourceClient] WARNING: plain HTTP to %s (development only)" % host)
	if is_enabled():
		print("[ResourceClient] Resource server %s" % base_url())


func is_enabled() -> bool:
	return enabled and not host.is_empty() and port > 0


func base_url() -> String:
	var h := host
	if h.contains(":") and not h.begins_with("["):
		h = "[%s]" % h # IPv6 literal
	return "%s://%s:%d" % [scheme, h, port]


func is_busy(rel_path: String, dest_path: String) -> bool:
	return _jobs.has(rel_path + "|" + dest_path)


## Queues a download of rel_path (e.g. "sprites/job0_m_hair1.png") into dest_path.
func fetch(rel_path: String, dest_path: String, callback: Callable) -> void:
	if not is_enabled():
		callback.call(false, "resource server not configured", 0)
		return
	var key := rel_path + "|" + dest_path
	if _jobs.has(key):
		(_jobs[key]["callbacks"] as Array).append(callback)
		return
	var job := {"key": key, "rel": rel_path, "dest": dest_path, "attempt": 0, "callbacks": [callback]}
	_jobs[key] = job
	_queue.append(job)
	_pump()


func _pump() -> void:
	while not _queue.is_empty() and _active.size() < max_concurrent:
		var job: Dictionary = _queue.pop_front()
		_start(job)


func _take_request() -> HTTPRequest:
	if not _idle.is_empty():
		return _idle.pop_back()
	var req := HTTPRequest.new()
	req.use_threads = false
	req.download_chunk_size = DOWNLOAD_CHUNK
	req.body_size_limit = MAX_BODY_BYTES
	add_child(req)
	req.request_completed.connect(_on_completed.bind(req))
	return req


func _start(job: Dictionary) -> void:
	var req := _take_request()
	req.timeout = 0.0 # the stall timeout in _process replaces Godot's whole-request timeout
	req.download_file = str(job["dest"])
	if _tls != null:
		req.set_tls_options(_tls)
	_active[req] = job
	_seen[req] = [0, Time.get_ticks_msec()]
	var url := "%s/%s" % [base_url(), str(job["rel"]).uri_encode().replace("%2F", "/")]
	if verbose:
		print("[ResourceClient] GET %s" % url)
	download_started.emit(str(job["rel"]))
	var err := req.request(url, PackedStringArray(["Accept-Encoding: identity"]))
	if err != OK:
		_active.erase(req)
		_seen.erase(req)
		_idle.append(req)
		_retry_or_fail(job, "request error %d" % err, 0)


func _process(_delta: float) -> void:
	if _active.is_empty():
		return
	var now := Time.get_ticks_msec()
	var stalled: Array[HTTPRequest] = []
	for req in _active:
		var r := req as HTTPRequest
		var got := r.get_downloaded_bytes()
		var seen: Array = _seen.get(r, [0, now])
		if got != int(seen[0]):
			_seen[r] = [got, now]
		elif now - int(seen[1]) > int(timeout_s * 1000.0):
			stalled.append(r)
		download_progress.emit(str(_active[req]["rel"]), got, r.get_body_size())
	for r in stalled:
		if _active.has(r):
			print("[ResourceClient] %s: no data for %.0f s, cancelling" % [_active[r]["rel"], timeout_s])
			r.cancel_request() # safe: polled requests never block
			_on_completed(HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray(), PackedByteArray(), r)


func _on_completed(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray, req: HTTPRequest) -> void:
	var job: Dictionary = _active.get(req, {})
	_active.erase(req)
	_seen.erase(req)
	req.download_file = ""
	_idle.append(req)
	if job.is_empty():
		_pump()
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_finish(job, true, "", code)
	elif result == HTTPRequest.RESULT_SUCCESS and code == 404:
		_remove_file(str(job["dest"]))
		_finish(job, false, "not found on the resource server", code)
	elif result == HTTPRequest.RESULT_SUCCESS and code >= 400 and code < 500 and code != 408 and code != 429:
		_remove_file(str(job["dest"]))
		_finish(job, false, "HTTP %d" % code, code)
	else:
		_remove_file(str(job["dest"]))
		_retry_or_fail(job, _describe(result, code), code)
	_pump()


func _retry_or_fail(job: Dictionary, reason: String, code: int) -> void:
	var attempt := int(job["attempt"])
	if attempt >= RETRY_DELAYS_S.size():
		_finish(job, false, reason, code)
		return
	job["attempt"] = attempt + 1
	var delay: float = RETRY_DELAYS_S[attempt]
	print("[ResourceClient] %s failed (%s), retry %d in %.0f s" % [job["rel"], reason, attempt + 1, delay])
	if not is_inside_tree():
		_finish(job, false, reason, code)
		return
	get_tree().create_timer(delay).timeout.connect(func():
		_queue.append(job)
		_pump()
	)


func _finish(job: Dictionary, ok: bool, error: String, code: int) -> void:
	_jobs.erase(str(job["key"]))
	if not ok:
		print("[ResourceClient] %s: %s" % [job["rel"], error])
	download_finished.emit(str(job["rel"]), ok, error)
	for cb in job["callbacks"]:
		(cb as Callable).call(ok, error, code)


static func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _describe(result: int, code: int) -> String:
	match result:
		HTTPRequest.RESULT_SUCCESS:
			return "HTTP %d" % code
		HTTPRequest.RESULT_CANT_CONNECT:
			return "connection refused or server unavailable"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "host name could not be resolved"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "connection error"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLS handshake failed (certificate not trusted or wrong host name)"
		HTTPRequest.RESULT_TIMEOUT:
			return "no data from the server for a while (timed out)"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "file too large"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "could not write the download to the device"
		_:
			return "request failed (result %d)" % result
