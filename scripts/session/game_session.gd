class_name GameSession
extends Node
## Authoritative client session state machine for rAthena login -> char -> map -> play.
##
## Strictly separates TCP transport, packet framing, obfuscation, and UI.
## Never logs passwords or session tokens (login_id1 / login_id2).

enum State {
	DISCONNECTED,
	CONNECTING_LOGIN,
	AUTHENTICATING_LOGIN,
	CHAR_SERVER_SELECT,
	CONNECTING_CHAR,
	AWAITING_CHAR_ECHO,
	CHAR_LIST_READY,
	SELECTING_CHAR,
	CONNECTING_MAP,
	AWAITING_MAP_ECHO,
	LOADING_MAP,
	IN_GAME,
	RECONNECT_REQUIRED,
	ERROR,
}

const HOTBAR_SIZE := 12
const POTION_SLOTS := 2
## Attack button: the nearest monster within this many cells is the target.
const ATTACK_SEARCH_CELLS := 14
const CHAT_HISTORY_MAX := 50
const KEEPALIVE_INTERVAL_SEC := 12.0
# Mobile networks can take a few seconds to wake up after the app comes back to the front.
const RESUME_PING_TIMEOUT_SEC := 10.0

signal state_changed(new_state: int, status_text: String)
signal login_failed(message: String)
signal char_servers_received(servers: Array)
signal character_list_received(characters: Array)
signal character_create_result(ok: bool, message: String, slot: int)
signal map_entered(map_name: String, grid_pos: Vector2i)
signal player_stats_updated(stats: Dictionary)
signal player_move_confirmed(src: Vector2i, dst: Vector2i, move_start_time: int)
signal player_position_corrected(pos: Vector2i)
signal skills_updated(skills: Array, skill_points: int)
signal skill_cast_result(ok: bool, skill_id: int, level: int, message: String, target_id: int, ground_pos: Vector2i)
signal hotbar_updated(slots: Array)
## Potion quick slots hold item ids (0 = empty); the HUD shows how many of each are left.
signal potion_slots_updated(item_ids: Array)
## A chat line for the chat box. kind: "public", "self", "broadcast", "broadcast2", "npc", "system".
signal chat_received(kind: String, text: String)
## Feature windows (Inventory, Equipment, Party, Guild, Friends) listen to these.
## Only stats are fed by the server today; the other lists stay empty until their
## packets are decoded (see README section 11).
signal inventory_updated(items: Array)
signal item_action_result(ok: bool, message: String)
signal party_updated(party: Dictionary)
signal guild_updated(guild: Dictionary)
signal friends_updated(friends: Array)
signal ping_updated(ping_ms: int)
signal session_error(message: String)
signal reconnect_prompted(reason: String)
## Auto-reconnect after a dropped connection: progress text for the HUD, then reconnected().
signal reconnect_status(text: String)
signal reconnected()
## Other units on the map (monsters, NPCs, other players). unit is the decoded entry dictionary
## from RAthenaPackets.decode_zc_unit_entry; "id" is the key the other unit signals use.
signal unit_appeared(unit: Dictionary)
signal unit_moved(id: int, src: Vector2i, dst: Vector2i, speed_ms_per_cell: int)
signal unit_stopped(id: int, pos: Vector2i)
signal unit_vanished(id: int, vanish_type: int)
## Attacks and hits between any units, the player included (decode_zc_notify_act).
signal unit_acted(act: Dictionary)
## NPC talk. event["type"] is one of:
##   "text"   + "text": a line to add to the dialog (script `mes`)
##   "next"   : show a Next button (npc_next)
##   "close"  : show a Close button (npc_close)
##   "menu"   + "options": choices (npc_choose, 1-based; npc_cancel_menu)
##   "number" / "string": ask for a number or a text (npc_input_number / npc_input_text)
##   "clear"  : empty the dialog text
##   "end"    : the dialog is over (closed by the player, or the map changed)
## Every event carries "npc_id".
signal npc_dialog(event: Dictionary)

var auto_select_single_server: bool = true
## The NPC whose dialog is open (0 = none).
var npc_dialog_id: int = 0
## Units currently in sight, id -> last decoded entry (positions kept up to date).
var units: Dictionary = {}
var ping_ms: int = 0
var _last_ping_sent_msec: int = 0

var profile: ProtocolProfile
var transport: ClientTransport
var buffer := PacketBuffer.new()
var obfuscation := PacketObfuscation.new()

var state: int = State.DISCONNECTED
var status_text: String = "Disconnected"

## Session credentials/routing (never logged)
var _login_host: String = "52.63.183.124"
var _login_port: int = 6900
var _pending_username: String = ""
var _pending_password: String = ""
var account_id: int = 0
var _login_id1: int = 0
var _login_id2: int = 0
var sex: int = 0
var char_servers: Array[Dictionary] = []
var selected_char_server: Dictionary = {}
var characters: Array[Dictionary] = []
var selected_character: Dictionary = {}
var _pending_create_slot: int = -1
var current_map: String = ""
var confirmed_pos := Vector2i.ZERO
## Map size in cells. The server never sends it (ZC_ACCEPT_ENTER's xSize/ySize are the
## character's own size, always 5 in rAthena), so it stays 0 until map files are loaded
## (README step 3). 0 means unknown.
var map_x_size: int = 0
var map_y_size: int = 0

## Player stats & skills (authoritative server state)
var player_stats: Dictionary = {
	"name": "",
	"base_level": 1,
	"job_level": 1,
	"job": 0,
	"hp": 0,
	"max_hp": 0,
	"sp": 0,
	"max_sp": 0,
	"skill_point": 0,
	"speed": 150,
	"status_point": 0,
	"zeny": 0,
	"base_exp": 0,
	"next_base_exp": 0,
	"job_exp": 0,
	"next_job_exp": 0,
	"str": 1, "agi": 1, "vit": 1, "int": 1, "dex": 1, "luk": 1,
	"str_base": 1, "agi_base": 1, "vit_base": 1, "int_base": 1, "dex_base": 1, "luk_base": 1,
	"str_plus": 0, "agi_plus": 0, "vit_plus": 0, "int_plus": 0, "dex_plus": 0, "luk_plus": 0,
}
var skills: Array[Dictionary] = []
var hotbar_slots: Array[int] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
var potion_slots: Array[int] = [0, 0]
## Recent chat lines, oldest first: [{ "kind", "text" }].
var chat_log: Array[Dictionary] = []

## Item entries: { "index", "item_id", "name", "amount", "equip_slot" (0 = not equipped),
## "equippable", "type" }. Equipment is the subset with equip_slot != 0.
var inventory: Array[Dictionary] = []
var _inventory_loading: bool = false
var _pending_inventory: Array[Dictionary] = []
## { "name", "members": [{ "name", "map", "online", "leader" }] }; empty = not in a party.
var party: Dictionary = {}
## { "name", "level", "master", "members": [{ "name", "position", "online" }] }; empty = no guild.
var guild: Dictionary = {}
## [{ "name", "online" }]
var friends: Array[Dictionary] = []

## Keepalive / background resume tracking
var _keepalive_elapsed: float = 0.0
var _awaiting_resume_pong: bool = false
var _resume_pong_elapsed: float = 0.0
var _was_paused_in_game: bool = false

