extends SceneTree
## Headless GDScript test suite for ROPS Mobile.
## Run with: godot --headless --path . --script res://tests/run_tests.gd

var _failures: Array[String] = []


## Stands in for ResourceClient: serves files from a dictionary when flush() is called.
class FakeResourceClient:
	extends RefCounted
	var files: Dictionary = {}   # rel path -> PackedByteArray
	var enabled := true
	var queued: Array = []
	var fetch_count: Dictionary = {}

	func is_enabled() -> bool:
		return enabled

	func fetch(rel: String, dest: String, cb: Callable) -> void:
		fetch_count[rel] = int(fetch_count.get(rel, 0)) + 1
		queued.append([rel, dest, cb])

	func flush() -> void:
		while not queued.is_empty():
			var job: Array = queued.pop_front()
			var rel: String = job[0]
			if not files.has(rel):
				(job[2] as Callable).call(false, "not found on the resource server", 404)
				continue
			var f := FileAccess.open(str(job[1]), FileAccess.WRITE)
			f.store_buffer(files[rel])
			f.close()
			(job[2] as Callable).call(true, "", 200)
var _passed: int = 0


func _init() -> void:
	print("Running ROPS Mobile automated tests...")
	_test_grid_coords()
	_test_packet_buffer_framing()
	_test_packet_obfuscation()
	_test_packet_codecs()
	_test_session_full_flow_and_reconciliation()
	_test_session_20211103_pinned_flow()
	_test_create_character()
	_test_session_refused_login_and_resume_drop()
	_test_auto_reconnect()
	_test_generated_length_tables()
	_test_unit_packets()
	_test_npc_dialog()
	_test_npc_look_family()
	_test_server_version_line_hidden()
	_test_character_select()
	_test_sprite_sheet_validation()
	_test_asset_cache()
	_test_asset_cache_preload()
	_test_map_data()
	_test_map_cache()
	# Scene tests need the tree running (nodes added in _init get no _ready), so they run
	# on the first frame and then print the summary.
	process_frame.connect(_run_scene_tests, CONNECT_ONE_SHOT)


func _run_scene_tests() -> void:
	await _test_joystick_moves_player()
	await _test_map_loader()
	_finish()


func _finish() -> void:
	print("----------------------------------------")
	print("Tests passed: %d | Failed: %d" % [_passed, _failures.size()])
	for f in _failures:
		push_error("FAIL: " + f)
		print("FAIL: " + f)
	quit(1 if not _failures.is_empty() else 0)


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failures.append(msg)


func _assert_eq(a, b, msg: String) -> void:
	if a == b:
		_passed += 1
	else:
		_failures.append("%s (expected=%s, got=%s)" % [msg, str(b), str(a)])


func _test_grid_coords() -> void:
	var c1 := Vector2i(156, 191)
	var w1 := GridCoords.grid_to_world(c1.x, c1.y)
	var back := GridCoords.world_to_grid(w1)
	_assert_eq(back, c1, "GridCoords world round-trip (156, 191)")

	var c2 := Vector2i(0, 0)
	_assert_eq(GridCoords.world_to_grid(GridCoords.grid_to_world(c2.x, c2.y)), c2, "GridCoords world round-trip (0, 0)")

	for sample in [[0, 0, 0], [156, 191, 4], [1023, 1023, 7]]:
		var encoded := GridCoords.encode_pos_dir(sample[0], sample[1], sample[2])
		_assert_eq(encoded.size(), 3, "PosDir must be 3 bytes")
		var decoded := GridCoords.decode_pos_dir(encoded)
		_assert(decoded["ok"], "PosDir decode ok")
		_assert_eq(decoded["x"], sample[0], "PosDir x round-trip")
		_assert_eq(decoded["y"], sample[1], "PosDir y round-trip")
		_assert_eq(decoded["dir"], sample[2], "PosDir dir round-trip")

	var mv_bytes := GridCoords.encode_move_data(150, 180, 162, 195, 3, 9)
	_assert_eq(mv_bytes.size(), 6, "MoveData must be 6 bytes")
	var mv := GridCoords.decode_move_data(mv_bytes)
	_assert(mv["ok"], "MoveData decode ok")
	_assert_eq(mv["x0"], 150, "MoveData x0")
	_assert_eq(mv["y0"], 180, "MoveData y0")
	_assert_eq(mv["x1"], 162, "MoveData x1")
	_assert_eq(mv["y1"], 195, "MoveData y1")
	_assert_eq(mv["sx0"], 3, "MoveData sx0")
	_assert_eq(mv["sy0"], 9, "MoveData sy0")

	var rig := CameraRig.new()
	rig.yaw_deg = 0.0
	_assert_eq(rig.joystick_to_grid_step(Vector2(0, -1), 3), Vector2i(0, 3), "Joystick up walks North (+Y)")
	_assert_eq(rig.joystick_to_grid_step(Vector2(1, 0), 3), Vector2i(3, 0), "Joystick right walks East (+X)")
	var cam := Camera3D.new()
	rig.add_child(cam)
	rig.camera = cam
	rig.position = Vector3(156.5, 0.0, -187.5)
	rig.orbit_by(22.5)
	_assert(cam.transform.basis.z.dot(cam.position.normalized()) > 0.99, "CameraRig looks toward local origin even away from world (0,0,0)")
	rig.free()


func _test_packet_buffer_framing() -> void:
	var buf := PacketBuffer.new()
	var lengths := {
		0x0088: 10,   # fixed
		0x010F: -1,   # variable
	}

	# Build a fixed 10-byte packet + variable 12-byte packet combined
	var w := ByteWriter.new()
	w.write_u16(0x0088)
	w.write_u32(2000001)
	w.write_u16(155)
	w.write_u16(190)

	w.write_u16(0x010F)
	w.write_u16(12)
	w.write_bytes(PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8]))
	var combined := w.to_bytes()

	# Feed 1 byte at a time (fragmented TCP reads)
	var popped := []
	for i in range(combined.size()):
		buf.push_bytes(combined.slice(i, i + 1))
		while true:
			var f := buf.pop_next_packet(lengths)
			if f["status"] == "need_more":
				break
			_assert_eq(f["status"], "ok", "Fragmented pop status ok")
			popped.append(f)

	_assert_eq(popped.size(), 2, "Combined fragmented packets parsed count")
	_assert_eq(popped[0]["packet_id"], 0x0088, "First packet ID")
	_assert_eq(popped[0]["payload"].size(), 10, "First packet len")
	_assert_eq(popped[1]["packet_id"], 0x010F, "Second packet ID")
	_assert_eq(popped[1]["payload"].size(), 12, "Second packet len")
	_assert_eq(buf.available_bytes(), 0, "Buffer empty after parsing both")

	# Invalid variable length (< 4) must error instead of corrupting
	buf.clear()
	var bad_var := ByteWriter.new()
	bad_var.write_u16(0x010F)
	bad_var.write_u16(2)
	buf.push_bytes(bad_var.to_bytes())
	var bad_res := buf.pop_next_packet(lengths)
	_assert_eq(bad_res["status"], "error", "Invalid var length returns error")

	# Unknown packet ID must error cleanly
	buf.clear()
	buf.push_bytes(PackedByteArray([0xFE, 0xCA, 0x00, 0x00]))
	var unk_res := buf.pop_next_packet(lengths)
	_assert_eq(unk_res["status"], "error", "Unknown packet ID returns error")


func _test_packet_obfuscation() -> void:
	var obf := PacketObfuscation.new()
	obf.configure(false, 0x11111111, 0x22222222, 0x33333333, true)
	_assert_eq(obf.transform_outgoing_id(0x0436), 0x0436, "Disabled obfuscation keeps raw opcode")

	# High-bit keys verify exact unsigned 32-bit LCG math without 64-bit signed overflow
	obf.configure(true, 0x81234567, 0xF1234567, 0x9ABCDEF0, false)
	_assert_eq(obf.transform_outgoing_id(0x0436), 0x0436, "First packet exempt when obfuscate_first_packet=false")
	var obf_move := obf.transform_outgoing_id(0x035F)
	_assert(obf_move != 0x035F, "Subsequent packet ID obfuscated")

	# Verify deterministic repeatability on reset
	obf.reset()
	_assert_eq(obf.transform_outgoing_id(0x0436), 0x0436, "Reset preserves exempt first packet")
	_assert_eq(obf.transform_outgoing_id(0x035F), obf_move, "Reset produces identical obfuscated opcode")


func _test_packet_codecs() -> void:
	var prof := ProtocolProfile.create_unverified_reference_20180620()
	var login_pkt := RAthenaPackets.encode_ca_login(prof, "test_user", "test_pass_fixture")
	_assert_eq(login_pkt.size(), 55, "CA_LOGIN must be 55 bytes")
	_assert_eq(login_pkt[0] | (login_pkt[1] << 8), 0x0064, "CA_LOGIN opcode 0x0064")

	var move_pkt := RAthenaPackets.encode_cz_request_move(prof, 158, 193)
	_assert_eq(move_pkt.size(), 5, "CZ_REQUEST_MOVE must be 5 bytes")
	var decoded_move_pos := GridCoords.decode_pos_dir(move_pkt, 2)
	_assert_eq(decoded_move_pos["x"], 158, "CZ_REQUEST_MOVE x")
	_assert_eq(decoded_move_pos["y"], 193, "CZ_REQUEST_MOVE y")

	var cz_2021 := RAthenaPackets.encode_cz_enter(ProtocolProfile.create_rathena_20211103_pinned(), 2000001, 150001, 111, 500, 1)
	_assert_eq(cz_2021.size(), 23, "CZ_ENTER 20211103 must be 23 bytes")
	_assert_eq(cz_2021[22], 1, "CZ_ENTER 20211103 sex offset 22")
	var cz_2018 := RAthenaPackets.encode_cz_enter(prof, 2000001, 150001, 111, 500, 1)
	_assert_eq(cz_2018.size(), 19, "CZ_ENTER 20180620 must be 19 bytes")

	var dec_02eb := RAthenaPackets.decode_zc_accept_enter(prof, _build_zc_accept_enter_02eb(156, 191, 4))
	_assert(dec_02eb["ok"], "Decode 0x02EB ok")
	_assert_eq(dec_02eb["x"], 156, "Decode 0x02EB x")
	var dec_0a18 := RAthenaPackets.decode_zc_accept_enter(prof, _build_zc_accept_enter_0a18(120, 80, 2))
	_assert(dec_0a18["ok"], "Decode 0x0A18 ok")
	_assert_eq(dec_0a18["y"], 80, "Decode 0x0A18 y")

	var use_skill := RAthenaPackets.encode_cz_use_skill(prof, 5, 3, 2000001)
	_assert_eq(use_skill.size(), 10, "CZ_USE_SKILL must be 10 bytes")
	var ground_skill := RAthenaPackets.encode_cz_use_skill_toground(prof, 18, 4, 160, 192)
	_assert_eq(ground_skill.size(), 10, "CZ_USE_SKILL_TOGROUND must be 10 bytes")


