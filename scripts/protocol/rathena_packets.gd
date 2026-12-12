class_name RAthenaPackets
extends RefCounted
## Pure rAthena packet encoders and decoders parameterized by ProtocolProfile.
## Keep all packet layouts here; never place packet framing in scenes or UI scripts.

## Standard rAthena SP parameter IDs (ZC_PAR_CHANGE)
const SP_SPEED := 0
const SP_BASEEXP := 1
const SP_JOBEXP := 2
const SP_HP := 5
const SP_MAXHP := 6
const SP_SP := 7
const SP_MAXSP := 8
const SP_STATUSPOINT := 9
const SP_BASELEVEL := 11
const SP_SKILLPOINT := 12
const SP_STR := 13
const SP_AGI := 14
const SP_VIT := 15
const SP_INT := 16
const SP_DEX := 17
const SP_LUK := 18
const SP_ZENY := 20
const SP_NEXTBASEEXP := 22
const SP_NEXTJOBEXP := 23
const SP_JOBLEVEL := 55


static func encode_ca_login(profile: ProtocolProfile, username: String, password: String) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CA_LOGIN"))
	w.write_u32(profile.client_version_field)
	w.write_fixed_string(username, 24)
	w.write_fixed_string(password, 24)
	w.write_u8(profile.client_type)
	return w.to_bytes()