## Auto-reconnect. A connection lost in game is not a logout: the session logs in again with the same
## account, character server and character every RECONNECT_RETRY_SEC until it is back in game or the
## player chooses Log Out (disconnect_session). The password is kept in memory for this only, never
## written anywhere, and dropped on Log Out.
const RECONNECT_RETRY_SEC := 5.0
var auto_reconnect: bool = true
var reconnecting: bool = false
var reconnect_attempts: int = 0
var _saved_password: String = ""
var _reconnect_server_index: int = 0
var _reconnect_slot: int = -1
var _reconnect_timer: float = -1.0


func _init(p_profile: ProtocolProfile = null, p_transport: ClientTransport = null) -> void:
	profile = p_profile if p_profile != null else ProtocolProfile.create_rathena_20211103_pinned()
	_attach_transport(p_transport if p_transport != null else TcpTransport.new())


func _attach_transport(new_transport: ClientTransport) -> void:
	if transport != null:
		if transport.connected.is_connected(_on_transport_connected):
			transport.connected.disconnect(_on_transport_connected)
		if transport.disconnected.is_connected(_on_transport_disconnected):
			transport.disconnected.disconnect(_on_transport_disconnected)
		if transport.data_received.is_connected(_on_transport_data):
			transport.data_received.disconnect(_on_transport_data)
		if transport.transport_error.is_connected(_on_transport_error):
			transport.transport_error.disconnect(_on_transport_error)

	transport = new_transport
	transport.connected.connect(_on_transport_connected)
	transport.disconnected.connect(_on_transport_disconnected)
	transport.data_received.connect(_on_transport_data)
	transport.transport_error.connect(_on_transport_error)


func set_profile(new_profile: ProtocolProfile) -> void:
	profile = new_profile


func _process(delta: float) -> void:
	step(delta)


## Explicit tick method so headless tests can drive session polling deterministically.
func step(delta: float) -> void:
	if transport != null:
		transport.poll(delta)

	if reconnecting and _reconnect_timer >= 0.0:
		_reconnect_timer -= delta
		if _reconnect_timer < 0.0:
			_attempt_reconnect()

	if state == State.IN_GAME:
		_keepalive_elapsed += delta
		if _keepalive_elapsed >= KEEPALIVE_INTERVAL_SEC:
			_keepalive_elapsed = 0.0
			_last_ping_sent_msec = Time.get_ticks_msec()
			_send_map_packet(RAthenaPackets.encode_cz_request_time(profile, _last_ping_sent_msec))

		if _awaiting_resume_pong:
			_resume_pong_elapsed += delta
			if _resume_pong_elapsed >= RESUME_PING_TIMEOUT_SEC:
				_awaiting_resume_pong = false
				_enter_reconnect_required("Session timed out after returning from background.")
	elif state == State.CHAR_LIST_READY or state == State.CHAR_SERVER_SELECT:
		# The login and char servers close a connection that sends nothing for stall_time
		# (60 s by default), which logged players out while they sat on Character Select or
		# Create Character. The real client pings both every 12 s.
		_keepalive_elapsed += delta
		if _keepalive_elapsed >= KEEPALIVE_INTERVAL_SEC and transport != null:
			_keepalive_elapsed = 0.0
			if state == State.CHAR_LIST_READY:
				transport.send_bytes(RAthenaPackets.encode_ch_ping(account_id))
			elif not _pending_username.is_empty():
				transport.send_bytes(RAthenaPackets.encode_ca_connect_info_changed(_pending_username))


func _notification(what: int) -> void:
	# Going to the background keeps the session (the resume check below runs on return). A force
	# stop kills the process: the server drops the connection and the next launch starts at login.
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		on_app_paused()
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		on_app_resumed()


func on_app_paused() -> void:
	if state == State.IN_GAME:
		_was_paused_in_game = true


func on_app_resumed() -> void:
	if not _was_paused_in_game:
		return
	_was_paused_in_game = false
	if state != State.IN_GAME:
		return
	if transport == null or not transport.is_connected_ok():
		_enter_reconnect_required("Connection dropped while the app was in the background.")
		return
	_awaiting_resume_pong = true
	_resume_pong_elapsed = 0.0
	_last_ping_sent_msec = Time.get_ticks_msec()
	_send_map_packet(RAthenaPackets.encode_cz_request_time(profile, _last_ping_sent_msec))


func begin_login(host: String, port: int, username: String, password: String) -> void:
	reset_session_data()
	_login_host = host.strip_edges()
	_login_port = port
	_pending_username = username.strip_edges()
	_pending_password = password
	_saved_password = password
	if _login_host.is_empty() or _login_port <= 0:
		_set_error("Invalid login server host or port.")
		return
	if _pending_username.is_empty() or _pending_password.is_empty():
		_pending_password = ""
		_set_error("Username and password are required.")
		return

	obfuscation.configure(false, 0, 0, 0)
	_set_state(State.CONNECTING_LOGIN, "Connecting to the login server...")
	transport.connect_to_host(_login_host, _login_port, 10.0)


func connect_to_char_server(server_index: int = 0) -> void:
	if server_index < 0 or server_index >= char_servers.size():
		_set_error("No character server available to connect.")
		return
	selected_char_server = char_servers[server_index]
	_reconnect_server_index = server_index
	var char_host := str(selected_char_server.get("ip", _login_host))
	var char_port := int(selected_char_server.get("port", 6121))
	if char_host == "0.0.0.0":
		char_host = _login_host

	buffer.clear()
	obfuscation.configure(false, 0, 0, 0)
	_set_state(State.CONNECTING_CHAR, "Connecting to the character server...")
	transport.connect_to_host(char_host, char_port, 10.0)


## Sends CH_MAKE_CHAR for an empty slot. sex: 0 = female, 1 = male.
func request_create_character(char_name: String, slot_index: int, hair_style: int, hair_color: int, sex: int) -> void:
	if state != State.CHAR_LIST_READY:
		character_create_result.emit(false, "Not connected to the character server.", slot_index)
		return
	if _pending_create_slot >= 0:
		return
	var trimmed := char_name.strip_edges()
	if trimmed.length() < 4 or trimmed.to_utf8_buffer().size() > 23:
		character_create_result.emit(false, "Name must be 4-23 characters.", slot_index)
		return
	for ch in characters:
		if int(ch.get("slot", -1)) == slot_index:
			character_create_result.emit(false, "Slot #%d is already used." % (slot_index + 1), slot_index)
			return
	_pending_create_slot = slot_index
	transport.send_bytes(RAthenaPackets.encode_ch_make_char(profile, trimmed, slot_index, hair_color, hair_style, sex))


func select_character(slot_index: int) -> void:
	if state != State.CHAR_LIST_READY:
		return
	var chosen := {}
	for ch in characters:
		if int(ch.get("slot", -1)) == slot_index:
			chosen = ch
			break
	if chosen.is_empty():
		_set_error("Selected character slot %d not found." % slot_index)
		return

	selected_character = chosen
	_reconnect_slot = slot_index
	player_stats["name"] = str(chosen.get("name", ""))
	player_stats["base_level"] = int(chosen.get("base_level", 1))
	player_stats["job_level"] = int(chosen.get("job_level", 1))
	player_stats["job"] = int(chosen.get("job", 0))
	player_stats["hp"] = int(chosen.get("hp", 0))
	player_stats["max_hp"] = int(chosen.get("max_hp", 0))
	player_stats["sp"] = int(chosen.get("sp", 0))
	player_stats["max_sp"] = int(chosen.get("max_sp", 0))
	player_stats["skill_point"] = int(chosen.get("sp_point", 0))
	player_stats["speed"] = int(chosen.get("speed", 150))

	_set_state(State.SELECTING_CHAR, "Selecting character %s..." % player_stats["name"])
	transport.send_bytes(RAthenaPackets.encode_ch_select_char(profile, slot_index))