func _test_session_full_flow_and_reconciliation() -> void:
	var prof := ProtocolProfile.create_unverified_reference_20180620()
	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)

	# 1. Login -> AC_ACCEPT_LOGIN (modern 0x0AC4)
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	_assert_eq(session.state, GameSession.State.AUTHENTICATING_LOGIN, "State after connect is AUTHENTICATING_LOGIN")
	_assert_eq(mock.sent_packets.size(), 1, "CA_LOGIN sent")

	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000001, 111, 222, 1, "127.0.0.1", 6121, "TestRO"))
	_assert_eq(session.state, GameSession.State.AWAITING_CHAR_ECHO, "Single char server auto-connects and awaits 4-byte AID echo")
	_assert_eq(mock.last_port, 6121, "Connected to char server port 6121")

	# 2. Char server 4-byte AID echo + HC_ACCEPT_ENTER (0x006B) fragmented in 2 pieces
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000001)
	var hc_pkt := _build_hc_accept_enter_006b(prof, 150001, "TestNovice", 4008, 10, 5, 120, 120, 40, 40, 2, "prontera.gat")
	var combined_char := PackedByteArray()
	combined_char.append_array(aid_echo.to_bytes())
	combined_char.append_array(hc_pkt)
	mock.push_server_bytes(combined_char.slice(0, 11))
	mock.push_server_bytes(combined_char.slice(11))

	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "State is CHAR_LIST_READY")
	_assert_eq(session.characters.size(), 1, "One character parsed")
	_assert_eq(session.characters[0]["name"], "TestNovice", "Character name parsed")
	_assert_eq(int(session.characters[0]["job"]), 4008, "Character job ID parsed")
	_assert_eq(JobCatalog.job_name(int(session.characters[0]["job"])), "Lord Knight", "Job ID mapped to rAthena class name")
	_assert_eq(int(session.characters[0]["base_level"]), 10, "Character base level parsed")
	_assert_eq(int(session.characters[0]["job_level"]), 5, "Character job level parsed")
	_assert_eq(str(session.characters[0]["map_name"]), "prontera.gat", "Character last map parsed after CharNum/hairColor/rename")

	# 3. Select character -> HC_NOTIFY_ZONESVR -> CZ_ENTER -> ZC_ACCEPT_ENTER
	session.select_character(0)
	_assert_eq(session.state, GameSession.State.SELECTING_CHAR, "State is SELECTING_CHAR")
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150001, "prontera.gat", "127.0.0.1", 5121))
	_assert_eq(session.state, GameSession.State.LOADING_MAP, "Connected to map server port 5121")
	_assert_eq(mock.last_port, 5121, "Map server port 5121")

	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "State is IN_GAME after ZC_ACCEPT_ENTER")
	_assert_eq(session.current_map, "prontera.gat", "Confirmed map name")
	_assert_eq(session.confirmed_pos, Vector2i(156, 191), "Confirmed spawn coordinates")

	# 4. Movement & ZC_STOPMOVE reconciliation
	session.request_move(Vector2i(165, 200))
	mock.push_server_bytes(_build_zc_notify_playermove(156, 191, 165, 200))
	_assert_eq(session.confirmed_pos, Vector2i(165, 200), "Move confirmed")
	mock.push_server_bytes(_build_zc_stopmove(2000001, 160, 195))
	_assert_eq(session.confirmed_pos, Vector2i(160, 195), "ZC_STOPMOVE reconciles character to server cell")

	# 5. Skills list, hotbar assign, upgrade confirmation, cast success & insufficient SP failure
	mock.push_server_bytes(_build_zc_par_change(RAthenaPackets.SP_SKILLPOINT, 2))
	mock.push_server_bytes(_build_zc_skillinfo_list([
		{"id": 5, "inf": 1, "lv": 1, "sp": 8, "range": 1, "name": "SM_BASH", "up": 1},
		{"id": 18, "inf": 2, "lv": 1, "sp": 40, "range": 9, "name": "MG_FIREWALL", "up": 0},
	]))
	_assert_eq(session.skills.size(), 2, "Received 2 skills from server")
	_assert_eq(int(session.player_stats["skill_point"]), 2, "Skill points updated via ZC_PAR_CHANGE")

	session.assign_skill_to_hotbar(0, 5)
	_assert_eq(session.hotbar_slots[0], 5, "Hotbar slot 0 assigned to skill 5")

	# Request upgrade -> level must NOT change locally until server confirms
	session.request_upgrade_skill(5)
	_assert_eq(int(session.get_skill(5)["level"]), 1, "Skill level stays 1 until server confirms")
	mock.push_server_bytes(_build_zc_skillinfo_update(5, 2, 8, 1, 1))
	mock.push_server_bytes(_build_zc_par_change(RAthenaPackets.SP_SKILLPOINT, 1))
	_assert_eq(int(session.get_skill(5)["level"]), 2, "Skill level updates after ZC_SKILLINFO_UPDATE")
	_assert_eq(int(session.player_stats["skill_point"]), 1, "Skill point updates after server confirmation")

	# Cast feedback tracking
	var cast_events := []
	session.skill_cast_result.connect(func(ok, sid, lv, msg, _t, _g):
		cast_events.append({"ok": ok, "sid": sid, "lv": lv, "msg": msg})
	)
	session.request_cast_skill(5)
	mock.push_server_bytes(_build_zc_use_skill_09cb(5, 2, 2000001, 2000001, 1))
	_assert_eq(cast_events.size(), 1, "Cast confirmation emitted")
	_assert(cast_events[0]["ok"], "Cast succeeded on ZC_USE_SKILL")

	session.request_cast_skill(18, 0, Vector2i(161, 195))
	mock.push_server_bytes(_build_zc_ack_touseskill(18, 1)) # cause 1 = insufficient SP
	_assert_eq(cast_events.size(), 2, "Cast rejection emitted")
	_assert(not cast_events[1]["ok"], "Rejection reported ok=false")
	_assert(str(cast_events[1]["msg"]).contains("SP"), "Insufficient SP message shown")
	session.free()


func _test_create_character() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	var make := RAthenaPackets.encode_ch_make_char(prof, "NewHero", 2, 4, 7, 0)
	_assert_eq(make.size(), 36, "CH_MAKE_CHAR 0x0A39 must be 36 bytes")
	_assert_eq(make[0] | (make[1] << 8), 0x0A39, "CH_MAKE_CHAR opcode 0x0A39")
	_assert_eq(make[26], 2, "CH_MAKE_CHAR slot at offset 26")
	_assert_eq(make[27] | (make[28] << 8), 4, "CH_MAKE_CHAR hair color at offset 27")
	_assert_eq(make[29] | (make[30] << 8), 7, "CH_MAKE_CHAR hair style at offset 29")
	_assert_eq(make[35], 0, "CH_MAKE_CHAR sex at offset 35")

	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000003, 333, 444, 1, "127.0.0.1", 6121, "PinnedRO"))
	session.connect_to_char_server(0)

	# Account echo + an empty character list (header only).
	var empty_list := ByteWriter.new()
	empty_list.write_u32(2000003)
	empty_list.write_u16(0x006B)
	empty_list.write_u16(27)
	empty_list.write_u8(9)
	empty_list.write_u8(9)
	var pad := PackedByteArray()
	pad.resize(21)
	empty_list.write_bytes(pad)
	mock.push_server_bytes(empty_list.to_bytes())
	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "Empty char list reaches CHAR_LIST_READY")
	_assert_eq(session.characters.size(), 0, "Empty char list has no characters")

	var results := []
	session.character_create_result.connect(func(ok, msg, slot): results.append({"ok": ok, "msg": msg, "slot": slot}))

	session.request_create_character("abc", 0, 1, 0, 1)
	_assert(results.size() == 1 and not results[0]["ok"], "Too-short name rejected locally")

	var sent_before := mock.sent_packets.size()
	session.request_create_character("NewHero", 0, 3, 2, 1)
	_assert_eq(mock.sent_packets.size(), sent_before + 1, "CH_MAKE_CHAR sent")
	var sent: PackedByteArray = mock.sent_packets[mock.sent_packets.size() - 1]
	_assert_eq(sent[0] | (sent[1] << 8), 0x0A39, "Session sends 0x0A39")

	# Refusal: name taken.
	mock.push_server_bytes(PackedByteArray([0x6E, 0x00, 0x00]))
	_assert(results.size() == 2 and not results[1]["ok"], "HC_REFUSE_MAKECHAR reported as failure")
	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "Refusal keeps char select open")

	# Accept: 0x0B6F + CHARACTER_INFO, reusing the list builder's record bytes.
	session.request_create_character("NewHero", 0, 3, 2, 1)
	var list_pkt := _build_hc_accept_enter_006b(prof, 150010, "NewHero", 0, 1, 1, 40, 40, 11, 11, 0, "new_1-1.gat")
	var accept := ByteWriter.new()
	accept.write_u16(0x0B6F)
	accept.write_bytes(list_pkt.slice(27))
	mock.push_server_bytes(accept.to_bytes())
	_assert(results.size() == 3 and results[2]["ok"], "HC_ACCEPT_MAKECHAR reported as success")
	_assert_eq(session.characters.size(), 1, "Created character added to list")
	_assert_eq(str(session.characters[0]["name"]), "NewHero", "Created character name decoded")
	_assert_eq(int(session.characters[0]["max_hp"]), 40, "Created character HP decoded")
	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "Still at char select after create")
	session.free()