static func decode_ac_accept_login(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var _pkt_len := r.read_u16()
	var login_id1 := r.read_u32()
	var account_id := r.read_u32()
	var login_id2 := r.read_u32()
	var last_ip := r.read_u32()
	var last_login := r.read_fixed_string(26)
	var sex := r.read_u8()

	var opcode := pkt[0] | (pkt[1] << 8)
	var is_modern := (opcode == 0x0AC4) or (opcode != 0x0069 and profile.ac_accept_login_is_modern)
	if is_modern:
		r.skip(17) # web_auth_token

	var entry_size := 160 if is_modern else 32
	var servers: Array[Dictionary] = []
	while r.remaining() >= entry_size:
		var ip_u32 := r.read_u32()
		var port := r.read_u16()
		var srv_name := r.read_fixed_string(20)
		var users := r.read_u16()
		var state := r.read_u16()
		var property := r.read_u16()
		if is_modern:
			r.skip(128) # unknown / reserved
		servers.append({
			"ip": ByteReader.ipv4_u32_to_string(ip_u32),
			"port": port,
			"name": srv_name,
			"users": users,
			"state": state,
			"property": property,
		})

	return {
		"ok": not r.has_error(),
		"account_id": account_id,
		"login_id1": login_id1,
		"login_id2": login_id2,
		"last_ip": ByteReader.ipv4_u32_to_string(last_ip),
		"last_login": last_login,
		"sex": sex,
		"servers": servers,
	}


static func decode_ac_refuse_login(pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var error_code := r.read_u32() if opcode == 0x083E else r.read_u8()
	var block_date := r.read_fixed_string(20)
	return {
		"ok": not r.has_error(),
		"error_code": error_code,
		"block_date": block_date,
		"message": _describe_login_error(error_code, block_date),
	}


static func encode_ch_enter(profile: ProtocolProfile, account_id: int, login_id1: int, login_id2: int, sex: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CH_ENTER"))
	w.write_u32(account_id)
	w.write_u32(login_id1)
	w.write_u32(login_id2)
	w.write_u16(profile.client_type)
	w.write_u8(sex)
	return w.to_bytes()


static func decode_hc_accept_enter(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var _pkt_len := r.read_u16()

	# 0x006B includes header metadata before CHARACTER_INFO[]; 0x099D sends list directly.
	var max_slots := 9
	var available_slots := 9
	if opcode == 0x006B:
		var header_extra := maxi(profile.hc_accept_enter_header_bytes - 4, 0)
		if header_extra >= 3 and r.remaining() >= header_extra:
			max_slots = r.read_u8()
			available_slots = r.read_u8()
			r.skip(header_extra - 2)
		elif header_extra > 0:
			r.skip(header_extra)

	var stride := profile.char_info_stride
	var chars: Array[Dictionary] = []
	while r.remaining() >= stride:
		chars.append(decode_character_info(profile, r, stride))

	return {
		"ok": not r.has_error(),
		"max_slots": max_slots,
		"available_slots": available_slots,
		"characters": chars,
	}


## Decodes one CHARACTER_INFO record (stride bytes) at the reader position.
static func decode_character_info(profile: ProtocolProfile, r: ByteReader, stride: int) -> Dictionary:
	var start_pos := r.position()
	var char_id := r.read_u32()
	var base_exp := r.read_u64() if stride >= 147 else r.read_u32()
	var zeny := r.read_u32()
	var job_exp := r.read_u64() if stride >= 147 else r.read_u32()
	var job_level := r.read_u32()
	r.skip(8) # opt1, opt2
	var option := r.read_u32()
	var karma := r.read_u32()
	var manner := r.read_u32()
	var status_point := r.read_u16()
	var hp := r.read_u64() if profile.char_info_64bit_hpsp else (r.read_u32() if stride >= 155 else r.read_u16())
	var max_hp := r.read_u64() if profile.char_info_64bit_hpsp else (r.read_u32() if stride >= 155 else r.read_u16())
	var sp := r.read_u64() if profile.char_info_64bit_hpsp else r.read_u16()
	var max_sp := r.read_u64() if profile.char_info_64bit_hpsp else r.read_u16()
	var speed := r.read_u16()
	var job := r.read_u16()
	var head := r.read_u16()
	var body := r.read_u16() if stride >= 155 else 0
	var weapon := r.read_u16()
	var base_level := r.read_u16()
	var sp_point := r.read_u16()
	var accessory := r.read_u16()
	var shield := r.read_u16()
	var accessory2 := r.read_u16()
	var accessory3 := r.read_u16()
	var headpalette := r.read_u16()
	var bodypalette := r.read_u16()
	var char_name := r.read_fixed_string(24)
	var str_stat := r.read_u8()
	var agi_stat := r.read_u8()
	var vit_stat := r.read_u8()
	var int_stat := r.read_u8()
	var dex_stat := r.read_u8()
	var luk_stat := r.read_u8()
	# CHARACTER_INFO (PACKETVER >= 20081217): uint8 CharNum, uint8 hairColor,
	# int16 bIsChangedCharName, then mapName[16]. Reading only one byte here
	# shifted mapName by 2 bytes and left it empty.
	var slot := r.read_u8()
	var hair_color := r.read_u8()
	var rename_flag := r.read_u16()
	var map_name := ""
	if stride - (r.position() - start_pos) >= 16:
		map_name = r.read_fixed_string(16)
	# DelRevDate, robePalette, chr_slot_changeCnt, chr_name_changeCnt (4 x int32), then the
	# character's own sex (PACKETVER >= 20141016). -1 when the packet is too short to hold it.
	var char_sex := -1
	if stride - (r.position() - start_pos) >= 17:
		r.skip(16)
		char_sex = r.read_u8()
	var consumed := r.position() - start_pos
	if consumed < stride:
		r.skip(stride - consumed)

	return {
		"char_id": char_id,
		"base_exp": base_exp,
		"zeny": zeny,
		"job_exp": job_exp,
		"job_level": job_level,
		"option": option,
		"karma": karma,
		"manner": manner,
		"status_point": status_point,
		"hp": hp,
		"max_hp": max_hp,
		"sp": sp,
		"max_sp": max_sp,
		"speed": speed,
		"job": job,
		"head": head,
		"body": body,
		"weapon": weapon,
		"base_level": base_level,
		"sp_point": sp_point,
		"accessory": accessory,
		"shield": shield,
		"accessory2": accessory2,
		"accessory3": accessory3,
		"headpalette": headpalette,
		"bodypalette": bodypalette,
		"name": char_name,
		"stats": {"str": str_stat, "agi": agi_stat, "vit": vit_stat, "int": int_stat, "dex": dex_stat, "luk": luk_stat},
		"slot": slot,
		"hair_color": hair_color,
		"sex": char_sex,
		"rename_flag": rename_flag,
		"map_name": map_name,
	}


## HC_ACCEPT_MAKECHAR (0x0B6F / 0x006D): opcode + one CHARACTER_INFO.
static func decode_hc_accept_makechar(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var stride := profile.char_info_stride
	if r.remaining() < stride:
		return {"ok": false, "character": {}}
	var ch := decode_character_info(profile, r, stride)
	return {"ok": not r.has_error(), "character": ch}


## HC_REFUSE_MAKECHAR (0x006E). Codes from char_clif.cpp chclif_createnewchar_refuse.
static func decode_hc_refuse_makechar(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var code := r.read_u8()
	var msg := "Character creation denied."
	match code:
		0x00: msg = "That character name is already taken."
		0x01: msg = "Character creation refused: age restriction."
		0x02: msg = "Symbols are not allowed in character names."
		0x03: msg = "This character slot is not available."
	return {"ok": not r.has_error(), "error_code": code, "message": msg}


## CH_MAKE_CHAR 0x0A39 (PACKETVER >= 20151001), 36 bytes:
## name[24], slot u8, hair_color u16, hair_style u16, job u32, sex u8 (0 = female, 1 = male).
static func encode_ch_make_char(profile: ProtocolProfile, char_name: String, slot: int, hair_color: int, hair_style: int, sex: int, job: int = 0) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CH_MAKE_CHAR"))
	w.write_fixed_string(char_name, 24)
	w.write_u8(slot)
	w.write_u16(hair_color)
	w.write_u16(hair_style)
	w.write_u32(job)
	w.write_u8(sex)
	return w.to_bytes()


static func decode_hc_refuse_enter(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var err_code := r.read_u8()
	return {"ok": not r.has_error(), "error_code": err_code}


static func encode_ch_select_char(profile: ProtocolProfile, slot: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CH_SELECT_CHAR"))
	w.write_u8(slot)
	return w.to_bytes()


static func decode_hc_notify_zonesvr(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var char_id := r.read_u32()
	var map_name := r.read_fixed_string(16)
	var ip_u32 := r.read_u32()
	var port := r.read_u16()
	var domain := ""
	if opcode == 0x0AC5 or (opcode != 0x0071 and profile.hc_notify_zonesvr_is_modern and r.remaining() >= 128):
		domain = r.read_fixed_string(128)
	return {
		"ok": not r.has_error(),
		"char_id": char_id,
		"map_name": map_name,
		"ip": ByteReader.ipv4_u32_to_string(ip_u32),
		"port": port,
		"domain": domain,
	}


static func encode_cz_enter(profile: ProtocolProfile, account_id: int, char_id: int, login_id1: int, client_tick: int, sex: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_ENTER"))
	w.write_u32(account_id)
	w.write_u32(char_id)
	w.write_u32(login_id1)
	w.write_u32(client_tick)
	if profile.cz_enter_length >= 23:
		w.write_u32(0) # client_tick upper / reserved padding at offsets 18..21
	w.write_u8(sex)
	return w.to_bytes()


static func decode_zc_aid(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var account_id := r.read_u32()
	return {"ok": not r.has_error(), "account_id": account_id}


static func decode_zc_accept_enter(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var start_time := r.read_u32()
	var pos_bytes := r.read_bytes(3)
	var pos := GridCoords.decode_pos_dir(pos_bytes, 0)
	# xSize/ySize are the character's size (rAthena always sends 5, "ignored"), not the map size.
	var x_size := r.read_u8()
	var y_size := r.read_u8()
	var font := 0
	var sex := 0
	if opcode != 0x0073 and (profile.zc_accept_enter_has_font or r.remaining() >= 2):
		font = r.read_u16()
	if opcode == 0x0A18 or (opcode != 0x02EB and profile.zc_accept_enter_has_sex and r.remaining() >= 1):
		sex = r.read_u8()
	return {
		"ok": not r.has_error() and pos.get("ok", false),
		"start_time": start_time,
		"x": pos.get("x", 0),
		"y": pos.get("y", 0),
		"dir": pos.get("dir", 0),
		"x_size": x_size,
		"y_size": y_size,
		"font": font,
		"sex": sex,
	}


static func encode_cz_notify_actorinit(profile: ProtocolProfile) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_NOTIFY_ACTORINIT"))
	return w.to_bytes()


## Char server keep-alive, every 12 s while on the character screens (rAthena PACKET_PING:
## 0x0187 <account id>.L). Without it the char server drops the client after stall_time (60 s).
static func encode_ch_ping(account_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0187)
	w.write_u32(account_id)
	return w.to_bytes()


## Login server keep-alive while the server list is open (rAthena PACKET_CA_CONNECT_INFO_CHANGED:
## 0x0200 <user id>.24B).
static func encode_ca_connect_info_changed(username: String) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(0x0200)
	w.write_fixed_string(username, 24)
	return w.to_bytes()


static func encode_cz_request_time(profile: ProtocolProfile, client_tick: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQUEST_TIME"))
	w.write_u32(client_tick)
	return w.to_bytes()


static func encode_cz_request_move(profile: ProtocolProfile, gx: int, gy: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQUEST_MOVE"))
	w.write_bytes(GridCoords.encode_pos_dir(gx, gy, 0))
	return w.to_bytes()


static func decode_zc_notify_playermove(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var move_start_time := r.read_u32()
	var move_bytes := r.read_bytes(6)
	var mv := GridCoords.decode_move_data(move_bytes, 0)
	return {
		"ok": not r.has_error() and mv.get("ok", false),
		"move_start_time": move_start_time,
		"src_x": mv.get("x0", 0),
		"src_y": mv.get("y0", 0),
		"dst_x": mv.get("x1", 0),
		"dst_y": mv.get("y1", 0),
		"sx0": mv.get("sx0", 0),
		"sy0": mv.get("sy0", 0),
	}


static func decode_zc_stopmove(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var account_id := r.read_u32()
	var x := r.read_u16()
	var y := r.read_u16()
	return {"ok": not r.has_error(), "account_id": account_id, "x": x, "y": y}


## Unit object types (clif_bl_type in rAthena clif.cpp).
const UNIT_PC := 0x0
const UNIT_NPC_PC_LOOK := 0x1
const UNIT_ITEM := 0x2
const UNIT_SKILL := 0x3
const UNIT_MOB := 0x5
const UNIT_NPC := 0x6
const UNIT_PET := 0x7
const UNIT_HOMUN := 0x8
const UNIT_MERC := 0x9
const UNIT_ELEMENTAL := 0xA
const UNIT_NPC_MOB_LOOK := 0xC

## Decodes ZC_NOTIFY_STANDENTRY (0x09FF, kind "stand"), ZC_NOTIFY_NEWENTRY (0x09FE, "new")
## and ZC_NOTIFY_MOVEENTRY (0x09FD, "move"): rAthena packet_idle_unit, packet_spawn_unit and
## packet_unit_walking for PACKETVER >= 20150513. "id" is the block id (AID) that later
## ZC_NOTIFY_VANISH / ZC_STOPMOVE / ZC_NOTIFY_ACT packets use.
static func decode_zc_unit_entry(profile: ProtocolProfile, pkt: PackedByteArray, kind: String) -> Dictionary:
	var r := ByteReader.new(pkt, 4) # opcode + packet length
	var out := {"kind": kind}
	out["object_type"] = r.read_u8()
	out["id"] = r.read_u32()
	out["gid"] = r.read_u32()
	out["speed"] = r.read_i16()
	out["body_state"] = r.read_i16()
	out["health_state"] = r.read_i16()
	out["effect_state"] = r.read_i32()
	out["job"] = r.read_i16()
	out["head"] = r.read_u16()
	out["weapon"] = r.read_u32()
	if profile.unit_entry_has_shield:
		out["shield"] = r.read_u32()
	out["accessory"] = r.read_u16()
	if kind == "move":
		out["move_start_time"] = r.read_u32()
	out["accessory2"] = r.read_u16()
	out["accessory3"] = r.read_u16()
	out["head_palette"] = r.read_i16()
	out["body_palette"] = r.read_i16()
	out["head_dir"] = r.read_i16()
	out["robe"] = r.read_u16()
	out["guild_id"] = r.read_u32()
	r.skip(2 + 2 + 4 + 1) # GEmblemVer, honor, virtue, isPKModeON
	out["sex"] = r.read_u8()
	if kind == "move":
		var mv := GridCoords.decode_move_data(r.read_bytes(6), 0)
		out["x"] = int(mv.get("x0", 0))
		out["y"] = int(mv.get("y0", 0))
		out["dst_x"] = int(mv.get("x1", 0))
		out["dst_y"] = int(mv.get("y1", 0))
		out["dir"] = 0
	else:
		var pd := GridCoords.decode_pos_dir(r.read_bytes(3), 0)
		out["x"] = int(pd.get("x", 0))
		out["y"] = int(pd.get("y", 0))
		out["dir"] = int(pd.get("dir", 0))
	r.skip(2) # xSize, ySize
	if kind == "stand":
		out["state"] = r.read_u8()
	out["level"] = r.read_i16()
	r.skip(2) # font
	out["max_hp"] = r.read_i32()
	out["hp"] = r.read_i32()
	out["is_boss"] = r.read_u8()
	out["body"] = r.read_u16()
	out["name"] = r.read_fixed_string(24)
	out["ok"] = not r.has_error()
	return out


## ZC_NOTIFY_VANISH: type 0 = out of sight, 1 = died, 2 = logged out, 3 = teleported.
static func decode_zc_notify_vanish(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var id := r.read_u32()
	var vanish_type := r.read_u8()
	return {"ok": not r.has_error(), "id": id, "type": vanish_type}


## ZC_NOTIFY_ACT (0x08C8): srcID, targetID, serverTick, srcSpeed, dmgSpeed, damage,
## isSPDamage, count, action, leftDamage. action: 0 hit, 1 pick up, 2 sit, 3 stand,
## 4 endure, 8 multi-hit, 9 multi-hit endure, 10 critical, 11 lucky dodge.
static func decode_zc_notify_act(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var out := {}
	out["src_id"] = r.read_u32()
	out["target_id"] = r.read_u32()
	out["server_tick"] = r.read_u32()
	out["src_speed"] = r.read_i32()
	out["dmg_speed"] = r.read_i32()
	out["damage"] = r.read_i32()
	out["is_sp_damage"] = r.read_u8()
	out["count"] = r.read_i16()
	out["action"] = r.read_u8()
	out["left_damage"] = r.read_i32()
	out["ok"] = not r.has_error()
	return out


static func decode_zc_npcack_mapmove(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var map_name := r.read_fixed_string(16)
	var x := r.read_u16()
	var y := r.read_u16()
	return {"ok": not r.has_error(), "map_name": map_name, "x": x, "y": y}


static func decode_zc_par_change(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var var_id := r.read_u16()
	var value := r.read_u32()
	return {"ok": not r.has_error(), "var_id": var_id, "value": value}


static func decode_zc_status(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var status_point := r.read_u16()
	var str_base := r.read_u8()
	var str_plus := r.read_u8()
	var agi_base := r.read_u8()
	var agi_plus := r.read_u8()
	var vit_base := r.read_u8()
	var vit_plus := r.read_u8()
	var int_base := r.read_u8()
	var int_plus := r.read_u8()
	var dex_base := r.read_u8()
	var dex_plus := r.read_u8()
	var luk_base := r.read_u8()
	var luk_plus := r.read_u8()
	return {
		"ok": not r.has_error(),
		"status_point": status_point,
		"str": str_base + str_plus,
		"agi": agi_base + agi_plus,
		"vit": vit_base + vit_plus,
		"int": int_base + int_plus,
		"dex": dex_base + dex_plus,
		"luk": luk_base + luk_plus,
		"str_base": str_base, "str_plus": str_plus,
		"agi_base": agi_base, "agi_plus": agi_plus,
		"vit_base": vit_base, "vit_plus": vit_plus,
		"int_base": int_base, "int_plus": int_plus,
		"dex_base": dex_base, "dex_plus": dex_plus,
		"luk_base": luk_base, "luk_plus": luk_plus,
	}


## Maps SP_STR..SP_LUK to the stat key used in GameSession.player_stats ("" if not a base stat).
static func stat_key_for_sp(sp_id: int) -> String:
	match sp_id:
		SP_STR: return "str"
		SP_AGI: return "agi"
		SP_VIT: return "vit"
		SP_INT: return "int"
		SP_DEX: return "dex"
		SP_LUK: return "luk"
	return ""


## 0x00BB <status id>.W <amount>.B (CZ_STATUS_CHANGE); rAthena clif_parse_StatusUp.
static func encode_cz_status_change(profile: ProtocolProfile, sp_id: int, amount: int = 1) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_STATUS_CHANGE"))
	w.write_u16(sp_id)
	w.write_u8(clampi(amount, 1, 255))
	return w.to_bytes()


## 0x00BC <status id>.W <result>.B <value>.B (ZC_STATUS_CHANGE_ACK).
static func decode_zc_status_change_ack(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var sp_id := r.read_u16()
	var ok := r.read_u8()
	var value := r.read_u8()
	return {"ok": not r.has_error(), "sp_id": sp_id, "success": ok == 1, "value": value}


## 0x0141 <status id>.L <base status>.L <plus status>.L (ZC_COUPLESTATUS).
static func decode_zc_couplestatus(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var sp_id := r.read_u32()
	var base := r.read_i32()
	var plus := r.read_i32()
	return {"ok": not r.has_error(), "sp_id": sp_id, "base": base, "plus": plus}


static func decode_zc_skillinfo_list(pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var _pkt_len := r.read_u16()
	var skills: Array[Dictionary] = []
	var is_v2_no_name := (opcode == 0x0B32)
	var entry_size := 15 if is_v2_no_name else 37
	while r.remaining() >= entry_size:
		var skill_id := r.read_u16()
		var inf := r.read_u32()
		var level := r.read_u16()
		var sp := r.read_u16()
		var skill_range := r.read_u16()
		var skill_name := "" if is_v2_no_name else r.read_fixed_string(24)
		var upgradable := r.read_u8() != 0
		var level2 := r.read_u16() if is_v2_no_name else 0
		skills.append({
			"skill_id": skill_id,
			"inf": inf,
			"level": level,
			"sp": sp,
			"range": skill_range,
			"name": skill_name,
			"upgradable": upgradable,
			"level2": level2,
		})
	return {"ok": not r.has_error(), "skills": skills}


static func decode_zc_skillinfo_update(pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var skill_id := r.read_u16()
	var has_inf := (opcode == 0x0B33 or opcode == 0x0B31 or opcode == 0x07E1)
	var inf := r.read_u32() if has_inf else 0
	var level := r.read_u16()
	var sp := r.read_u16()
	var skill_range := r.read_u16()
	if opcode == 0x0111:
		var _name := r.read_fixed_string(24)
	var upgradable := r.read_u8() != 0
	var level2 := r.read_u16() if (opcode == 0x0B33 or opcode == 0x0B31) and r.remaining() >= 2 else 0
	return {
		"ok": not r.has_error(),
		"skill_id": skill_id,
		"inf": inf,
		"has_inf": has_inf,
		"level": level,
		"sp": sp,
		"range": skill_range,
		"upgradable": upgradable,
		"level2": level2,
	}


static func encode_cz_upgrade_skilllevel(profile: ProtocolProfile, skill_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_UPGRADE_SKILLLEVEL"))
	w.write_u16(skill_id)
	return w.to_bytes()


static func encode_cz_use_skill(profile: ProtocolProfile, skill_id: int, skill_lv: int, target_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_USE_SKILL"))
	w.write_u16(skill_lv)
	w.write_u16(skill_id)
	w.write_u32(target_id)
	return w.to_bytes()


static func encode_cz_use_skill_toground(profile: ProtocolProfile, skill_id: int, skill_lv: int, gx: int, gy: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_USE_SKILL_TOGROUND"))
	w.write_u16(skill_lv)
	w.write_u16(skill_id)
	w.write_u16(gx)
	w.write_u16(gy)
	return w.to_bytes()


static func decode_zc_use_skill(profile: ProtocolProfile, pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var skill_id := r.read_u16()
	var skill_lv := r.read_u32() if (opcode == 0x09CB or (profile.zc_use_skill_32bit_level and pkt.size() >= 17)) else r.read_u16()
	var target_id := r.read_u32()
	var src_id := r.read_u32()
	var result := r.read_u8() != 0
	return {
		"ok": not r.has_error(),
		"skill_id": skill_id,
		"level": skill_lv,
		"target_id": target_id,
		"src_id": src_id,
		"result": result,
	}


static func decode_zc_ack_touseskill(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var skill_id := r.read_u16()
	var is_32bit := pkt.size() >= 14
	var btype := r.read_u32() if is_32bit else r.read_u16()
	var item_id := r.read_u32() if is_32bit else r.read_u16()
	var flag := r.read_u8()
	var cause := r.read_u8()
	return {
		"ok": not r.has_error(),
		"skill_id": skill_id,
		"btype": btype,
		"item_id": item_id,
		"flag": flag,
		"cause": cause,
		"message": describe_skill_failure(cause, btype),
	}


static func decode_zc_notify_skill(pkt: PackedByteArray) -> Dictionary:
	var opcode := pkt[0] | (pkt[1] << 8)
	var r := ByteReader.new(pkt, 2)
	var skill_id := r.read_u16()
	var src_id := r.read_u32()
	var target_id := r.read_u32()
	var tick := r.read_u32()
	var src_speed := r.read_u32()
	var dst_speed := r.read_u32()
	var damage := r.read_u32() if opcode == 0x01DE else r.read_i16()
	var level := r.read_u16()
	var div := r.read_u16()
	var skill_type := r.read_u8()
	return {
		"ok": not r.has_error(),
		"skill_id": skill_id,
		"src_id": src_id,
		"target_id": target_id,
		"tick": tick,
		"src_speed": src_speed,
		"dst_speed": dst_speed,
		"damage": damage,
		"level": level,
		"div": div,
		"type": skill_type,
	}


static func decode_zc_notify_groundskill(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var skill_id := r.read_u16()
	var src_id := r.read_u32()
	var level := r.read_u16()
	var x := r.read_u16()
	var y := r.read_u16()
	var start_time := r.read_u32()
	return {
		"ok": not r.has_error(),
		"skill_id": skill_id,
		"src_id": src_id,
		"level": level,
		"x": x,
		"y": y,
		"start_time": start_time,
	}


static func decode_sc_notify_ban(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var err_code := r.read_u8()
	return {"ok": not r.has_error(), "error_code": err_code}


static func _describe_login_error(code: int, block_date: String) -> String:
	match code:
		0: return "Unregistered ID."
		1: return "Incorrect password."
		2: return "Account has expired."
		3: return "Rejected from server."
		4: return "Blocked until %s." % block_date
		5: return "Your client version is not allowed."
		6: return "You are prohibited from logging in until %s." % block_date
		7: return "Server is overpopulated."
		99: return "This account has been permanently banned."
		_: return "Login refused (code %d)." % code


static func describe_skill_failure(cause: int, btype: int = 0) -> String:
	match cause:
		0: return "Skill failed."
		1: return "Insufficient SP."
		2: return "Insufficient HP."
		3: return "Skill failed: memo error."
		4: return "Skill is still on delay/cooldown."
		5: return "Insufficient zeny."
		6: return "Cannot use skill with current weapon."
		7: return "Requires red gemstone."
		8: return "Requires blue gemstone."
		9: return "Overweight (90%+)."
		10: return "Skill failed (type %d)." % btype
		_: return "Skill cast rejected (cause=%d, type=%d)." % [cause, btype]


# ---------------------------------------------------------------- inventory
# Layouts from rAthena src/map/packets_struct.hpp for PACKETVER_RE_NUM >= 20200723:
# NORMALITEM_INFO is 34 bytes and EQUIPITEM_INFO is 68 bytes (32-bit item IDs and
# card slots, 5 random options, refine + grade at the end). Indexes are client
# indexes (server index + 2) and are sent back unchanged in requests.

const NORMALITEM_INFO_SIZE := 34
const EQUIPITEM_INFO_SIZE := 68


static func _read_cards(r: ByteReader) -> Array[int]:
	var cards: Array[int] = []
	for i in range(4):
		cards.append(r.read_u32())
	return cards


## 0x0B09 <len>.W <invType>.B { NORMALITEM_INFO }*
static func decode_inventory_list_normal(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var pkt_len := r.read_u16()
	var inv_type := r.read_u8()
	var items: Array[Dictionary] = []
	while not r.has_error() and r.position() + NORMALITEM_INFO_SIZE <= pkt_len:
		var index := r.read_i16()
		var item_id := r.read_u32()
		var item_type := r.read_u8()
		var amount := r.read_i16()
		var _wear_state := r.read_u32()
		var cards := _read_cards(r)
		var _hire_expire := r.read_i32()
		var flag := r.read_u8()
		items.append({
			"index": index, "item_id": item_id, "type": item_type, "amount": amount,
			"equip_slot": 0, "location": 0, "equippable": false, "refine": 0,
			"cards": cards, "identified": (flag & 1) != 0,
		})
	return {"ok": not r.has_error(), "inv_type": inv_type, "items": items}


## 0x0B39 <len>.W <invType>.B { EQUIPITEM_INFO }*
static func decode_inventory_list_equip(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var pkt_len := r.read_u16()
	var inv_type := r.read_u8()
	var items: Array[Dictionary] = []
	while not r.has_error() and r.position() + EQUIPITEM_INFO_SIZE <= pkt_len:
		var index := r.read_i16()
		var item_id := r.read_u32()
		var item_type := r.read_u8()
		var location := r.read_u32()
		var wear_state := r.read_u32()
		var cards := _read_cards(r)
		var _hire_expire := r.read_i32()
		var _bind_on_equip := r.read_u16()
		var _sprite := r.read_u16()
		var _option_count := r.read_u8()
		r.skip(5 * 5)  # ItemOptions[5]: index.W value.W param.B
		var refine := r.read_u8()
		var _grade := r.read_u8()
		var flag := r.read_u8()
		items.append({
			"index": index, "item_id": item_id, "type": item_type, "amount": 1,
			"equip_slot": wear_state, "location": location, "equippable": true, "refine": refine,
			"cards": cards, "identified": (flag & 1) != 0,
		})
	return {"ok": not r.has_error(), "inv_type": inv_type, "items": items}


## 0x0B41 ZC_ITEM_PICKUP_ACK (70 bytes): an item was added to the inventory.
static func decode_zc_item_pickup_ack(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var index := r.read_u16()
	var amount := r.read_u16()
	var item_id := r.read_u32()
	var identified := r.read_u8()
	var _damaged := r.read_u8()
	var cards := _read_cards(r)
	var location := r.read_u32()
	var item_type := r.read_u8()
	var result := r.read_u8()
	var _hire_expire := r.read_i32()
	var _bind_on_equip := r.read_u16()
	r.skip(5 * 5)
	var _favorite := r.read_u8()
	var _look := r.read_u16()
	var refine := r.read_u8()
	var _grade := r.read_u8()
	return {
		"ok": not r.has_error(), "result": result,
		"item": {
			"index": index, "item_id": item_id, "type": item_type, "amount": amount,
			"equip_slot": 0, "location": location, "equippable": location != 0, "refine": refine,
			"cards": cards, "identified": identified != 0,
		},
	}


## 0x07FA ZC_DELETE_ITEM_FROM_BODY <deleteType>.W <index>.W <count>.W
static func decode_zc_delete_item_from_body(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var reason := r.read_i16()
	var index := r.read_u16()
	var amount := r.read_i16()
	return {"ok": not r.has_error(), "reason": reason, "index": index, "amount": amount}


## 0x01C8 ZC_USE_ITEM_ACK <index>.W <itemId>.L <AID>.L <amount left>.W <result>.B
static func decode_zc_use_item_ack(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var index := r.read_i16()
	var item_id := r.read_u32()
	var aid := r.read_u32()
	var amount := r.read_i16()
	var result := r.read_u8()
	return {"ok": not r.has_error(), "index": index, "item_id": item_id, "aid": aid,
		"amount": amount, "success": result == 1}


## 0x0999 ZC_REQ_WEAR_EQUIP_ACK <index>.W <location>.L <sprite>.W <result>.B
## result: 0 = ok, 1 = level too low, 2 = failed (rAthena clif_equipitemack_flag).
static func decode_zc_req_wear_equip_ack(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var index := r.read_u16()
	var location := r.read_u32()
	var _sprite := r.read_u16()
	var result := r.read_u8()
	return {"ok": not r.has_error(), "index": index, "location": location, "result": result}


## 0x099A ZC_REQ_TAKEOFF_EQUIP_ACK <index>.W <location>.L <flag>.B (0 = ok; inverted since 20110824)
static func decode_zc_req_takeoff_equip_ack(pkt: PackedByteArray) -> Dictionary:
	var r := ByteReader.new(pkt, 2)
	var index := r.read_u16()
	var location := r.read_u32()
	var flag := r.read_u8()
	return {"ok": not r.has_error(), "index": index, "location": location, "success": flag == 0}


## 0x0439 CZ_USE_ITEM <index>.W <AID>.L (clif_packetdb.hpp: parseable_packet(0x0439,8,clif_parse_UseItem,2,4))
static func encode_cz_use_item(profile: ProtocolProfile, index: int, account_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_USE_ITEM"))
	w.write_u16(index)
	w.write_u32(account_id)
	return w.to_bytes()


## 0x0998 CZ_REQ_WEAR_EQUIP <index>.W <position>.L (packets.hpp PACKET_CZ_REQ_WEAR_EQUIP)
static func encode_cz_req_wear_equip(profile: ProtocolProfile, index: int, location: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQ_WEAR_EQUIP"))
	w.write_u16(index)
	w.write_u32(location)
	return w.to_bytes()


## 0x00AB CZ_REQ_TAKEOFF_EQUIP <index>.W (clif_packetdb.hpp: parseable_packet(0x00ab,4,clif_parse_UnequipItem,2))
static func encode_cz_req_takeoff_equip(profile: ProtocolProfile, index: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQ_TAKEOFF_EQUIP"))
	w.write_u16(index)
	return w.to_bytes()


# --- Attack and chat -------------------------------------------------------------------------

## CZ_REQUEST_ACT action types (clif.cpp clif_parse_ActionRequest_sub).
const ACT_ATTACK_ONCE := 0
const ACT_ATTACK_REPEAT := 7

## 0x0437 CZ_REQUEST_ACT <target id>.L <action>.B
## (clif_shuffle.hpp: parseable_packet(0x0437,7,clif_parse_ActionRequest,2,6)).
static func encode_cz_request_act(profile: ProtocolProfile, target_id: int, action: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQUEST_ACT"))
	w.write_u32(target_id)
	w.write_u8(action)
	return w.to_bytes()


## Longest chat text the client sends (rAthena's CHAT_SIZE_MAX is 255 including the name).
const CHAT_TEXT_MAX := 200

## 0x00F3 CZ_REQUEST_CHAT <len>.W <"Name : text">.?B (null-terminated).
## rAthena drops the message unless it starts with the character's own name and " : ".
static func encode_cz_request_chat(profile: ProtocolProfile, char_name: String, text: String) -> PackedByteArray:
	var body := ("%s : %s" % [char_name, text.substr(0, CHAT_TEXT_MAX)]).to_utf8_buffer()
	body.append(0)
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_REQUEST_CHAT"))
	w.write_u16(4 + body.size())
	w.write_bytes(body)
	return w.to_bytes()


## Server chat packets, all variable length. Returns { ok, kind, gid, text }:
## 0x008D ZC_NOTIFY_CHAT <len>.W <GID>.L <msg>  (someone else's public chat)
## 0x008E ZC_NOTIFY_PLAYERCHAT <len>.W <msg>    (your own chat echoed back)
## 0x009A ZC_BROADCAST <len>.W <msg>            (server announcement)
## 0x01C3 ZC_BROADCAST2 <len>.W <color>.L <type>.W <size>.W <align>.W <y>.W <msg>
## 0x02C1 ZC_NPC_CHAT <len>.W <GID>.L <color>.L <msg>
static func decode_chat(pkt: PackedByteArray, kind: String) -> Dictionary:
	const HEAD := {"public": 8, "self": 4, "broadcast": 4, "broadcast2": 16, "npc": 12}
	var start := int(HEAD.get(kind, 4))
	if pkt.size() < start:
		return {"ok": false}
	var r := ByteReader.new(pkt, 2)
	var total := r.read_u16()
	var gid := r.read_u32() if kind == "public" or kind == "npc" else 0
	var end := mini(total, pkt.size())
	if end < start:
		return {"ok": false}
	var raw := pkt.slice(start, end)
	var nul := raw.find(0)
	if nul >= 0:
		raw = raw.slice(0, nul)
	var text := raw.get_string_from_utf8()
	if text.is_empty() and raw.size() > 0:
		text = raw.get_string_from_ascii()
	return {"ok": true, "kind": kind, "gid": gid, "text": text.strip_edges()}


# --- NPC dialogs (clif.cpp clif_scriptmes/next/close/menu/input, packets_struct.hpp) ---

## CZ_CONTACTNPC type: 1 = click (talk). rAthena ignores other values.
const NPC_CONTACT_CLICK := 1
## CZ_CHOOSE_MENU value that cancels a menu (the script ends).
const NPC_MENU_CANCEL := 255

## 0x0090 CZ_CONTACTNPC <npc id>.L <type>.B
static func encode_cz_contactnpc(profile: ProtocolProfile, npc_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_CONTACTNPC"))
	w.write_u32(npc_id)
	w.write_u8(NPC_CONTACT_CLICK)
	return w.to_bytes()


## 0x00B9 CZ_REQ_NEXT_SCRIPT and 0x0146 CZ_CLOSE_DIALOG: <npc id>.L
static func encode_cz_npc_id_only(profile: ProtocolProfile, logical_name: String, npc_id: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode(logical_name))
	w.write_u32(npc_id)
	return w.to_bytes()


## 0x00B8 CZ_CHOOSE_MENU <npc id>.L <choice>.B (1-based, 255 = cancel)
static func encode_cz_choose_menu(profile: ProtocolProfile, npc_id: int, choice: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_CHOOSE_MENU"))
	w.write_u32(npc_id)
	w.write_u8(clampi(choice, 0, 255))
	return w.to_bytes()


## 0x0143 CZ_INPUT_EDITDLG <npc id>.L <value>.L (signed)
static func encode_cz_input_editdlg(profile: ProtocolProfile, npc_id: int, value: int) -> PackedByteArray:
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_INPUT_EDITDLG"))
	w.write_u32(npc_id)
	w.write_u32(value & 0xFFFFFFFF)
	return w.to_bytes()


## Longest text sent to an NPC input box (rAthena reads up to CHATBOX_SIZE = 70 bytes).
const NPC_INPUT_TEXT_MAX := 69

## 0x01D5 CZ_INPUT_EDITDLGSTR <len>.W <npc id>.L <text>.?B (null-terminated)
static func encode_cz_input_editdlgstr(profile: ProtocolProfile, npc_id: int, text: String) -> PackedByteArray:
	var body := text.to_utf8_buffer()
	if body.size() > NPC_INPUT_TEXT_MAX:
		body = body.slice(0, NPC_INPUT_TEXT_MAX)
	body.append(0)
	var w := ByteWriter.new()
	w.write_u16(profile.get_opcode("CZ_INPUT_EDITDLGSTR"))
	w.write_u16(8 + body.size())
	w.write_u32(npc_id)
	w.write_bytes(body)
	return w.to_bytes()


## Any fixed NPC packet whose body is just <npc id>.L (ZC_WAIT_DIALOG, ZC_CLOSE_DIALOG,
## ZC_OPEN_EDITDLG, ZC_OPEN_EDITDLGSTR, ZC_CLEAR_DIALOG). Returns { ok, npc_id }.
static func decode_zc_npc_id(pkt: PackedByteArray) -> Dictionary:
	if pkt.size() < 6:
		return {"ok": false}
	var r := ByteReader.new(pkt, 2)
	return {"ok": true, "npc_id": r.read_u32()}


## Variable NPC text packets <len>.W <npc id>.L <text>.?B: ZC_SAY_DIALOG (0x00B4) and
## ZC_MENU_LIST (0x00B7). Returns { ok, npc_id, text }.
static func decode_zc_npc_text(pkt: PackedByteArray) -> Dictionary:
	if pkt.size() < 8:
		return {"ok": false}
	var r := ByteReader.new(pkt, 2)
	var total := r.read_u16()
	var npc_id := r.read_u32()
	var raw := pkt.slice(8, mini(maxi(total, 8), pkt.size()))
	var nul := raw.find(0)
	if nul >= 0:
		raw = raw.slice(0, nul)
	var text := raw.get_string_from_utf8()
	if text.is_empty() and raw.size() > 0:
		text = raw.get_string_from_ascii()
	return {"ok": true, "npc_id": npc_id, "text": text}


## A script menu "Yes:No:" -> ["Yes", "No"]. The choice sent back is the 1-based index in this
## list. An empty entry is kept (the RO client hides it but still counts it) so indexes match.
## A trailing ':' adds no entry.
static func split_npc_menu(menu: String) -> Array[String]:
	var out: Array[String] = []
	for part in menu.split(":", true):
		out.append(part)
	if out.size() > 1 and out[-1] == "":
		out.pop_back()
	return out


## Script colour codes "^RRGGBB" -> BBCode for a RichTextLabel ("^000000" goes back to the
## normal colour). Square brackets in the text are escaped first.
static func npc_text_to_bbcode(text: String) -> String:
	var src := text.replace("[", "[lb]")
	var out := ""
	var open := false
	var i := 0
	while i < src.length():
		var ch := src[i]
		if ch == "^" and i + 7 <= src.length() and src.substr(i + 1, 6).is_valid_hex_number(false):
			var hex := src.substr(i + 1, 6).to_lower()
			if open:
				out += "[/color]"
				open = false
			if hex != "000000":
				out += "[color=#%s]" % hex
				open = true
			i += 7
			continue
		out += ch
		i += 1
	if open:
		out += "[/color]"
	return out