func request_move(dst: Vector2i) -> void:
	if state != State.IN_GAME:
		return
	var clamped := Vector2i(clampi(dst.x, 0, 1023), clampi(dst.y, 0, 1023))
	_send_map_packet(RAthenaPackets.encode_cz_request_move(profile, clamped.x, clamped.y))


## Spends status points on a base stat (SP_STR..SP_LUK). The server answers with
## ZC_STATUS_CHANGE_ACK; the UI waits for that rather than predicting the result.
func request_raise_stat(sp_id: int, amount: int = 1) -> void:
	if state != State.IN_GAME:
		return
	if RAthenaPackets.stat_key_for_sp(sp_id) == "":
		return
	_send_map_packet(RAthenaPackets.encode_cz_status_change(profile, sp_id, amount))


func request_use_item(index: int) -> void:
	if state != State.IN_GAME or get_item(index).is_empty():
		return
	_send_map_packet(RAthenaPackets.encode_cz_use_item(profile, index, account_id))


func request_equip_item(index: int) -> void:
	var it := get_item(index)
	if state != State.IN_GAME or it.is_empty() or int(it.get("location", 0)) == 0:
		return
	_send_map_packet(RAthenaPackets.encode_cz_req_wear_equip(profile, index, int(it["location"])))


func request_unequip_item(index: int) -> void:
	if state != State.IN_GAME or get_item(index).is_empty():
		return
	_send_map_packet(RAthenaPackets.encode_cz_req_takeoff_equip(profile, index))


func get_item(index: int) -> Dictionary:
	for it in inventory:
		if int(it.get("index", -1)) == index:
			return it
	return {}


func get_equipped_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in inventory:
		if int(it.get("equip_slot", 0)) != 0:
			out.append(it)
	return out


func request_upgrade_skill(skill_id: int) -> void:
	if state != State.IN_GAME:
		return
	_send_map_packet(RAthenaPackets.encode_cz_upgrade_skilllevel(profile, skill_id))


func request_cast_skill(skill_id: int, target_id: int = 0, ground_cell: Vector2i = Vector2i(-1, -1)) -> void:
	if state != State.IN_GAME:
		return
	var skill := get_skill(skill_id)
	if skill.is_empty():
		skill_cast_result.emit(false, skill_id, 0, "Skill not found on character.", 0, Vector2i(-1, -1))
		return
	var lv := int(skill.get("level", 0))
	if lv <= 0:
		skill_cast_result.emit(false, skill_id, 0, "Skill is not learned yet.", 0, Vector2i(-1, -1))
		return

	var target_type := int(skill.get("target_type", SkillCatalog.TargetType.PASSIVE))
	if target_type == SkillCatalog.TargetType.PASSIVE:
		skill_cast_result.emit(false, skill_id, lv, "Passive skills cannot be cast.", 0, Vector2i(-1, -1))
		return

	if target_type == SkillCatalog.TargetType.GROUND:
		var cell := ground_cell if ground_cell.x >= 0 and ground_cell.y >= 0 else confirmed_pos
		_send_map_packet(RAthenaPackets.encode_cz_use_skill_toground(profile, skill_id, lv, cell.x, cell.y))
		return

	var resolved_target := account_id
	if target_type == SkillCatalog.TargetType.TARGET and target_id > 0:
		resolved_target = target_id
	_send_map_packet(RAthenaPackets.encode_cz_use_skill(profile, skill_id, lv, resolved_target))


func assign_skill_to_hotbar(slot_index: int, skill_id: int) -> void:
	if slot_index < 0 or slot_index >= HOTBAR_SIZE:
		return
	hotbar_slots[slot_index] = skill_id
	hotbar_updated.emit(hotbar_slots.duplicate())


## Puts an item (by item id, so it survives the inventory index changing) in a potion quick slot.
func assign_item_to_potion_slot(slot_index: int, item_id: int) -> void:
	if slot_index < 0 or slot_index >= POTION_SLOTS:
		return
	potion_slots[slot_index] = item_id
	potion_slots_updated.emit(potion_slots.duplicate())


## How many of an item id the character carries (all stacks).
func count_item(item_id: int) -> int:
	var n := 0
	for it in inventory:
		if int(it.get("item_id", 0)) == item_id:
			n += int(it.get("amount", 0))
	return n


## Uses the item in a potion quick slot. Returns false (nothing sent) when the slot is empty
## or none of that item is left.
func use_potion_slot(slot_index: int) -> bool:
	if state != State.IN_GAME or slot_index < 0 or slot_index >= POTION_SLOTS:
		return false
	var item_id := potion_slots[slot_index]
	if item_id <= 0:
		return false
	for it in inventory:
		if int(it.get("item_id", 0)) == item_id and int(it.get("amount", 0)) > 0:
			request_use_item(int(it["index"]))
			return true
	return false


## The id of the nearest live monster within ATTACK_SEARCH_CELLS of the player, or 0.
func find_nearest_monster() -> int:
	var best_id := 0
	var best_d := ATTACK_SEARCH_CELLS + 1
	for uid in units:
		var u: Dictionary = units[uid]
		if int(u.get("object_type", -1)) != RAthenaPackets.UNIT_MOB:
			continue
		var d := maxi(absi(int(u.get("x", 0)) - confirmed_pos.x), absi(int(u.get("y", 0)) - confirmed_pos.y))
		if d < best_d:
			best_d = d
			best_id = int(uid)
	return best_id


## Starts attacking a unit; the server walks the character into range and keeps hitting
## (ACT_ATTACK_REPEAT) until the target dies or the player moves.
func request_attack(target_id: int) -> void:
	if state != State.IN_GAME or target_id <= 0:
		return
	_send_map_packet(RAthenaPackets.encode_cz_request_act(profile, target_id, RAthenaPackets.ACT_ATTACK_REPEAT))


## Attack button: the nearest monster. Returns its id, or 0 when none is in range.
func attack_nearest() -> int:
	var target := find_nearest_monster()
	if target > 0:
		request_attack(target)
	return target


## Back to the character list without logging out (CZ_RESTART type 1). rAthena answers with
## ZC_RESTART_ACK: 1 = the char server expects us, so the app reconnects there and the usual
## character list follows; 0 = refused (for example right after a hit, battle_config
## prevent_logout), which comes out as character_select_refused.
signal character_select_refused(message: String)
const RESTART_CHAR_SELECT := 1
var _char_select_pending := false

func request_character_select() -> void:
	if state != State.IN_GAME or _char_select_pending:
		return
	_char_select_pending = true
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_RESTART"))
	w.write_u8(RESTART_CHAR_SELECT)
	_send_map_packet(w.to_bytes())


func _on_restart_ack(ok: bool) -> void:
	_char_select_pending = false
	if not ok:
		character_select_refused.emit("You can't go to character select right now. Try again in a few seconds.")
		return
	_end_npc_dialog()
	units.clear()
	current_map = ""
	selected_character = {}
	transport.close("") # no "disconnected" signal: this is not a dropped connection
	connect_to_char_server(clampi(_reconnect_server_index, 0, maxi(char_servers.size() - 1, 0)))


## Unstuck: asks the server to send the character to its save point with the @load command.
## Normal players may only use it when the server allows it (conf/groups.yml, group 0
## "Player": Commands: load: true). Without that rAthena treats the line as chat.
const UNSTUCK_COMMAND := "@load"