func _test_session_20211103_pinned_flow() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	_assert(prof.is_pinned_and_configured(), "Pinned 20211103 profile reports pinned revision & PACKETVER")
	_assert_eq(prof.effective_packetver, 20211103, "Pinned PACKETVER is 20211103")

	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	_assert_eq(session.state, GameSession.State.CHAR_SERVER_SELECT, "Pauses at CHAR_SERVER_SELECT when auto_select_single_server=false")
	session.connect_to_char_server(0)

	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var hc_pkt := _build_hc_accept_enter_006b(prof, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat")
	var combined := PackedByteArray()
	combined.append_array(aid_echo.to_bytes())
	combined.append_array(hc_pkt)
	mock.push_server_bytes(combined)
	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "20211103 char list parsed")
	_assert_eq(int(session.characters[0]["hp"]), 250, "20211103 64-bit HP parsed")
	_assert_eq(int(session.characters[0]["sex"]), 1, "20211103 per-character sex parsed")
	_assert_eq(int(session.characters[0]["hair_color"]), 5, "20211103 hair colour parsed")

	session.select_character(0)
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "20211103 map entered via 0x02EB")
	_assert_eq(session.confirmed_pos, Vector2i(156, 191), "20211103 spawn coordinates")

	mock.push_server_bytes(_build_zc_par_change(RAthenaPackets.SP_SKILLPOINT, 1))
	mock.push_server_bytes(_build_zc_skillinfo_list_0b32([
		{"id": 5, "inf": 1, "lv": 1, "sp": 8, "range": 1, "up": 1, "lv2": 1},
	]))
	_assert_eq(session.skills.size(), 1, "20211103 0x0B32 skill list parsed")
	_assert_eq(session.skills[0]["name"], "Bash", "Local SkillCatalog provides name for 0x0B32")

	session.request_upgrade_skill(5)
	mock.push_server_bytes(_build_zc_skillinfo_update_0b33(5, 1, 2, 8, 1, 1, 2))
	_assert_eq(int(session.get_skill(5)["level"]), 2, "20211103 0x0B33 skill upgrade confirmed")

	var fail_events := []
	session.skill_cast_result.connect(func(ok, _sid, _lv, msg, _t, _g):
		fail_events.append({"ok": ok, "msg": msg})
	)
	mock.push_server_bytes(_build_zc_ack_touseskill_14(5, 1))
	_assert_eq(fail_events.size(), 1, "20211103 14-byte 0x0110 parsed")
	_assert(not fail_events[0]["ok"], "14-byte 0x0110 marks cast failure")

	# A real server sends many packets the client does not handle (inventory, markers...).
	# With the generated length table they must be framed and skipped, not end the session.
	var burst := ByteWriter.new()
	burst.write_u16(0x0B08) # ZC_INVENTORY_START (variable)
	burst.write_u16(8)
	burst.write_bytes(PackedByteArray([0, 0, 0, 0]))
	burst.write_u16(0x0B0B) # ZC_INVENTORY_END (fixed 4)
	burst.write_u8(0)
	burst.write_u8(0)
	burst.write_u16(0x01D7) # ZC_SPRITE_CHANGE2 (15 bytes in 20211103; trailing val2=0 must not look like 0x0000)
	burst.write_u32(2000002)
	burst.write_u8(2) # LOOK_WEAPON
	burst.write_u32(0)
	burst.write_u32(0)
	burst.write_u16(0x09C1) # ZC_C_MARKERINFO (fixed 10, not handled by the client)
	burst.write_u32(1)
	burst.write_u16(10)
	burst.write_u16(20)
	burst.write_bytes(_build_zc_par_change(RAthenaPackets.SP_HP, 123))
	var burst_bytes := burst.to_bytes()
	for i in range(burst_bytes.size()):
		mock.push_server_bytes(burst_bytes.slice(i, i + 1))
	_assert_eq(session.state, GameSession.State.IN_GAME, "Unhandled server packets are skipped, session stays in game")
	_assert_eq(int(session.player_stats["hp"]), 123, "Packet after skipped ones is still parsed")

	# Status window data: ZC_STATUS, raising a stat, and its ACK.
	var st := ByteWriter.new()
	st.write_u16(0x00BD)
	st.write_u16(7)  # status points
	for v in [9, 2, 5, 0, 1, 0, 1, 0, 5, 1, 1, 0]:  # str/agi/vit/int/dex/luk base,plus
		st.write_u8(v)
	var st_bytes := st.to_bytes()
	st_bytes.resize(44)  # remaining derived stats (ATK, DEF...) are not read yet
	mock.push_server_bytes(st_bytes)
	_assert_eq(int(session.player_stats["status_point"]), 7, "ZC_STATUS status points parsed")
	_assert_eq(int(session.player_stats["str"]), 11, "ZC_STATUS STR = base + plus")
	_assert_eq(int(session.player_stats["dex_base"]), 5, "ZC_STATUS DEX base kept")

	mock.sent_packets.clear()
	session.request_raise_stat(RAthenaPackets.SP_STR)
	_assert_eq(mock.sent_packets.size(), 1, "Raise stat sends one packet")
	_assert_eq(mock.sent_packets[0], PackedByteArray([0xBB, 0x00, 13, 0, 1]), "CZ_STATUS_CHANGE bytes")

	var ack := ByteWriter.new()
	ack.write_u16(0x00BC)
	ack.write_u16(RAthenaPackets.SP_STR)
	ack.write_u8(1)
	ack.write_u8(10)
	mock.push_server_bytes(ack.to_bytes())
	_assert_eq(int(session.player_stats["str_base"]), 10, "ZC_STATUS_CHANGE_ACK updates base STR")
	_assert_eq(int(session.player_stats["str"]), 12, "STR total keeps the plus bonus")
	mock.push_server_bytes(_build_zc_par_change(RAthenaPackets.SP_STATUSPOINT, 5))
	_assert_eq(int(session.player_stats["status_point"]), 5, "SP_STATUSPOINT updates status points")

	# Inventory: START, normal + equip lists, END, then use / equip / unequip round trips.
	var inv_events := []
	session.inventory_updated.connect(func(items): inv_events.append(items.size()))
	var start := ByteWriter.new()
	start.write_u16(0x0B08)
	start.write_u16(6)
	start.write_u8(0)  # invType: main inventory
	start.write_u8(0)  # empty name
	mock.push_server_bytes(start.to_bytes())
	mock.push_server_bytes(_build_inventory_normal([{"index": 2, "id": 501, "type": 0, "count": 5}]))
	mock.push_server_bytes(_build_inventory_equip([{"index": 3, "id": 1201, "type": 5, "location": 0x0002, "wear": 0x0002, "refine": 4}]))
	_assert_eq(session.inventory.size(), 0, "Inventory is applied only at ZC_INVENTORY_END")
	mock.push_server_bytes(PackedByteArray([0x0B, 0x0B, 0, 0]))
	_assert_eq(session.inventory.size(), 2, "Inventory lists parsed")
	_assert_eq(inv_events.size(), 1, "One inventory_updated for the whole load")
	_assert_eq(session.get_item(2)["name"], "Red Potion", "Item name from generated pre-re table")
	_assert_eq(int(session.get_item(2)["amount"]), 5, "Normal item amount")
	_assert_eq(session.get_item(3)["name"], "+4 Knife", "Equip item shows refine")
	_assert_eq(session.get_equipped_items().size(), 1, "Worn equipment detected from WearState")

	mock.sent_packets.clear()
	session.request_use_item(2)
	_assert_eq(mock.sent_packets[0], PackedByteArray([0x39, 0x04, 2, 0, 0x82, 0x84, 0x1E, 0x00]), "CZ_USE_ITEM bytes (index, AID 2000002)")
	var use_ack := ByteWriter.new()
	use_ack.write_u16(0x01C8)
	use_ack.write_u16(2)
	use_ack.write_u32(501)
	use_ack.write_u32(2000002)
	use_ack.write_u16(4)
	use_ack.write_u8(1)
	mock.push_server_bytes(use_ack.to_bytes())
	_assert_eq(int(session.get_item(2)["amount"]), 4, "ZC_USE_ITEM_ACK sets remaining amount")

	mock.sent_packets.clear()
	session.request_unequip_item(3)
	_assert_eq(mock.sent_packets[0], PackedByteArray([0xAB, 0x00, 3, 0]), "CZ_REQ_TAKEOFF_EQUIP bytes")
	var off_ack := ByteWriter.new()
	off_ack.write_u16(0x099A)
	off_ack.write_u16(3)
	off_ack.write_u32(0x0002)
	off_ack.write_u8(0)  # 0 = success at this PACKETVER
	mock.push_server_bytes(off_ack.to_bytes())
	_assert_eq(session.get_equipped_items().size(), 0, "ZC_REQ_TAKEOFF_EQUIP_ACK clears the slot")

	mock.sent_packets.clear()
	session.request_equip_item(3)
	_assert_eq(mock.sent_packets[0], PackedByteArray([0x98, 0x09, 3, 0, 0x02, 0, 0, 0]), "CZ_REQ_WEAR_EQUIP bytes")
	var wear_ack := ByteWriter.new()
	wear_ack.write_u16(0x0999)
	wear_ack.write_u16(3)
	wear_ack.write_u32(0x0002)
	wear_ack.write_u16(0)
	wear_ack.write_u8(0)
	mock.push_server_bytes(wear_ack.to_bytes())
	_assert_eq(int(session.get_item(3)["equip_slot"]), 0x0002, "ZC_REQ_WEAR_EQUIP_ACK sets the slot")

	var del := ByteWriter.new()
	del.write_u16(0x07FA)
	del.write_u16(0)
	del.write_u16(2)
	del.write_u16(4)
	mock.push_server_bytes(del.to_bytes())
	_assert(session.get_item(2).is_empty(), "ZC_DELETE_ITEM_FROM_BODY removes an emptied stack")
	_assert_eq(session.state, GameSession.State.IN_GAME, "Still in game after inventory packets")
	session.free()