func request_unstuck() -> void:
	send_chat(UNSTUCK_COMMAND)


## Starts talking to an NPC (CZ_CONTACTNPC). rAthena answers with dialog packets when the
## NPC is within 14 cells or so; a far NPC just stays silent.
func talk_to_npc(npc_id: int) -> void:
	if state != State.IN_GAME or npc_id <= 0:
		return
	if npc_dialog_id != 0 and npc_dialog_id != npc_id:
		return # one dialog at a time, as on the RO client
	_send_map_packet(RAthenaPackets.encode_cz_contactnpc(profile, npc_id))


## The player pressed Next.
func npc_next() -> void:
	if state == State.IN_GAME and npc_dialog_id != 0:
		_send_map_packet(RAthenaPackets.encode_cz_npc_id_only(profile, "CZ_REQ_NEXT_SCRIPT", npc_dialog_id))


## The player pressed Close: tells the server and ends the dialog.
func npc_close() -> void:
	if npc_dialog_id == 0:
		return
	if state == State.IN_GAME:
		_send_map_packet(RAthenaPackets.encode_cz_npc_id_only(profile, "CZ_CLOSE_DIALOG", npc_dialog_id))
	_end_npc_dialog()


## A menu choice, 1-based in the options of the last "menu" event.
func npc_choose(choice: int) -> void:
	if state == State.IN_GAME and npc_dialog_id != 0 and choice >= 1 and choice < RAthenaPackets.NPC_MENU_CANCEL:
		_send_map_packet(RAthenaPackets.encode_cz_choose_menu(profile, npc_dialog_id, choice))


## Cancels a menu; rAthena ends the script, so the dialog ends too.
func npc_cancel_menu() -> void:
	if npc_dialog_id == 0:
		return
	if state == State.IN_GAME:
		_send_map_packet(RAthenaPackets.encode_cz_choose_menu(profile, npc_dialog_id, RAthenaPackets.NPC_MENU_CANCEL))
	_end_npc_dialog()


func npc_input_number(value: int) -> void:
	if state == State.IN_GAME and npc_dialog_id != 0:
		_send_map_packet(RAthenaPackets.encode_cz_input_editdlg(profile, npc_dialog_id, value))


func npc_input_text(text: String) -> void:
	if state == State.IN_GAME and npc_dialog_id != 0:
		_send_map_packet(RAthenaPackets.encode_cz_input_editdlgstr(profile, npc_dialog_id, text))


func _end_npc_dialog() -> void:
	if npc_dialog_id == 0:
		return
	var ended := npc_dialog_id
	npc_dialog_id = 0
	npc_dialog.emit({"type": "end", "npc_id": ended})


## NPC dialog packets. Returns true when handled.
func _dispatch_npc_packet(opcode: int, pkt: PackedByteArray) -> bool:
	var ev := {}
	if opcode == profile.get_opcode("ZC_SAY_DIALOG"):
		var say := RAthenaPackets.decode_zc_npc_text(pkt)
		if say.get("ok", false):
			ev = {"type": "text", "npc_id": int(say["npc_id"]), "text": str(say["text"])}
	elif opcode == profile.get_opcode("ZC_MENU_LIST"):
		var menu := RAthenaPackets.decode_zc_npc_text(pkt)
		if menu.get("ok", false):
			ev = {"type": "menu", "npc_id": int(menu["npc_id"]), "options": RAthenaPackets.split_npc_menu(str(menu["text"]))}
	else:
		const ID_ONLY := {"ZC_WAIT_DIALOG": "next", "ZC_CLOSE_DIALOG": "close", "ZC_OPEN_EDITDLG": "number",
			"ZC_OPEN_EDITDLGSTR": "string", "ZC_CLEAR_DIALOG": "clear"}
		var kind := ""
		for logical in ID_ONLY:
			if opcode == profile.get_opcode(logical):
				kind = ID_ONLY[logical]
				break
		if kind == "":
			return false
		var only := RAthenaPackets.decode_zc_npc_id(pkt)
		if only.get("ok", false):
			ev = {"type": kind, "npc_id": int(only["npc_id"])}
	if ev.is_empty():
		return true
	npc_dialog_id = int(ev["npc_id"])
	npc_dialog.emit(ev)
	return true


## Public chat. The server echoes it back (ZC_NOTIFY_PLAYERCHAT), which is what the chat box shows.
func send_chat(text: String) -> void:
	var t := text.strip_edges()
	if state != State.IN_GAME or t.is_empty():
		return
	_send_map_packet(RAthenaPackets.encode_cz_request_chat(profile, str(player_stats.get("name", "")), t))


func _add_chat_line(kind: String, text: String) -> void:
	if text.is_empty():
		return
	chat_log.append({"kind": kind, "text": text})
	while chat_log.size() > CHAT_HISTORY_MAX:
		chat_log.pop_front()
	chat_received.emit(kind, text)


func _dispatch_chat_packet(opcode: int, pkt: PackedByteArray) -> bool:
	var kind := ""
	if opcode == profile.get_opcode("ZC_NOTIFY_CHAT"):
		kind = "public"
	elif opcode == profile.get_opcode("ZC_NOTIFY_PLAYERCHAT"):
		kind = "self"
	elif opcode == profile.get_opcode("ZC_BROADCAST"):
		kind = "broadcast"
	elif opcode == profile.get_opcode("ZC_BROADCAST2"):
		kind = "broadcast2"
	elif opcode == profile.get_opcode("ZC_NPC_CHAT"):
		kind = "npc"
	if kind == "":
		return false
	var msg := RAthenaPackets.decode_chat(pkt, kind)
	if msg.get("ok", false) and not is_server_version_line(str(msg["text"])):
		_add_chat_line(kind, str(msg["text"]))
	return true


## rAthena's login line "rAthena Version Git Hash: <hash>" / "... SVN: r<rev>" or "Cannot determine
## SVN/Git version." (pc_show_version, map_msg.conf 1295/1296). It is server detail, not chat, so the
## chat box leaves it out. The server can also stop sending it: display_version: no in
## conf/battle/client.conf.
static func is_server_version_line(text: String) -> bool:
	var t := text.strip_edges()
	return t.begins_with("rAthena Version ") or t == "Cannot determine SVN/Git version."


func get_skill(skill_id: int) -> Dictionary:
	for s in skills:
		if int(s.get("skill_id", 0)) == skill_id:
			return s
	return {}


func disconnect_session(reason: String = "Disconnected") -> void:
	_pending_password = ""
	_saved_password = ""
	_reconnect_slot = -1
	reconnecting = false
	_reconnect_timer = -1.0
	if transport != null:
		transport.close("")
	buffer.clear()
	_awaiting_resume_pong = false
	_char_select_pending = false
	_end_npc_dialog()
	_set_state(State.DISCONNECTED, reason)


func reset_session_data() -> void:
	_pending_password = ""
	buffer.clear()
	account_id = 0
	_login_id1 = 0
	_login_id2 = 0
	sex = 0
	char_servers.clear()
	selected_char_server = {}
	characters.clear()
	selected_character = {}
	_pending_create_slot = -1
	current_map = ""
	confirmed_pos = Vector2i.ZERO
	units.clear()
	skills.clear()
	inventory.clear()
	chat_log.clear()
	_inventory_loading = false
	_pending_inventory.clear()
	party = {}
	guild = {}
	friends.clear()
	_awaiting_resume_pong = false
	_keepalive_elapsed = 0.0


func _on_transport_connected() -> void:
	buffer.clear()
	match state:
		State.CONNECTING_LOGIN:
			_set_state(State.AUTHENTICATING_LOGIN, "Authenticating with login server...")
			var login_pkt := RAthenaPackets.encode_ca_login(profile, _pending_username, _pending_password)
			_pending_password = "" # Clear password immediately after serializing
			transport.send_bytes(login_pkt)
		State.CONNECTING_CHAR:
			_set_state(State.AWAITING_CHAR_ECHO if profile.expects_char_aid_echo else State.CHAR_LIST_READY, "Entering character server...")
			transport.send_bytes(RAthenaPackets.encode_ch_enter(profile, account_id, _login_id1, _login_id2, sex))
		State.CONNECTING_MAP:
			obfuscation.configure(
				profile.obfuscation_enabled,
				profile.obfuscation_keys[0],
				profile.obfuscation_keys[1],
				profile.obfuscation_keys[2],
				profile.obfuscate_first_map_packet
			)
			_set_state(State.AWAITING_MAP_ECHO if profile.expects_map_aid_echo else State.LOADING_MAP, "Entering map server...")
			var char_id := int(selected_character.get("char_id", 0))
			_send_map_packet(RAthenaPackets.encode_cz_enter(profile, account_id, char_id, _login_id1, Time.get_ticks_msec(), sex))


func _on_transport_disconnected(reason: String) -> void:
	_pending_password = ""
	if state == State.IN_GAME or state == State.LOADING_MAP:
		_enter_reconnect_required(reason)
	elif state != State.DISCONNECTED and state != State.RECONNECT_REQUIRED and state != State.ERROR:
		_set_error(reason)


func _on_transport_error(message: String) -> void:
	_pending_password = ""
	if state == State.IN_GAME:
		_enter_reconnect_required(message)
	else:
		_set_error(message)


func _on_transport_data(chunk: PackedByteArray) -> void:
	buffer.push_bytes(chunk)

	while true:
		if state == State.AWAITING_CHAR_ECHO:
			var raw_char := buffer.pop_raw_bytes(4)
			if raw_char["status"] == "need_more":
				return
			var echo_r := ByteReader.new(raw_char["data"])
			var echoed_aid := echo_r.read_u32()
			if echoed_aid != account_id:
				_set_error("Character server account echo mismatch.")
				transport.close("")
				return
			_set_state(State.CHAR_LIST_READY, "Loading character list...")
			continue

		if state == State.AWAITING_MAP_ECHO:
			var raw_map := buffer.pop_raw_bytes(4)
			if raw_map["status"] == "need_more":
				return
			var map_r := ByteReader.new(raw_map["data"])
			var map_aid := map_r.read_u32()
			if map_aid != account_id:
				_set_error("Map server account echo mismatch.")
				transport.close("")
				return
			_set_state(State.LOADING_MAP, "Loading map spawn state...")
			continue

		var frame := buffer.pop_next_packet(profile.packet_lengths)
		var status: String = frame["status"]
		if status == "need_more":
			return
		if status == "error":
			_set_error(str(frame["error"]))
			transport.close("")
			return

		_dispatch_packet(int(frame["packet_id"]), frame["payload"])
		if state == State.CONNECTING_CHAR or state == State.CONNECTING_MAP or state == State.ERROR or state == State.DISCONNECTED:
			return