func _test_generated_length_tables() -> void:
	var gen: Dictionary = ProtocolProfile.GeneratedLengths20211103.LENGTHS
	_assert(gen.size() > 500, "Generated 20211103 table is populated")
	_assert_eq(ProtocolProfile.GeneratedLengths20211103.PACKETVER, 20211103, "Generated table PACKETVER")
	_assert_eq(ProtocolProfile.GeneratedLengths20211103.RATHENA_REVISION, ProtocolProfile.PINNED_CLONE_REVISION, "Generated table matches pinned revision")

	# Every server->client packet the client registers by hand must agree with the table
	# generated from rAthena, so a hand-typed length can never silently misframe.
	var profiles := [ProtocolProfile.create_rathena_20211103_pinned(), ProtocolProfile.create_unverified_reference_20180620()]
	var tables := [gen, ProtocolProfile.GeneratedLengths20180620.LENGTHS]
	for i in range(profiles.size()):
		var prof: ProtocolProfile = profiles[i]
		var table: Dictionary = tables[i]
		for logical_name in prof.packet_ids:
			if not (logical_name.begins_with("AC_") or logical_name.begins_with("HC_") or logical_name.begins_with("ZC_") or logical_name.begins_with("SC_")):
				continue
			var opcode: int = prof.packet_ids[logical_name]
			if table.has(opcode):
				_assert_eq(int(prof.packet_lengths[opcode]), int(table[opcode]), "%s %s 0x%04X length matches generated table" % [prof.profile_name, logical_name, opcode])

	_assert_eq(int(gen[0x0B0B]), 4, "ZC_INVENTORY_END is fixed 4 bytes")
	_assert_eq(int(gen[0x0B32]), -1, "ZC_SKILLINFO_LIST is variable length")


func _test_session_refused_login_and_resume_drop() -> void:
	var prof := ProtocolProfile.create_unverified_reference_20180620()
	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)

	var failed_msgs := []
	session.login_failed.connect(func(m): failed_msgs.append(m))
	session.begin_login("127.0.0.1", 6900, "bad_user", "bad_pass")
	var ref := ByteWriter.new()
	ref.write_u16(0x083E)
	ref.write_u32(1)
	ref.write_fixed_string("", 20)
	mock.push_server_bytes(ref.to_bytes())
	_assert_eq(failed_msgs.size(), 1, "AC_REFUSE_LOGIN emits login_failed")
	_assert_eq(session.state, GameSession.State.ERROR, "State transitions to ERROR on refused login")

	# Background pause/resume drop triggers RECONNECT_REQUIRED
	var mock2 := MockTransport.new()
	var s2 := GameSession.new(prof, mock2)
	s2.state = GameSession.State.IN_GAME
	var reconnects := []
	s2.reconnect_prompted.connect(func(r): reconnects.append(r))
	s2.on_app_paused()
	mock2.is_open = false
	s2.on_app_resumed()
	_assert_eq(s2.state, GameSession.State.RECONNECT_REQUIRED, "Resume with dropped socket transitions to RECONNECT_REQUIRED")
	_assert_eq(reconnects.size(), 1, "Reconnect prompt emitted")

	session.free()
	s2.free()


func _test_auto_reconnect() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	session.connect_to_char_server(0)
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var combined := PackedByteArray()
	combined.append_array(aid_echo.to_bytes())
	combined.append_array(_build_hc_accept_enter_006b(prof, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat"))
	mock.push_server_bytes(combined)
	session.select_character(0)
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "Auto-reconnect test in game")

	var prompts := []
	var back := []
	session.reconnect_prompted.connect(func(r): prompts.append(r))
	session.reconnected.connect(func(): back.append(true))
	mock.simulate_drop()
	_assert(session.reconnecting, "A drop in game starts reconnecting instead of disconnecting")
	_assert_eq(prompts.size(), 0, "No Reconnect prompt while reconnecting by itself")
	session.step(0.6)
	_assert_eq(session.state, GameSession.State.AUTHENTICATING_LOGIN, "Reconnect logs in again")
	_assert_eq(mock.last_port, 6900, "Reconnect goes to the login server")

	# Login server still refuses (the old session is not gone yet): wait and try again.
	var ref := ByteWriter.new()
	ref.write_u16(0x083E)
	ref.write_u32(3)
	ref.write_fixed_string("", 20)
	mock.push_server_bytes(ref.to_bytes())
	_assert(session.reconnecting, "A refused login during reconnect keeps retrying")
	_assert_eq(session.state, GameSession.State.RECONNECT_REQUIRED, "Waiting before the next attempt")
	session.step(GameSession.RECONNECT_RETRY_SEC + 0.1)
	_assert_eq(session.state, GameSession.State.AUTHENTICATING_LOGIN, "Second reconnect attempt")

	# This time the same account, server and character come back without any UI.
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	mock.push_server_bytes(combined)
	_assert_eq(session.state, GameSession.State.SELECTING_CHAR, "Reconnect picks the same character")
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "Back in game after reconnecting")
	_assert(not session.reconnecting and back.size() == 1, "reconnected emitted once")

	# Log Out stops it for good.
	session.disconnect_session("bye")
	mock.simulate_drop()
	_assert(not session.reconnecting, "No reconnect after Log Out")
	session.free()


# --- Synthetic binary fixture builders ---

func _build_ac_accept_login_0ac4(aid: int, lid1: int, lid2: int, sex: int, ip_str: String, port: int, srv_name: String) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0AC4)
	w.write_u16(64 + 160)
	w.write_u32(lid1)
	w.write_u32(aid)
	w.write_u32(lid2)
	w.write_u32(0)
	w.write_fixed_string("2026-12-11", 26)
	w.write_u8(sex)
	w.write_bytes(PackedByteArray()) # padded below
	var token := PackedByteArray()
	token.resize(17)
	w.write_bytes(token)
	var parts := ip_str.split(".")
	var ip_u32 := int(parts[0]) | (int(parts[1]) << 8) | (int(parts[2]) << 16) | (int(parts[3]) << 24)
	w.write_u32(ip_u32)
	w.write_u16(port)
	w.write_fixed_string(srv_name, 20)
	w.write_u16(1)
	w.write_u16(0)
	w.write_u16(0)
	var unk := PackedByteArray()
	unk.resize(128)
	w.write_bytes(unk)
	return w.to_bytes()


func _build_hc_accept_enter_006b(prof: ProtocolProfile, cid: int, cname: String, job: int, blv: int, jlv: int, hp: int, mhp: int, sp: int, msp: int, skpt: int, map_name: String) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x006B)
	w.write_u16(27 + prof.char_info_stride)
	w.write_u8(9)
	w.write_u8(9)
	var pad := PackedByteArray()
	pad.resize(21)
	w.write_bytes(pad)

	var c := ByteWriter.new()
	c.write_u32(cid)
	c.write_u32(0); c.write_u32(0) # base_exp u64
	c.write_u32(1000) # zeny
	c.write_u32(0); c.write_u32(0) # job_exp u64
	c.write_u32(jlv)
	c.write_u32(0); c.write_u32(0) # opt1, opt2
	c.write_u32(0); c.write_u32(0); c.write_u32(0) # option, karma, manner
	c.write_u16(0) # status_point
	if prof.char_info_64bit_hpsp:
		c.write_u32(hp); c.write_u32(0)
		c.write_u32(mhp); c.write_u32(0)
		c.write_u32(sp); c.write_u32(0)
		c.write_u32(msp); c.write_u32(0)
	else:
		c.write_u32(hp); c.write_u32(mhp)
		c.write_u16(sp); c.write_u16(msp)
	c.write_u16(150) # speed
	c.write_u16(job)
	c.write_u16(1) # head
	c.write_u16(0) # body
	c.write_u16(0) # weapon
	c.write_u16(blv)
	c.write_u16(skpt)
	c.write_u16(0); c.write_u16(0); c.write_u16(0); c.write_u16(0) # acc, shield, acc2, acc3
	c.write_u16(0); c.write_u16(0) # palettes
	c.write_fixed_string(cname, 24)
	for _s in range(6):
		c.write_u8(1)
	c.write_u8(0) # CharNum (slot 0)
	c.write_u8(5) # hairColor (non-zero so a misaligned read is caught)
	c.write_u16(1) # bIsChangedCharName (rAthena sends 1 when no rename is pending)
	c.write_fixed_string(map_name, 16)
	if prof.char_info_stride - c.size() >= 17:
		for _i in range(4):
			c.write_u32(0) # DelRevDate, robePalette, slot/name change counts
		c.write_u8(1) # sex: male
	var rem := prof.char_info_stride - c.size()
	if rem > 0:
		var tail := PackedByteArray()
		tail.resize(rem)
		c.write_bytes(tail)
	w.write_bytes(c.to_bytes())
	return w.to_bytes()


func _build_hc_notify_zonesvr_0ac5(cid: int, map_name: String, ip_str: String, port: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0AC5)
	w.write_u32(cid)
	w.write_fixed_string(map_name, 16)
	var parts := ip_str.split(".")
	w.write_u32(int(parts[0]) | (int(parts[1]) << 8) | (int(parts[2]) << 16) | (int(parts[3]) << 24))
	w.write_u16(port)
	var dom := PackedByteArray()
	dom.resize(128)
	w.write_bytes(dom)
	return w.to_bytes()


func _build_zc_accept_enter_0a18(x: int, y: int, dir: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0A18)
	w.write_u32(1234)
	w.write_bytes(GridCoords.encode_pos_dir(x, y, dir))
	w.write_u8(5)
	w.write_u8(5)
	w.write_u16(0)
	w.write_u8(1)
	return w.to_bytes()


func _build_zc_notify_playermove(x0: int, y0: int, x1: int, y1: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0087)
	w.write_u32(2000)
	w.write_bytes(GridCoords.encode_move_data(x0, y0, x1, y1))
	return w.to_bytes()


func _build_zc_stopmove(aid: int, x: int, y: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0088)
	w.write_u32(aid)
	w.write_u16(x)
	w.write_u16(y)
	return w.to_bytes()


func _build_inventory_normal(items: Array) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0B09)
	w.write_u16(5 + items.size() * RAthenaPackets.NORMALITEM_INFO_SIZE)
	w.write_u8(0)
	for it in items:
		w.write_u16(int(it["index"]))
		w.write_u32(int(it["id"]))
		w.write_u8(int(it["type"]))
		w.write_u16(int(it["count"]))
		w.write_u32(0)  # WearState
		for i in range(4):
			w.write_u32(0)  # cards
		w.write_u32(0)  # HireExpireDate
		w.write_u8(1)  # identified
	return w.to_bytes()