func _dispatch_packet(opcode: int, pkt: PackedByteArray) -> void:
	# Any packet from the server after a resume proves the connection is alive.
	_awaiting_resume_pong = false
	if profile.is_ignored(opcode):
		return

	# Login packets
	if opcode == profile.get_opcode("AC_ACCEPT_LOGIN") or opcode == profile.get_opcode("AC_ACCEPT_LOGIN_LEGACY"):
		var res := RAthenaPackets.decode_ac_accept_login(profile, pkt)
		if not res.get("ok", false):
			_set_error("Malformed AC_ACCEPT_LOGIN packet.")
			return
		account_id = int(res["account_id"])
		_login_id1 = int(res["login_id1"])
		_login_id2 = int(res["login_id2"])
		sex = int(res["sex"])
		char_servers = res["servers"]
		transport.close("")
		_set_state(State.CHAR_SERVER_SELECT, "Login accepted. %d character server(s) available." % char_servers.size())
		if reconnecting:
			connect_to_char_server(clampi(_reconnect_server_index, 0, maxi(char_servers.size() - 1, 0)))
			return
		char_servers_received.emit(char_servers)
		if auto_select_single_server and char_servers.size() == 1:
			connect_to_char_server(0)
		return

	if opcode == profile.get_opcode("AC_REFUSE_LOGIN") or opcode == profile.get_opcode("AC_REFUSE_LOGIN_LEGACY"):
		var ref := RAthenaPackets.decode_ac_refuse_login(pkt)
		var msg := str(ref.get("message", "Login refused."))
		transport.close("")
		if reconnecting:
			_schedule_reconnect("Login refused: %s." % msg)
			return
		_saved_password = ""
		_set_state(State.ERROR, msg)
		login_failed.emit(msg)
		return

	# Character server packets
	if opcode == profile.get_opcode("HC_ACCEPT_ENTER") or opcode == profile.get_opcode("HC_ACCEPT_ENTER_NEO_LIST"):
		var cl := RAthenaPackets.decode_hc_accept_enter(profile, pkt)
		if not cl.get("ok", false):
			_set_error("Malformed character list packet.")
			return
		var received: Array = cl["characters"]
		# rAthena sends a trailing empty 0x099D page when a page holds exactly 3
		# characters; keep the list we already have instead of replacing it with nothing.
		if received.is_empty() and not characters.is_empty() and opcode == profile.get_opcode("HC_ACCEPT_ENTER_NEO_LIST"):
			return
		characters = received
		_set_state(State.CHAR_LIST_READY, "Received %d character(s)." % characters.size())
		if reconnecting:
			for ch in characters:
				if int(ch.get("slot", -1)) == _reconnect_slot:
					select_character(_reconnect_slot)
					break
			return # the character may be on a later page of the list
		character_list_received.emit(characters)
		return

	if opcode == profile.get_opcode("HC_ACCEPT_MAKECHAR"):
		var made := RAthenaPackets.decode_hc_accept_makechar(profile, pkt)
		var pending := _pending_create_slot
		_pending_create_slot = -1
		if not made.get("ok", false):
			character_create_result.emit(false, "Malformed character creation reply.", pending)
			return
		var new_char: Dictionary = made["character"]
		characters.append(new_char)
		character_list_received.emit(characters)
		character_create_result.emit(true, "Created %s." % str(new_char.get("name", "")), int(new_char.get("slot", pending)))
		return

	if opcode == profile.get_opcode("HC_REFUSE_MAKECHAR"):
		var refused := RAthenaPackets.decode_hc_refuse_makechar(pkt)
		var failed_slot := _pending_create_slot
		_pending_create_slot = -1
		character_create_result.emit(false, str(refused.get("message", "Character creation denied.")), failed_slot)
		return

	if opcode == profile.get_opcode("HC_REFUSE_ENTER"):
		var href := RAthenaPackets.decode_hc_refuse_enter(pkt)
		transport.close("")
		_set_error("Character server refused entry (code %d)." % int(href.get("error_code", -1)))
		return

	if opcode == profile.get_opcode("HC_NOTIFY_ZONESVR") or opcode == profile.get_opcode("HC_NOTIFY_ZONESVR_LEGACY"):
		var zone := RAthenaPackets.decode_hc_notify_zonesvr(profile, pkt)
		if not zone.get("ok", false):
			_set_error("Malformed zone server redirect packet.")
			return
		current_map = str(zone["map_name"])
		var map_host := str(zone["ip"])
		if map_host == "0.0.0.0":
			map_host = _login_host
		var map_port := int(zone["port"])
		transport.close("")
		buffer.clear()
		_set_state(State.CONNECTING_MAP, "Entering %s..." % current_map.get_basename())
		transport.connect_to_host(map_host, map_port, 10.0)
		return

	# Map server packets
	if opcode == profile.get_opcode("ZC_AID"):
		var za := RAthenaPackets.decode_zc_aid(pkt)
		if int(za.get("account_id", 0)) != account_id:
			_set_error("Map server ZC_AID mismatch.")
			transport.close("")
		return

	if opcode == profile.get_opcode("ZC_ACCEPT_ENTER") or opcode == profile.get_opcode("ZC_ACCEPT_ENTER_2015") or opcode == profile.get_opcode("ZC_ACCEPT_ENTER_LEGACY"):
		var enter := RAthenaPackets.decode_zc_accept_enter(profile, pkt)
		if not enter.get("ok", false):
			_set_error("Malformed ZC_ACCEPT_ENTER packet.")
			return
		confirmed_pos = Vector2i(int(enter["x"]), int(enter["y"]))
		units.clear()
		_send_map_packet(RAthenaPackets.encode_cz_notify_actorinit(profile))
		_set_state(State.IN_GAME, "Entered %s at (%d, %d)" % [current_map, confirmed_pos.x, confirmed_pos.y])
		if reconnecting:
			reconnecting = false
			_reconnect_timer = -1.0
			print("[GameSession] reconnected after %d attempt(s)" % reconnect_attempts)
			reconnected.emit()
		map_entered.emit(current_map, confirmed_pos)
		player_stats_updated.emit(player_stats.duplicate())
		return

	if opcode == profile.get_opcode("ZC_NOTIFY_TIME"):
		_awaiting_resume_pong = false
		_resume_pong_elapsed = 0.0
		if _last_ping_sent_msec > 0:
			ping_ms = maxi(Time.get_ticks_msec() - _last_ping_sent_msec, 1)
			ping_updated.emit(ping_ms)
		return

	if opcode == profile.get_opcode("SC_NOTIFY_BAN"):
		var ban := RAthenaPackets.decode_sc_notify_ban(pkt)
		transport.close("")
		_set_error("Disconnected by server (code %d)." % int(ban.get("error_code", 0)))
		return

	if opcode == profile.get_opcode("ZC_NOTIFY_PLAYERMOVE"):
		var mv := RAthenaPackets.decode_zc_notify_playermove(pkt)
		if mv.get("ok", false):
			var src := Vector2i(int(mv["src_x"]), int(mv["src_y"]))
			var dst := Vector2i(int(mv["dst_x"]), int(mv["dst_y"]))
			confirmed_pos = dst
			player_move_confirmed.emit(src, dst, int(mv["move_start_time"]))
		return

	if opcode == profile.get_opcode("ZC_STOPMOVE"):
		var sm := RAthenaPackets.decode_zc_stopmove(pkt)
		if sm.get("ok", false) and (int(sm["account_id"]) == account_id or int(sm["account_id"]) == 0):
			confirmed_pos = Vector2i(int(sm["x"]), int(sm["y"]))
			player_position_corrected.emit(confirmed_pos)
		elif sm.get("ok", false) and units.has(int(sm["account_id"])):
			var stop_id := int(sm["account_id"])
			var stop_pos := Vector2i(int(sm["x"]), int(sm["y"]))
			units[stop_id]["x"] = stop_pos.x
			units[stop_id]["y"] = stop_pos.y
			unit_stopped.emit(stop_id, stop_pos)
		return

	if _dispatch_unit_packet(opcode, pkt):
		return

	if opcode == profile.get_opcode("ZC_NPCACK_MAPMOVE"):
		var mm := RAthenaPackets.decode_zc_npcack_mapmove(pkt)
		if mm.get("ok", false):
			current_map = str(mm["map_name"])
			confirmed_pos = Vector2i(int(mm["x"]), int(mm["y"]))
			units.clear()
			_end_npc_dialog() # a warp NPC or @load moves the player while a dialog is open
			map_entered.emit(current_map, confirmed_pos)
		return

	if opcode == profile.get_opcode("ZC_PAR_CHANGE") or opcode == profile.get_opcode("ZC_LONGPAR_CHANGE"):
		var par := RAthenaPackets.decode_zc_par_change(pkt)
		if par.get("ok", false):
			_apply_par_change(int(par["var_id"]), int(par["value"]))
		return

	if opcode == profile.get_opcode("ZC_STATUS"):
		var st := RAthenaPackets.decode_zc_status(pkt)
		if st.get("ok", false):
			for k in st:
				if k != "ok":
					player_stats[k] = int(st[k])
			player_stats_updated.emit(player_stats.duplicate())
		return

	if opcode == profile.get_opcode("ZC_STATUS_CHANGE_ACK"):
		var ack := RAthenaPackets.decode_zc_status_change_ack(pkt)
		if ack.get("ok", false):
			var key := RAthenaPackets.stat_key_for_sp(int(ack["sp_id"]))
			if key != "" and bool(ack["success"]):
				player_stats[key + "_base"] = int(ack["value"])
				player_stats[key] = int(ack["value"]) + int(player_stats.get(key + "_plus", 0))
			player_stats_updated.emit(player_stats.duplicate())
		return

	if opcode == profile.get_opcode("ZC_COUPLESTATUS"):
		var cs := RAthenaPackets.decode_zc_couplestatus(pkt)
		if cs.get("ok", false):
			var ckey := RAthenaPackets.stat_key_for_sp(int(cs["sp_id"]))
			if ckey != "":
				player_stats[ckey + "_base"] = int(cs["base"])
				player_stats[ckey + "_plus"] = int(cs["plus"])
				player_stats[ckey] = int(cs["base"]) + int(cs["plus"])
				player_stats_updated.emit(player_stats.duplicate())
		return

	if _dispatch_inventory_packet(opcode, pkt):
		return

	if _dispatch_chat_packet(opcode, pkt):
		return

	if _dispatch_npc_packet(opcode, pkt):
		return

	if opcode == profile.get_opcode("ZC_RESTART_ACK"):
		_on_restart_ack(pkt.size() >= 3 and pkt[2] == 1)
		return

	if opcode == profile.get_opcode("ZC_ACK_REQ_DISCONNECT"):
		if _char_select_pending:
			_on_restart_ack(false)
		return

	if opcode == profile.get_opcode("ZC_SKILLINFO_LIST"):
		var sl := RAthenaPackets.decode_zc_skillinfo_list(pkt)
		if sl.get("ok", false):
			_replace_skill_list(sl["skills"])
		return

	if opcode == profile.get_opcode("ZC_SKILLINFO_UPDATE") or opcode == profile.get_opcode("ZC_ADD_SKILL"):
		var su := RAthenaPackets.decode_zc_skillinfo_update(pkt)
		if su.get("ok", false):
			_update_single_skill(su)
		return

	if opcode == profile.get_opcode("ZC_ACK_TOUSESKILL"):
		var fail := RAthenaPackets.decode_zc_ack_touseskill(pkt)
		skill_cast_result.emit(
			false,
			int(fail.get("skill_id", 0)),
			0,
			str(fail.get("message", "Skill cast failed.")),
			0,
			Vector2i(-1, -1)
		)
		return

	if opcode == profile.get_opcode("ZC_USE_SKILL") or opcode == profile.get_opcode("ZC_USE_SKILL_LEGACY"):
		var us := RAthenaPackets.decode_zc_use_skill(profile, pkt)
		if int(us.get("src_id", 0)) == account_id or int(us.get("src_id", 0)) == 0:
			var sid := int(us["skill_id"])
			var meta := SkillCatalog.get_metadata(sid)
			var ok := bool(us.get("result", true))
			var msg := "Cast %s Lv.%d!" % [meta["name"], int(us["level"])] if ok else "%s cast failed." % meta["name"]
			skill_cast_result.emit(ok, sid, int(us["level"]), msg, int(us["target_id"]), Vector2i(-1, -1))
		return

	if opcode == profile.get_opcode("ZC_NOTIFY_SKILL") or opcode == profile.get_opcode("ZC_NOTIFY_SKILL2"):
		var ns := RAthenaPackets.decode_zc_notify_skill(pkt)
		if int(ns.get("src_id", 0)) == account_id:
			var sid := int(ns["skill_id"])
			var meta := SkillCatalog.get_metadata(sid)
			var dmg := int(ns["damage"])
			var msg := "Cast %s Lv.%d (%d dmg)" % [meta["name"], int(ns["level"]), dmg]
			skill_cast_result.emit(true, sid, int(ns["level"]), msg, int(ns["target_id"]), Vector2i(-1, -1))
		return

	if opcode == profile.get_opcode("ZC_NOTIFY_GROUNDSKILL"):
		var gs := RAthenaPackets.decode_zc_notify_groundskill(pkt)
		if int(gs.get("src_id", 0)) == account_id:
			var sid := int(gs["skill_id"])
			var meta := SkillCatalog.get_metadata(sid)
			var cell := Vector2i(int(gs["x"]), int(gs["y"]))
			var msg := "Cast %s Lv.%d at (%d, %d)" % [meta["name"], int(gs["level"]), cell.x, cell.y]
			skill_cast_result.emit(true, sid, int(gs["level"]), msg, 0, cell)
		return


## Monsters, NPCs and other players: appear, walk, vanish, attack. Returns true when handled.
func _dispatch_unit_packet(opcode: int, pkt: PackedByteArray) -> bool:
	var kind := ""
	if opcode == profile.get_opcode("ZC_NOTIFY_STANDENTRY"):
		kind = "stand"
	elif opcode == profile.get_opcode("ZC_NOTIFY_NEWENTRY"):
		kind = "new"
	elif opcode == profile.get_opcode("ZC_NOTIFY_MOVEENTRY"):
		kind = "move"
	if kind != "":
		var unit := RAthenaPackets.decode_zc_unit_entry(profile, pkt, kind)
		var unit_id := int(unit.get("id", 0))
		if not unit.get("ok", false) or unit_id == 0 or unit_id == account_id:
			return true
		var known := units.has(unit_id)
		units[unit_id] = unit
		if kind == "move":
			var src := Vector2i(int(unit["x"]), int(unit["y"]))
			var dst := Vector2i(int(unit["dst_x"]), int(unit["dst_y"]))
			if not known:
				unit_appeared.emit(unit)
			unit["x"] = dst.x
			unit["y"] = dst.y
			unit_moved.emit(unit_id, src, dst, int(unit["speed"]))
		else:
			unit_appeared.emit(unit)
		return true

	if opcode == profile.get_opcode("ZC_NOTIFY_VANISH"):
		var gone := RAthenaPackets.decode_zc_notify_vanish(pkt)
		var gone_id := int(gone.get("id", 0))
		if gone.get("ok", false) and units.has(gone_id):
			units.erase(gone_id)
			unit_vanished.emit(gone_id, int(gone["type"]))
		return true

	if opcode == profile.get_opcode("ZC_NOTIFY_ACT"):
		var act := RAthenaPackets.decode_zc_notify_act(pkt)
		if act.get("ok", false):
			unit_acted.emit(act)
		return true
	return false


func _send_map_packet(raw_pkt: PackedByteArray) -> void:
	if transport == null:
		return
	var framed := obfuscation.transform_packet(raw_pkt)
	transport.send_bytes(framed)


## Handles the inventory packets; returns true when the opcode was one of them.
## Only the main inventory (invType 0) is kept; cart and storage lists are skipped.
func _dispatch_inventory_packet(opcode: int, pkt: PackedByteArray) -> bool:
	if opcode == profile.get_opcode("ZC_INVENTORY_START"):
		if pkt.size() > 4 and pkt[4] == 0:
			_inventory_loading = true
			_pending_inventory.clear()
		return true

	if opcode == profile.get_opcode("ZC_INVENTORY_ITEMLIST_NORMAL") or opcode == profile.get_opcode("ZC_INVENTORY_ITEMLIST_EQUIP"):
		var lst := RAthenaPackets.decode_inventory_list_normal(pkt) \
			if opcode == profile.get_opcode("ZC_INVENTORY_ITEMLIST_NORMAL") \
			else RAthenaPackets.decode_inventory_list_equip(pkt)
		if lst.get("ok", false) and int(lst["inv_type"]) == 0:
			for raw in lst["items"]:
				var item := _enrich_item(raw)
				if _inventory_loading:
					_pending_inventory.append(item)
				else:
					_put_item(item)
			if not _inventory_loading:
				inventory_updated.emit(inventory.duplicate(true))
		return true

	if opcode == profile.get_opcode("ZC_INVENTORY_END"):
		if pkt.size() > 2 and pkt[2] == 0 and _inventory_loading:
			_inventory_loading = false
			inventory = _pending_inventory.duplicate(true)
			_pending_inventory.clear()
			inventory.sort_custom(func(a, b): return int(a["index"]) < int(b["index"]))
			inventory_updated.emit(inventory.duplicate(true))
		return true

	if opcode == profile.get_opcode("ZC_ITEM_PICKUP_ACK"):
		var pick := RAthenaPackets.decode_zc_item_pickup_ack(pkt)
		if pick.get("ok", false):
			if int(pick["result"]) == 0:
				var added := _enrich_item(pick["item"])
				var existing := get_item(int(added["index"]))
				if existing.is_empty():
					_put_item(added)
				else:
					existing["amount"] = int(existing["amount"]) + int(added["amount"])
				inventory_updated.emit(inventory.duplicate(true))
			else:
				item_action_result.emit(false, "Could not pick up the item (code %d)." % int(pick["result"]))
		return true

	if opcode == profile.get_opcode("ZC_DELETE_ITEM_FROM_BODY"):
		var del := RAthenaPackets.decode_zc_delete_item_from_body(pkt)
		if del.get("ok", false):
			_set_item_amount(int(del["index"]), int(get_item(int(del["index"])).get("amount", 0)) - int(del["amount"]))
			inventory_updated.emit(inventory.duplicate(true))
		return true

	if opcode == profile.get_opcode("ZC_USE_ITEM_ACK"):
		var use := RAthenaPackets.decode_zc_use_item_ack(pkt)
		if use.get("ok", false) and int(use["aid"]) == account_id:
			if bool(use["success"]):
				_set_item_amount(int(use["index"]), int(use["amount"]))
				inventory_updated.emit(inventory.duplicate(true))
			else:
				item_action_result.emit(false, "You can't use that item right now.")
		return true

	if opcode == profile.get_opcode("ZC_REQ_WEAR_EQUIP_ACK"):
		var wear := RAthenaPackets.decode_zc_req_wear_equip_ack(pkt)
		if wear.get("ok", false):
			var witem := get_item(int(wear["index"]))
			match int(wear["result"]):
				0:
					if not witem.is_empty():
						witem["equip_slot"] = int(wear["location"])
					inventory_updated.emit(inventory.duplicate(true))
					item_action_result.emit(true, "Equipped %s." % str(witem.get("name", "item")))
				1:
					item_action_result.emit(false, "Your level is too low to equip that.")
				_:
					item_action_result.emit(false, "You can't equip that item.")
		return true

	if opcode == profile.get_opcode("ZC_REQ_TAKEOFF_EQUIP_ACK"):
		var off := RAthenaPackets.decode_zc_req_takeoff_equip_ack(pkt)
		if off.get("ok", false):
			if bool(off["success"]):
				var oitem := get_item(int(off["index"]))
				if not oitem.is_empty():
					oitem["equip_slot"] = 0
				inventory_updated.emit(inventory.duplicate(true))
			else:
				item_action_result.emit(false, "You can't take that item off.")
		return true

	return false