func _build_inventory_equip(items: Array) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0B39)
	w.write_u16(5 + items.size() * RAthenaPackets.EQUIPITEM_INFO_SIZE)
	w.write_u8(0)
	for it in items:
		w.write_u16(int(it["index"]))
		w.write_u32(int(it["id"]))
		w.write_u8(int(it["type"]))
		w.write_u32(int(it["location"]))
		w.write_u32(int(it["wear"]))
		for i in range(4):
			w.write_u32(0)
		w.write_u32(0)  # HireExpireDate
		w.write_u16(0)  # bindOnEquipType
		w.write_u16(0)  # sprite
		w.write_u8(0)  # option count
		for i in range(25):
			w.write_u8(0)
		w.write_u8(int(it["refine"]))
		w.write_u8(0)  # grade
		w.write_u8(1)  # identified
	return w.to_bytes()


func _build_zc_par_change(var_id: int, val: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x00B0)
	w.write_u16(var_id)
	w.write_u32(val)
	return w.to_bytes()


func _build_zc_skillinfo_list(items: Array) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x010F)
	w.write_u16(4 + items.size() * 37)
	for it in items:
		w.write_u16(int(it["id"]))
		w.write_u32(int(it["inf"]))
		w.write_u16(int(it["lv"]))
		w.write_u16(int(it["sp"]))
		w.write_u16(int(it["range"]))
		w.write_fixed_string(str(it["name"]), 24)
		w.write_u8(int(it["up"]))
	return w.to_bytes()


func _build_zc_skillinfo_update(sid: int, lv: int, sp: int, rng: int, up: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x010E)
	w.write_u16(sid)
	w.write_u16(lv)
	w.write_u16(sp)
	w.write_u16(rng)
	w.write_u8(up)
	return w.to_bytes()


func _build_zc_use_skill_09cb(sid: int, lv: int, tid: int, src_id: int, ok: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x09CB)
	w.write_u16(sid)
	w.write_u32(lv)
	w.write_u32(tid)
	w.write_u32(src_id)
	w.write_u8(ok)
	return w.to_bytes()


func _build_zc_accept_enter_02eb(x: int, y: int, dir: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x02EB)
	w.write_u32(1234)
	w.write_bytes(GridCoords.encode_pos_dir(x, y, dir))
	w.write_u8(5)
	w.write_u8(5)
	w.write_u16(0)
	return w.to_bytes()


func _build_zc_skillinfo_list_0b32(items: Array) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0B32)
	w.write_u16(4 + items.size() * 15)
	for it in items:
		w.write_u16(int(it["id"]))
		w.write_u32(int(it["inf"]))
		w.write_u16(int(it["lv"]))
		w.write_u16(int(it["sp"]))
		w.write_u16(int(it["range"]))
		w.write_u8(int(it["up"]))
		w.write_u16(int(it["lv2"]))
	return w.to_bytes()


func _build_zc_skillinfo_update_0b33(sid: int, inf: int, lv: int, sp: int, rng: int, up: int, lv2: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0B33)
	w.write_u16(sid)
	w.write_u32(inf)
	w.write_u16(lv)
	w.write_u16(sp)
	w.write_u16(rng)
	w.write_u8(up)
	w.write_u16(lv2)
	return w.to_bytes()


func _build_zc_ack_touseskill_14(sid: int, cause: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0110)
	w.write_u16(sid)
	w.write_u32(0)
	w.write_u32(0)
	w.write_u8(0)
	w.write_u8(cause)
	return w.to_bytes()


func _build_zc_ack_touseskill(sid: int, cause: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0110)
	w.write_u16(sid)
	w.write_u16(0)
	w.write_u16(0)
	w.write_u8(0)
	w.write_u8(cause)
	return w.to_bytes()


## Builds packet_idle_unit (0x09FF, kind "stand"), packet_spawn_unit (0x09FE, "new") or
## packet_unit_walking (0x09FD, "move") in rAthena's field order (packets_struct.hpp).
## Sizes for PACKETVER 20211103 (compiled from the structs): 108, 107, 114.
func _build_unit_entry(kind: String, object_type: int, id: int, job: int, name: String,
		x: int, y: int, dir: int = 0, dst := Vector2i.ZERO, speed: int = 200, with_shield: bool = true) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16({"stand": 0x09FF, "new": 0x09FE, "move": 0x09FD}[kind])
	w.write_u16(0) # length, patched below
	w.write_u8(object_type)
	w.write_u32(id)      # AID
	w.write_u32(id)      # GID
	w.write_i16(speed)
	w.write_i16(0)       # bodyState
	w.write_i16(0)       # healthState
	w.write_u32(0)       # effectState
	w.write_i16(job)
	w.write_u16(2)       # head (hair style)
	w.write_u32(0)       # weapon
	if with_shield:
		w.write_u32(0)   # shield
	w.write_u16(0)       # accessory
	if kind == "move":
		w.write_u32(12345) # moveStartTime
	w.write_u16(0)       # accessory2
	w.write_u16(0)       # accessory3
	w.write_i16(0)       # headpalette
	w.write_i16(0)       # bodypalette
	w.write_i16(0)       # headDir
	w.write_u16(0)       # robe
	w.write_u32(0)       # GUID
	w.write_i16(0)       # GEmblemVer
	w.write_i16(0)       # honor
	w.write_u32(0)       # virtue
	w.write_u8(0)        # isPKModeON
	w.write_u8(1)        # sex
	if kind == "move":
		w.write_bytes(GridCoords.encode_move_data(x, y, dst.x, dst.y, 8, 8))
	else:
		w.write_bytes(GridCoords.encode_pos_dir(x, y, dir))
	w.write_u8(5)        # xSize
	w.write_u8(5)        # ySize
	if kind == "stand":
		w.write_u8(0)    # state
	w.write_i16(12)      # clevel
	w.write_i16(0)       # font
	w.write_u32(500)     # maxHP
	w.write_u32(420)     # HP
	w.write_u8(0)        # isBoss
	w.write_u16(0)       # body
	w.write_fixed_string(name, 24)
	w.patch_u16_at(2, w.size())
	return w.to_bytes()


func _build_zc_notify_vanish(id: int, vanish_type: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0080)
	w.write_u32(id)
	w.write_u8(vanish_type)
	return w.to_bytes()


func _build_zc_notify_act(src: int, target: int, damage: int, action: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x08C8)
	w.write_u32(src)
	w.write_u32(target)
	w.write_u32(1000) # serverTick
	w.write_u32(400)  # srcSpeed
	w.write_u32(300)  # dmgSpeed
	w.write_u32(damage)
	w.write_u8(0)     # isSPDamage
	w.write_i16(1)    # count
	w.write_u8(action)
	w.write_u32(0)    # leftDamage
	return w.to_bytes()


func _test_unit_packets() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	_assert_eq(_build_unit_entry("stand", 5, 1, 1002, "Poring", 1, 1).size(), 108, "packet_idle_unit is 108 bytes")
	_assert_eq(_build_unit_entry("new", 5, 1, 1002, "Poring", 1, 1).size(), 107, "packet_spawn_unit is 107 bytes")
	_assert_eq(_build_unit_entry("move", 5, 1, 1002, "Poring", 1, 1).size(), 114, "packet_unit_walking is 114 bytes")
	_assert(not prof.is_ignored(0x09FF) and not prof.is_ignored(0x09FD) and not prof.is_ignored(0x0080),
		"Unit packets are decoded, not ignored")

	var idle := RAthenaPackets.decode_zc_unit_entry(prof, _build_unit_entry("stand", 5, 110000123, 1002, "Poring", 160, 190, 4), "stand")
	_assert(idle["ok"], "Idle unit decodes")
	_assert_eq(int(idle["id"]), 110000123, "Idle unit id")
	_assert_eq(int(idle["object_type"]), RAthenaPackets.UNIT_MOB, "Idle unit is a monster")
	_assert_eq(int(idle["job"]), 1002, "Idle unit mob class")
	_assert_eq(Vector2i(int(idle["x"]), int(idle["y"])), Vector2i(160, 190), "Idle unit cell")
	_assert_eq(int(idle["dir"]), 4, "Idle unit direction")
	_assert_eq(int(idle["hp"]), 420, "Idle unit HP")
	_assert_eq(str(idle["name"]), "Poring", "Idle unit name")

	var walk := RAthenaPackets.decode_zc_unit_entry(prof, _build_unit_entry("move", 5, 7, 1002, "Poring", 160, 190, 0, Vector2i(163, 188), 400), "move")
	_assert(walk["ok"], "Walking unit decodes")
	_assert_eq(Vector2i(int(walk["dst_x"]), int(walk["dst_y"])), Vector2i(163, 188), "Walking unit destination")
	_assert_eq(int(walk["speed"]), 400, "Walking unit speed")
	_assert_eq(str(walk["name"]), "Poring", "Walking unit name after moveStartTime")

	var old_prof := ProtocolProfile.create_unverified_reference_20180620()
	var old_idle := RAthenaPackets.decode_zc_unit_entry(old_prof,
		_build_unit_entry("stand", 5, 9, 1031, "Poporing", 50, 60, 2, Vector2i.ZERO, 200, false), "stand")
	_assert(old_idle["ok"] and str(old_idle["name"]) == "Poporing", "20180620 unit entry has no shield field")

	# Session: appear, walk, attack, die; and the player's own id is not a unit.
	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	session.connect_to_char_server(0)
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var combined := PackedByteArray()
	combined.append_array(aid_echo.to_bytes())
	combined.append_array(_build_hc_accept_enter_006b(prof, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat"))
	mock.push_server_bytes(combined)
	session.select_character(0)
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "Unit test session is in game")

	var events := []
	session.unit_appeared.connect(func(u): events.append(["appeared", int(u["id"])]))
	session.unit_moved.connect(func(id, _s, d, _sp): events.append(["moved", id, d]))
	session.unit_vanished.connect(func(id, t): events.append(["vanished", id, t]))
	session.unit_acted.connect(func(a): events.append(["acted", int(a["src_id"]), int(a["damage"])]))

	var burst := PackedByteArray()
	burst.append_array(_build_unit_entry("stand", 5, 501, 1002, "Poring", 160, 190))
	burst.append_array(_build_unit_entry("stand", 0, 2000002, 0, "PinnedNovice", 156, 191)) # self: ignored
	burst.append_array(_build_unit_entry("move", 5, 501, 1002, "Poring", 160, 190, 0, Vector2i(158, 190)))
	burst.append_array(_build_zc_notify_act(2000002, 501, 17, 0))
	burst.append_array(_build_zc_notify_vanish(501, 1))
	mock.push_server_bytes(burst)
	_assert_eq(session.state, GameSession.State.IN_GAME, "Unit packets keep the session in game")
	_assert_eq(events.size(), 4, "Unit events: appear, move, act, vanish (self skipped)")
	if events.size() == 4:
		_assert_eq(events[0], ["appeared", 501], "Monster appeared")
		_assert_eq(events[1], ["moved", 501, Vector2i(158, 190)], "Monster walked")
		_assert_eq(events[2], ["acted", 2000002, 17], "Player hit the monster")
		_assert_eq(events[3], ["vanished", 501, 1], "Monster died")
	_assert(not session.units.has(501), "Dead monster removed from session.units")


## A 20211103 session that is in game (account 2000002), for the NPC and char-select tests.
func _in_game_session(mock: MockTransport) -> GameSession:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	session.connect_to_char_server(0)
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var combined := PackedByteArray()
	combined.append_array(aid_echo.to_bytes())
	combined.append_array(_build_hc_accept_enter_006b(prof, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat"))
	mock.push_server_bytes(combined)
	session.select_character(0)
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	return session


static func _build_npc_text(opcode: int, npc_id: int, text: String) -> PackedByteArray:
	var body := text.to_utf8_buffer()
	body.append(0)
	var w := ByteWriter.new()
	w.write_u16(opcode)
	w.write_u16(8 + body.size())
	w.write_u32(npc_id)
	w.write_bytes(body)
	return w.to_bytes()


static func _build_npc_id(opcode: int, npc_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(opcode)
	w.write_u32(npc_id)
	return w.to_bytes()


func _test_npc_dialog() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	_assert_eq(RAthenaPackets.encode_cz_contactnpc(prof, 110000005).size(), 7, "CZ_CONTACTNPC is 7 bytes")
	_assert_eq(RAthenaPackets.encode_cz_choose_menu(prof, 5, 2).size(), 7, "CZ_CHOOSE_MENU is 7 bytes")
	_assert_eq(RAthenaPackets.encode_cz_npc_id_only(prof, "CZ_REQ_NEXT_SCRIPT", 5).size(), 6, "CZ_REQ_NEXT_SCRIPT is 6 bytes")
	_assert_eq(RAthenaPackets.encode_cz_npc_id_only(prof, "CZ_CLOSE_DIALOG", 5).size(), 6, "CZ_CLOSE_DIALOG is 6 bytes")
	_assert_eq(RAthenaPackets.encode_cz_input_editdlg(prof, 5, -3).size(), 10, "CZ_INPUT_EDITDLG is 10 bytes")
	var str_pkt := RAthenaPackets.encode_cz_input_editdlgstr(prof, 5, "abc")
	_assert_eq(str_pkt.size(), 12, "CZ_INPUT_EDITDLGSTR: header 8 + text + NUL")
	_assert_eq(str_pkt.decode_u16(2), 12, "CZ_INPUT_EDITDLGSTR length field")
	_assert(not prof.is_ignored(0x00B6), "0x00B6 is ZC_CLOSE_DIALOG, decoded rather than ignored")
	_assert_eq(str(RAthenaPackets.split_npc_menu("Yes:No:")), str(["Yes", "No"]), "Menu trailing colon")
	_assert_eq(str(RAthenaPackets.split_npc_menu("A::C")), str(["A", "", "C"]), "Empty menu entry keeps its index")
	_assert_eq(RAthenaPackets.npc_text_to_bbcode("[Kafra] ^0000FFHello^000000 there"),
		"[lb]Kafra] [color=#0000ff]Hello[/color] there", "Script colours become BBCode")
	_assert_eq(NpcDialog.display_name("Kafra Employee#prt1"), "Kafra Employee", "Hidden NPC name part removed")

	var mock := MockTransport.new()
	var session := _in_game_session(mock)
	_assert_eq(session.state, GameSession.State.IN_GAME, "NPC test session is in game")
	var events := []
	session.npc_dialog.connect(func(ev): events.append(ev))

	mock.sent_packets.clear()
	session.talk_to_npc(110000005)
	_assert_eq(mock.sent_packets.size(), 1, "Talking sends one packet")
	if mock.sent_packets.size() == 1:
		var talk: PackedByteArray = mock.sent_packets[0]
		_assert_eq(talk.decode_u16(0), 0x0090, "Talk is CZ_CONTACTNPC")
		_assert_eq(talk.decode_u32(2), 110000005, "Talk carries the NPC id")
		_assert_eq(talk[6], 1, "Talk type is click")

	var burst := PackedByteArray()
	burst.append_array(_build_npc_text(0x00B4, 110000005, "[Kafra] Welcome!"))
	burst.append_array(_build_npc_id(0x00B5, 110000005))
	mock.push_server_bytes(burst)
	_assert_eq(events.size(), 2, "Text and Next events")
	if events.size() == 2:
		_assert_eq(events[0]["type"], "text", "First event is text")
		_assert_eq(events[0]["text"], "[Kafra] Welcome!", "Dialog text")
		_assert_eq(events[1]["type"], "next", "Then a Next button")
	_assert_eq(session.npc_dialog_id, 110000005, "Dialog belongs to the NPC")

	mock.sent_packets.clear()
	session.npc_next()
	_assert(mock.sent_packets.size() == 1 and (mock.sent_packets[0] as PackedByteArray).decode_u16(0) == 0x00B9, "Next sends CZ_REQ_NEXT_SCRIPT")

	mock.push_server_bytes(_build_npc_text(0x00B7, 110000005, "Save:Storage:Cancel:"))
	_assert_eq(events[-1]["type"], "menu", "Menu event")
	_assert_eq(str(events[-1]["options"]), str(["Save", "Storage", "Cancel"]), "Menu options")
	mock.sent_packets.clear()
	session.npc_choose(2)
	_assert(mock.sent_packets.size() == 1 and (mock.sent_packets[0] as PackedByteArray)[6] == 2, "Choice 2 sent")

	mock.push_server_bytes(_build_npc_id(0x00B6, 110000005))
	_assert_eq(events[-1]["type"], "close", "Close button event")
	mock.sent_packets.clear()
	session.npc_close()
	_assert(mock.sent_packets.size() == 1 and (mock.sent_packets[0] as PackedByteArray).decode_u16(0) == 0x0146, "Close sends CZ_CLOSE_DIALOG")
	_assert_eq(events[-1]["type"], "end", "Closing ends the dialog")
	_assert_eq(session.npc_dialog_id, 0, "No dialog open after close")

	# The window follows the events.
	var dlg := NpcDialog.new()
	dlg._ready() # not in the tree here (nodes made in _init get no _ready)
	dlg.handle_event({"type": "text", "npc_id": 7, "text": "^FF0000Hi^000000"})
	dlg.handle_event({"type": "menu", "npc_id": 7, "options": ["One", "", "Three"]})
	_assert(dlg.visible, "Dialog window opens on text")
	_assert_eq(dlg.shown_text(), "Hi", "Window shows the text without colour codes")
	_assert_eq(dlg.mode(), "menu", "Window shows the menu")
	_assert_eq(str(dlg.menu_labels()), str(["One", "Three"]), "Empty menu entries are hidden")
	dlg.handle_event({"type": "end", "npc_id": 7})
	_assert(not dlg.visible, "Window closes on end")
	dlg.free()


func _test_server_version_line_hidden() -> void:
	_assert(GameSession.is_server_version_line("rAthena Version Git Hash: 1c3305835acb"), "Git version line hidden")
	_assert(GameSession.is_server_version_line("rAthena Version SVN: r17000"), "SVN version line hidden")
	_assert(GameSession.is_server_version_line("Cannot determine SVN/Git version."), "Unknown version line hidden")
	_assert(not GameSession.is_server_version_line("PinnedNovice : rAthena Version is cool"), "Player chat kept")
	var mock := MockTransport.new()
	var session := _in_game_session(mock)
	var lines := []
	session.chat_received.connect(func(_k, t): lines.append(t))
	var w := ByteWriter.new()
	var body := "rAthena Version Git Hash: abc123".to_utf8_buffer()
	body.append(0)
	w.write_u16(0x008E)
	w.write_u16(4 + body.size())
	w.write_bytes(body)
	mock.push_server_bytes(w.to_bytes())
	_assert_eq(lines.size(), 0, "Version line does not reach the chat box")


func _test_npc_look_family() -> void:
	_assert_eq(GameWorld.look_family(117), "npc", "4_F_KAFRA1 uses an npc sheet")
	_assert_eq(GameWorld.look_family(10205), "npc", "Range 3 NPC class")
	_assert_eq(GameWorld.look_family(45), "warp", "Warp portal")
	_assert_eq(GameWorld.look_family(139), "hidden", "Hidden warp")
	_assert_eq(GameWorld.look_family(32767), "hidden", "Invisible NPC")
	_assert_eq(GameWorld.look_family(4008), "player", "Lord Knight look")
	_assert_eq(GameWorld.look_family(7), "player", "Knight look")
	_assert_eq(GameWorld.look_family(1002), "mob", "Poring look")
	_assert_eq(GameWorld.look_family(20510), "mob", "Newer monster class")


func _test_character_select() -> void:
	var mock := MockTransport.new()
	var session := _in_game_session(mock)
	var refused := []
	session.character_select_refused.connect(func(m): refused.append(m))
	mock.sent_packets.clear()
	session.request_character_select()
	_assert(mock.sent_packets.size() == 1 and (mock.sent_packets[0] as PackedByteArray).decode_u16(0) == 0x00B2
		and (mock.sent_packets[0] as PackedByteArray)[2] == 1, "Character select sends CZ_RESTART type 1")
	var no := PackedByteArray([0xB3, 0x00, 0x00])
	mock.push_server_bytes(no)
	_assert_eq(refused.size(), 1, "Refused restart is reported")
	_assert_eq(session.state, GameSession.State.IN_GAME, "Still in game after a refusal")
	var lists := []
	session.character_list_received.connect(func(chars): lists.append(chars.size()))
	mock.sent_packets.clear()
	session.request_character_select()
	mock.push_server_bytes(PackedByteArray([0xB3, 0x00, 0x01]))
	_assert_eq(mock.last_port, 6121, "Accepted restart reconnects to the char server")
	_assert(mock.sent_packets.size() >= 2 and (mock.sent_packets[-1] as PackedByteArray).decode_u16(0) == 0x0065,
		"Char server gets CH_ENTER again")
	_assert(session.units.is_empty() and session.current_map == "", "Game state cleared for character select")
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var again := PackedByteArray()
	again.append_array(aid_echo.to_bytes())
	again.append_array(_build_hc_accept_enter_006b(session.profile, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat"))
	mock.push_server_bytes(again)
	_assert_eq(session.state, GameSession.State.CHAR_LIST_READY, "Back at the character list")
	_assert_eq(lists, [1], "Character list shown (not auto-selected like a reconnect)")


static func _fixture_sheet(color: Color) -> Dictionary:
	var img := Image.create(4, 2, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var png := img.save_png_to_buffer()
	var meta := {"format": "rops-sprite-1", "cell": [2, 2], "origin": [1, 2], "columns": 2,
		"pixels_per_cell": 35, "actions": {"idle": {"delay_ms": 100, "dirs": [[0, 1], [1], [0], [1], [0], [1], [0], [1]]}}}
	return {"png": png, "json": JSON.stringify(meta).to_utf8_buffer()}


static func _sha(bytes: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()


static func _manifest_entry(stem: String, sheet: Dictionary, version: String) -> Dictionary:
	return {"type": "character_sprite", "version": version, "files": [
		{"path": "sprites/%s.png" % stem, "size": (sheet["png"] as PackedByteArray).size(), "sha256": _sha(sheet["png"])},
		{"path": "sprites/%s.json" % stem, "size": (sheet["json"] as PackedByteArray).size(), "sha256": _sha(sheet["json"])},
	]}


func _test_sprite_sheet_validation() -> void:
	var ok_meta := {"format": "rops-sprite-1", "cell": [2, 2], "origin": [1, 2], "columns": 2,
		"actions": {"idle": {"dirs": [[0, 1]]}}}
	_assert_eq(SpriteSheet.validate_meta(ok_meta, 4, 2), "", "Valid sheet metadata accepted")
	var bad_frame := ok_meta.duplicate(true)
	bad_frame["actions"] = {"idle": {"dirs": [[0, 7]]}}
	_assert(not SpriteSheet.validate_meta(bad_frame, 4, 2).is_empty(), "Frame index outside the image rejected")
	var bad_cell := ok_meta.duplicate(true)
	bad_cell["cell"] = [0, 2]
	_assert(not SpriteSheet.validate_meta(bad_cell, 4, 2).is_empty(), "Zero cell size rejected")
	_assert(not SpriteSheet.validate_meta({"format": "other"}, 4, 2).is_empty(), "Wrong format rejected")
	var clean := SpriteSheet._sanitized_actions({"idle": {"dirs": [[0, 9, -1, "x", 1.0]], "delay_ms": 90}}, 2, "test")
	_assert_eq(clean["idle"]["dirs"][0], [0, 1], "Out-of-range and non-numeric frames dropped at load")
	_assert_eq(SpriteSheet.player_stem(7, 1, 3), "job7_m_hair3", "Player stem")
	_assert_eq(SpriteSheet.player_wanted_stems(7, 0, 3), ["job7_f_hair3", "job0_f_hair3"], "Wanted stems: exact, then Novice")
	_assert_eq(SpriteSheet.player_stem(0, 1, 2, 5), "job0_m_hair2_c5", "Hair colour adds _c<colour>")
	_assert_eq(SpriteSheet.player_wanted_stems(7, 1, 2, 5),
		["job7_m_hair2_c5", "job7_m_hair2", "job0_m_hair2_c5", "job0_m_hair2"], "Wanted stems with a hair colour")
	_assert(SpriteSheet.load_stem("job9990_m_hair1") == null, "Unknown sheet is a miss")
	_assert(SpriteSheet._missing.has("job9990_m_hair1"), "Miss remembered for a while")
	SpriteSheet.invalidate("job9990_m_hair1")
	_assert(not SpriteSheet._missing.has("job9990_m_hair1"), "invalidate forgets the miss (never permanent)")


func _test_asset_cache() -> void:
	var stem := "job9991_m_hair1"
	var other := "job9992_f_hair2"
	var red := _fixture_sheet(Color.RED)
	var blue := _fixture_sheet(Color.BLUE)
	var client := FakeResourceClient.new()
	var cache := AssetCache.new()
	cache.client = client
	cache.setup_storage()
	cache.forget(stem)
	cache.forget(other)
	var prev_instance := AssetCache.instance
	AssetCache.instance = cache
	var ready_stems: Array = []
	var failed_stems: Array = []
	cache.sprite_ready.connect(func(s): ready_stems.append(s))
	cache.sprite_failed.connect(func(s, _r): failed_stems.append(s))

	var manifest := {"schema_version": 1, "resources": {"sprites/" + stem: _manifest_entry(stem, red, "v1")}}
	client.files["sprites/manifest.json"] = JSON.stringify(manifest).to_utf8_buffer()
	client.files["sprites/%s.png" % stem] = red["png"]
	client.files["sprites/%s.json" % stem] = red["json"]

	# miss -> manifest -> download -> verify -> publish
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.PENDING, "Cache miss waits for the manifest")
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.PENDING, "Second request while pending")
	client.flush()
	_assert_eq(int(client.fetch_count.get("sprites/manifest.json", 0)), 1, "Manifest fetched once")
	client.flush()
	_assert_eq(int(client.fetch_count.get("sprites/%s.png" % stem, 0)), 1, "PNG downloaded exactly once (deduplicated)")
	_assert(ready_stems.has(stem), "sprite_ready after a verified download")
	_assert(cache.has_local(stem), "Sheet pair published to user://sprites")
	var sheet := SpriteSheet.load_stem(stem)
	_assert(sheet != null and sheet.cell == Vector2i(2, 2), "Downloaded sheet loads with runtime PNG decoding")
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.READY, "Cache hit after download")

	# not on the server
	_assert_eq(cache.request_sprite(other), AssetCache.Status.MISSING, "Sheet not in the manifest is missing")

	# a corrupt update is rejected and the old copy survives
	manifest["resources"]["sprites/" + stem] = _manifest_entry(stem, blue, "v2")
	client.files["sprites/%s.png" % stem] = red["png"] # wrong bytes for v2's checksum
	client.files["sprites/%s.json" % stem] = blue["json"]
	cache._manifest = manifest["resources"]
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.PENDING, "Newer version triggers an update")
	client.flush()
	_assert(failed_stems.has(stem), "Checksum mismatch rejected")
	_assert(cache.has_local(stem), "Previous valid copy kept after a failed update")
	_assert_eq(str(cache._index[stem]["version"]), "v1", "Index still points at the old version")
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.READY, "Failed update retried later, old copy used meanwhile")

	# the retry window passes and a good update replaces the sheet
	cache._failed.erase(stem)
	client.files["sprites/%s.png" % stem] = blue["png"]
	ready_stems.clear()
	cache.request_sprite(stem)
	client.flush()
	_assert(ready_stems.has(stem), "Valid update published")
	_assert_eq(str(cache._index[stem]["version"]), "v2", "Index updated to the new version")

	# interrupted download: only one file arrives
	var half := "job9993_m_hair1"
	manifest["resources"]["sprites/" + half] = _manifest_entry(half, red, "v1")
	cache._manifest = manifest["resources"]
	client.files["sprites/%s.png" % half] = red["png"]
	cache.request_sprite(half)
	client.flush()
	_assert(failed_stems.has(half), "Incomplete pair rejected")
	_assert(not cache.has_local(half), "Incomplete pair not published")

	# offline: downloads off, cached sheet still served
	client.enabled = false
	_assert_eq(cache.request_sprite(stem), AssetCache.Status.READY, "Cached sheet available offline")
	_assert_eq(cache.request_sprite(half), AssetCache.Status.MISSING, "Uncached sheet missing offline")
	client.enabled = true

	# a stale download does not replace a newer preview selection
	var preview := SpritePreview.new()
	preview.set_look(9991, 1, 1)
	preview.set_look(9992, 0, 2)
	preview._on_sprite_ready(stem)
	_assert_eq(preview._look, Vector4i(9992, 0, 2, 0), "Late download for an old look ignored")
	_assert(preview._sheet == null or preview._sheet.stem != stem, "Old look's sheet not shown for the new look")
	preview.free()

	cache.forget(stem)
	cache.forget(half)
	AssetCache.instance = prev_instance
	cache.free()


func _test_asset_cache_preload() -> void:
	var good := "job9994_m_hair1"
	var bad := "job9995_m_hair1"
	var red := _fixture_sheet(Color.RED)
	var client := FakeResourceClient.new()
	var cache := AssetCache.new()
	cache.client = client
	cache.setup_storage()
	cache.forget(good)
	cache.forget(bad)
	var manifest := {"schema_version": 1, "resources": {
		"sprites/" + good: _manifest_entry(good, red, "v1"),
		"sprites/" + bad: _manifest_entry(bad, red, "v1")}}
	client.files["sprites/manifest.json"] = JSON.stringify(manifest).to_utf8_buffer()
	for st in [good, bad]:
		client.files["sprites/%s.png" % st] = red["png"]
		client.files["sprites/%s.json" % st] = red["json"]
	client.files["sprites/%s.png" % bad] = PackedByteArray([1, 2, 3]) # corrupt
	var progress: Array = []
	cache.preload_progress.connect(func(db, tb, df, tf): progress.append([db, tb, df, tf]))

	cache.preload_all()
	_assert(cache.preload_running, "Preload waits for the manifest")
	client.flush()
	_assert(not cache.preload_running, "Preload finished")
	_assert_eq(cache.preload_failed_count, 1, "Preload counts the corrupt sheet as failed")
	_assert(cache.has_local(good) and not cache.has_local(bad), "Preload kept the good sheet only")
	_assert(progress.size() >= 2, "Preload reported progress")
	if not progress.is_empty():
		var last: Array = progress[progress.size() - 1]
		_assert_eq([last[0] == last[1], last[2], last[3]], [true, 2, 2], "Preload progress reaches 100%")

	# Second run (next launch): only the missing sheet is fetched again.
	client.files["sprites/%s.png" % bad] = red["png"]
	cache.preload_all()
	client.flush()
	_assert_eq(cache.preload_failed_count, 0, "Second preload succeeds")
	_assert_eq(int(client.fetch_count.get("sprites/%s.png" % good, 0)), 1, "Current sheet not downloaded twice")
	_assert(cache.has_local(bad), "Previously failed sheet downloaded on the next run")

	cache.forget(good)
	cache.forget(bad)
	cache.free()


const MAP_FIXTURE := "res://tests/fixtures/mapbuild"


func _test_map_data() -> void:
	var md := MapData.load_file(MAP_FIXTURE + "/maps/test/walk.bin", "test")
	_assert(md != null, "walk.bin from the map builder loads")
	if md == null:
		return
	_assert_eq(Vector2i(md.width, md.height), Vector2i(4, 4), "Map size from walk.bin")
	_assert(md.walkable(Vector2i(0, 0)), "Plain cell is walkable")
	_assert(not md.walkable(Vector2i(3, 3)), "GAT type 1 is blocked")
	_assert(md.walkable(Vector2i(0, 3)), "GAT type 3 (water) is walkable")
	_assert(not md.walkable(Vector2i(4, 0)) and not md.walkable(Vector2i(-1, 0)), "Outside the map is blocked")
	_assert(absf(md.height_at_cell(Vector2i(2, 1)) - 2.0) < 0.001, "Raised cell is 2 cells up (+Y)")
	_assert(absf(md.height_at_cell(Vector2i(0, 0))) < 0.001, "Flat cell is at 0")
	var centre := md.cell_to_world(Vector2i(2, 1))
	_assert(centre.is_equal_approx(Vector3(2.5, 2.0, -1.5)), "Cell centre matches GridCoords on the terrain")
	_assert(absf(md.height_at_world(centre.x, centre.z) - 2.0) < 0.001, "Height at a world point")
	var hit = md.raycast(Vector3(2.5, 20.0, -1.5), Vector3.DOWN)
	_assert(hit != null and absf((hit as Vector3).y - 2.0) < 0.05, "Tap ray meets the raised cell on top")
	var path := md.find_path(Vector2i(2, 3), Vector2i(3, 2))
	_assert_eq(path, [Vector2i(2, 3), Vector2i(2, 2), Vector2i(3, 2)] as Array[Vector2i],
		"No diagonal past a blocked corner (rAthena rule)")
	_assert_eq(md.find_path(Vector2i(0, 0), Vector2i(3, 3)).size(), 0, "No path into a blocked cell")
	_assert_eq(md.find_path(Vector2i(0, 0), Vector2i(2, 2)).size(), 3, "Diagonal path across open cells")
	_assert_eq(GridCoords.chebyshev_distance(md.nearest_walkable(Vector2i(3, 3)), Vector2i(3, 3)), 1,
		"Nearest walkable cell next to a wall")
	_assert(MapData.from_bytes(PackedByteArray([1, 2, 3])) == null, "Broken walk.bin is refused")


func _test_map_cache() -> void:
	var client := FakeResourceClient.new()
	var rels := ["maps/manifest.json", "models/manifest.json"]
	var maps_manifest = JSON.parse_string(FileAccess.get_file_as_string(MAP_FIXTURE + "/maps/manifest.json"))
	var models_manifest = JSON.parse_string(FileAccess.get_file_as_string(MAP_FIXTURE + "/models/manifest.json"))
	var entry: Dictionary = maps_manifest["resources"]["maps/test"]
	var model_rel := ""
	for f in entry["files"]:
		rels.append(str(f["path"]))
	for req in entry["requires"]:
		for f in models_manifest["resources"][req]["files"]:
			rels.append(str(f["path"]))
			model_rel = str(f["path"])
	for rel in rels:
		client.files[rel] = FileAccess.get_file_as_bytes(MAP_FIXTURE + "/" + rel)
	_remove_tree("user://maps/test")
	if FileAccess.file_exists("user://" + model_rel):
		DirAccess.remove_absolute("user://" + model_rel)

	var cache := MapCache.new()
	cache.client = client
	cache.setup_storage()
	var events: Array = []
	cache.map_ready.connect(func(n): events.append(["ready", n]))
	cache.map_failed.connect(func(n, r): events.append(["failed", n, r]))
	var progress: Array = []
	cache.map_progress.connect(func(_n, d, t, _s): progress.append([d, t]))
	cache.request_map("test")
	client.flush()
	_assert_eq(events, [["ready", "test"]], "Map downloaded and verified")
	_assert(cache.is_installed("test"), "Map marked installed")
	_assert(FileAccess.file_exists("user://maps/test/terrain.glb") and FileAccess.file_exists("user://" + model_rel),
		"Map files and shared model in user://")
	var last: Array = progress[progress.size() - 1] if not progress.is_empty() else [0, -1]
	_assert(last[1] > 0 and last[0] == last[1], "Byte progress reaches the total")

	var fetched_before: int = client.fetch_count.get("maps/test/terrain.glb", 0)
	events.clear()
	cache.request_map("test")
	client.flush()
	_assert_eq(events, [["ready", "test"]], "Cached map reused")
	_assert_eq(int(client.fetch_count.get("maps/test/terrain.glb", 0)), fetched_before, "Cached map not downloaded again")

	events.clear()
	cache.request_map("nowhere")
	client.flush()
	_assert(events.size() == 1 and events[0][0] == "failed", "Unknown map fails clearly")

	# offline: the server is off, the installed copy still opens
	client.enabled = false
	events.clear()
	cache.request_map("test")
	_assert_eq(events, [["ready", "test"]], "Installed map opens offline")
	client.enabled = true

	# a corrupt download fails and keeps the good copy
	_remove_tree("user://maps/test")
	client.files["maps/test/walk.bin"] = PackedByteArray([0, 1, 2])
	cache._verified.clear()
	events.clear()
	cache.request_map("test")
	client.flush()
	_assert(events.size() == 1 and events[0][0] == "failed", "Corrupt map file rejected")
	_assert(not cache.is_installed("test"), "Map with a bad file is not installed")
	_remove_tree("user://maps/test")
	if FileAccess.file_exists("user://" + model_rel):
		DirAccess.remove_absolute("user://" + model_rel)
	cache.free()


static func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for f in dir.get_files():
		dir.remove(f)
	DirAccess.remove_absolute(path)


func _test_map_loader() -> void:
	var loader := MapLoader.new()
	root.add_child(loader)
	var ok: bool = await loader.build("test", MAP_FIXTURE + "/maps/test", MAP_FIXTURE + "/models")
	_assert(ok, "MapLoader builds the generated map")
	if ok:
		_assert(MapData.current != null and MapData.current.map_name == "test", "MapData.current is the loaded map")
		var terrain := loader.get_node_or_null("Terrain")
		_assert(terrain != null and not terrain.find_children("*", "MeshInstance3D", true, false).is_empty(),
			"Terrain GLB loaded at run time")
		var objects := loader.get_node_or_null("Objects")
		_assert(objects != null and objects.get_child_count() == 2, "Both object instances placed")
		if objects != null and objects.get_child_count() == 2:
			var o2 := (objects.get_child(1) as Node3D).position
			_assert(o2.is_equal_approx(Vector3(2.4, 0.0, -2.4)), "Object placed at its RSW position (map centre + offset)")
			var meshes := objects.get_child(0).find_children("*", "MeshInstance3D", true, false)
			_assert(not meshes.is_empty(), "Model GLB has its mesh")
		_assert(loader.environment != null, "Map environment built")
		var actor := SpriteActor.new()
		root.add_child(actor)
		actor.snap_to_cell(Vector2i(2, 1))
		_assert(absf(actor.global_position.y - 2.0) < 0.001, "A unit stands on the terrain height")
		actor.walk_from_to(Vector2i(2, 1), Vector2i(0, 0), 100)
		_assert(not actor._path_points.is_empty(), "A walk follows the map path")
		actor.queue_free()
	loader.clear()
	_assert(MapData.current == null, "Leaving the map clears MapData.current")
	loader.queue_free()


## The joystick path end to end: a stick vector reaches GameWorld, which sends CZ_REQUEST_MOVE.
func _test_joystick_moves_player() -> void:
	var prof := ProtocolProfile.create_rathena_20211103_pinned()
	var mock := MockTransport.new()
	var session := GameSession.new(prof, mock)
	session.auto_select_single_server = false
	session.begin_login("127.0.0.1", 6900, "fixture_user", "fixture_secret")
	mock.push_server_bytes(_build_ac_accept_login_0ac4(2000002, 333, 444, 0, "127.0.0.1", 6121, "PinnedRO"))
	session.connect_to_char_server(0)
	var aid_echo := ByteWriter.new()
	aid_echo.write_u32(2000002)
	var combined := PackedByteArray()
	combined.append_array(aid_echo.to_bytes())
	combined.append_array(_build_hc_accept_enter_006b(prof, 150002, "PinnedNovice", 0, 12, 8, 250, 250, 90, 90, 3, "prontera.gat"))
	mock.push_server_bytes(combined)
	session.select_character(0)
	mock.push_server_bytes(_build_hc_notify_zonesvr_0ac5(150002, "prontera.gat", "127.0.0.1", 5121))

	var world: GameWorld = load("res://scenes/world/game_world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.bind_session(session)
	mock.push_server_bytes(_build_zc_accept_enter_02eb(156, 191, 4))
	_assert_eq(session.state, GameSession.State.IN_GAME, "Joystick test session in game")

	var before := mock.sent_packets.size()
	world.step_move_from_joystick(Vector2(0.0, -0.8)) # stick pushed up
	_assert_eq(mock.sent_packets.size(), before + 1, "Joystick step sends one packet")
	if mock.sent_packets.size() == before + 1:
		var pkt: PackedByteArray = mock.sent_packets[before]
		_assert_eq(pkt[0] | (pkt[1] << 8), 0x035F, "Joystick step is CZ_REQUEST_MOVE")
		var target := GridCoords.decode_pos_dir(pkt, 2)
		_assert(int(target["y"]) > 191, "Stick up walks north (away from the default camera)")
		_assert(absi(int(target["x"]) - 156) <= 1 and absi(int(target["y"]) - 191) == 1,
			"Joystick walks one cell at a time")
	# Held stick: no second step until the server confirms the first.
	world.step_move_from_joystick(Vector2(0.0, -0.8))
	_assert_eq(mock.sent_packets.size(), before + 1, "No new joystick step before the last one is confirmed")
	world.queue_free()