func _enrich_item(raw: Dictionary) -> Dictionary:
	var item := raw.duplicate(true)
	var base_name := ItemCatalog.item_name(int(item.get("item_id", 0)))
	var refine := int(item.get("refine", 0))
	item["name"] = ("+%d %s" % [refine, base_name]) if refine > 0 else base_name
	return item


func _put_item(item: Dictionary) -> void:
	var idx := int(item["index"])
	for i in range(inventory.size()):
		if int(inventory[i]["index"]) == idx:
			inventory[i] = item
			return
	inventory.append(item)


func _set_item_amount(index: int, amount: int) -> void:
	for i in range(inventory.size()):
		if int(inventory[i]["index"]) == index:
			if amount <= 0:
				inventory.remove_at(i)
			else:
				inventory[i]["amount"] = amount
			return


func _apply_par_change(var_id: int, value: int) -> void:
	var changed_skills := false
	match var_id:
		RAthenaPackets.SP_SPEED:
			player_stats["speed"] = value
		RAthenaPackets.SP_HP:
			player_stats["hp"] = value
		RAthenaPackets.SP_MAXHP:
			player_stats["max_hp"] = value
		RAthenaPackets.SP_SP:
			player_stats["sp"] = value
		RAthenaPackets.SP_MAXSP:
			player_stats["max_sp"] = value
		RAthenaPackets.SP_BASELEVEL:
			player_stats["base_level"] = value
		RAthenaPackets.SP_JOBLEVEL:
			player_stats["job_level"] = value
		RAthenaPackets.SP_SKILLPOINT:
			player_stats["skill_point"] = value
			changed_skills = true
		RAthenaPackets.SP_STATUSPOINT:
			player_stats["status_point"] = value
		RAthenaPackets.SP_ZENY:
			player_stats["zeny"] = value
		RAthenaPackets.SP_BASEEXP:
			player_stats["base_exp"] = value
		RAthenaPackets.SP_JOBEXP:
			player_stats["job_exp"] = value
		RAthenaPackets.SP_NEXTBASEEXP:
			player_stats["next_base_exp"] = value
		RAthenaPackets.SP_NEXTJOBEXP:
			player_stats["next_job_exp"] = value
	player_stats_updated.emit(player_stats.duplicate())
	if changed_skills:
		skills_updated.emit(skills.duplicate(true), int(player_stats.get("skill_point", 0)))


func _replace_skill_list(raw_skills: Array) -> void:
	skills.clear()
	for entry in raw_skills:
		skills.append(_enrich_skill_entry(entry))
	skills_updated.emit(skills.duplicate(true), int(player_stats.get("skill_point", 0)))


func _update_single_skill(update: Dictionary) -> void:
	var sid := int(update["skill_id"])
	var found := false
	for i in range(skills.size()):
		if int(skills[i]["skill_id"]) == sid:
			skills[i]["level"] = int(update["level"])
			skills[i]["sp"] = int(update["sp"])
			skills[i]["range"] = int(update["range"])
			skills[i]["upgradable"] = bool(update["upgradable"])
			found = true
			break
	if not found:
		skills.append(_enrich_skill_entry({
			"skill_id": sid,
			"inf": int(update.get("inf", 0)),
			"level": int(update["level"]),
			"sp": int(update["sp"]),
			"range": int(update["range"]),
			"name": "",
			"upgradable": bool(update["upgradable"]),
		}))
	else:
		for i in range(skills.size()):
			if int(skills[i]["skill_id"]) == sid and bool(update.get("has_inf", false)):
				skills[i]["inf"] = int(update["inf"])
				var meta := SkillCatalog.get_metadata(sid, "", int(update["inf"]))
				skills[i]["target_type"] = int(meta["target"])
				break
	skills_updated.emit(skills.duplicate(true), int(player_stats.get("skill_point", 0)))


func _enrich_skill_entry(raw: Dictionary) -> Dictionary:
	var sid := int(raw.get("skill_id", 0))
	var server_name := str(raw.get("name", ""))
	var inf := int(raw.get("inf", 0))
	var meta := SkillCatalog.get_metadata(sid, server_name, inf)
	return {
		"skill_id": sid,
		"inf": inf,
		"level": int(raw.get("level", 0)),
		"sp": int(raw.get("sp", 0)),
		"range": int(raw.get("range", 1)),
		"name": str(meta["name"]),
		"short": str(meta["short"]),
		"desc": str(meta["desc"]),
		"target_type": int(meta["target"]),
		"upgradable": bool(raw.get("upgradable", false)),
	}


func _set_state(new_state: int, text: String) -> void:
	state = new_state
	status_text = text
	state_changed.emit(state, status_text)


func _set_error(msg: String) -> void:
	if reconnecting:
		_schedule_reconnect(msg)
		return
	_set_state(State.ERROR, msg)
	session_error.emit(msg)


func _enter_reconnect_required(reason: String) -> void:
	if transport != null:
		transport.close("")
	if auto_reconnect and not _saved_password.is_empty() and _reconnect_slot >= 0 and not _login_host.is_empty():
		reconnecting = true
		reconnect_attempts = 0
		print("[GameSession] connection lost (%s); reconnecting" % reason)
		_set_state(State.RECONNECT_REQUIRED, reason)
		reconnect_status.emit("Connection lost. Reconnecting...")
		_reconnect_timer = 0.5
		return
	_set_state(State.RECONNECT_REQUIRED, reason)
	reconnect_prompted.emit(reason)


## Waits RECONNECT_RETRY_SEC, then logs in again (auto-reconnect).
func _schedule_reconnect(reason: String) -> void:
	if transport != null:
		transport.close("")
	buffer.clear()
	print("[GameSession] reconnect attempt %d failed (%s); retrying in %.0f s" % [reconnect_attempts, reason, RECONNECT_RETRY_SEC])
	_set_state(State.RECONNECT_REQUIRED, reason)
	reconnect_status.emit("Reconnecting... (%s) Retrying in %d s." % [reason, int(RECONNECT_RETRY_SEC)])
	_reconnect_timer = RECONNECT_RETRY_SEC


func _attempt_reconnect() -> void:
	if not reconnecting:
		return
	reconnect_attempts += 1
	reconnect_status.emit("Reconnecting... (attempt %d)" % reconnect_attempts)
	var slot := _reconnect_slot
	var server_index := _reconnect_server_index
	begin_login(_login_host, _login_port, _pending_username, _saved_password)
	_reconnect_slot = slot
	_reconnect_server_index = server_index
