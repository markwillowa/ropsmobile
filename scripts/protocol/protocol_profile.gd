class_name ProtocolProfile
extends RefCounted
## Pinned rAthena compatibility target and packet table configuration.
##
## IMPORTANT: Pre-renewal gameplay and PACKETVER are independent settings in rAthena.
## The pinned upstream clone (commit 1c3305835acb7387463b9e1395c2b58082bc8a1b)
## defaults to PACKETVER 20211103 (PACKETVER_RE) in src/config/packets.hpp and
## enables RENEWAL in src/config/renewal.hpp unless PRERE is defined.

const PINNED_CLONE_REVISION := "1c3305835acb7387463b9e1395c2b58082bc8a1b"

## Full server->client length tables generated from the rAthena source by
## tools/packetgen/generate_packet_lengths.py. They let PacketBuffer frame every
## packet the server can send, so packets the client does not handle are skipped
## instead of ending the session.
const GeneratedLengths20211103 := preload("res://scripts/protocol/generated/rathena_20211103_lengths.gd")
const GeneratedLengths20180620 := preload("res://scripts/protocol/generated/rathena_20180620_lengths.gd")
const PINNED_CLONE_PACKETVER := 20211103

var profile_name: String = "rathena_20211103"
var pinned_rathena_revision: String = PINNED_CLONE_REVISION
var effective_packetver: int = PINNED_CLONE_PACKETVER
var is_pre_renewal: bool = true
var is_verified_against_user_server: bool = false

## Login packet fields
var client_version_field: int = 55
var client_type: int = 0

## Obfuscation settings (matches rAthena PACKET_OBFUSCATION; NOT transport encryption)
## In clif_obfuscation.hpp, PACKETVER > 20180307 sets clif_cryptKey = {0, 0, 0}.
var obfuscation_enabled: bool = false
var obfuscation_keys: Array[int] = [0, 0, 0]
var obfuscate_first_map_packet: bool = true

## Handshake & struct layout parameters derived from rAthena source
var expects_char_aid_echo: bool = true
var expects_map_aid_echo: bool = false
var char_info_stride: int = 175
var char_info_64bit_hpsp: bool = true
var hc_accept_enter_header_bytes: int = 27
var ac_accept_login_is_modern: bool = true
var hc_notify_zonesvr_is_modern: bool = true
var cz_enter_length: int = 23
var zc_accept_enter_has_font: bool = true
var zc_accept_enter_has_sex: bool = false
var zc_use_skill_32bit_level: bool = true
var zc_skillinfo_is_v2_no_name: bool = true
var zc_ack_touseskill_32bit_items: bool = true
## Unit entry packets (0x09FD/0x09FE/0x09FF) carry a u32 shield after the weapon from
## PACKETVER_RE_NUM 20180704 / PACKETVER_MAIN_NUM 20181121 on (rAthena packets_struct.hpp).
var unit_entry_has_shield: bool = true

## Logical packet name -> 16-bit opcode
var packet_ids: Dictionary = {}

## 16-bit opcode -> fixed byte length (or -1 for variable length [id:u16][len:u16])
var packet_lengths: Dictionary = {}

## Known non-gameplay server opcodes that can be safely discarded once framed
var ignored_packet_ids: Dictionary = {}


func is_pinned_and_configured() -> bool:
	return (
		effective_packetver > 0
		and not pinned_rathena_revision.is_empty()
		and pinned_rathena_revision != "UNPINNED"
		and not pinned_rathena_revision.begins_with("UNPINNED_")
	)


func get_missing_target_details() -> PackedStringArray:
	var missing := PackedStringArray()
	if pinned_rathena_revision.is_empty() or pinned_rathena_revision.begins_with("UNPINNED"):
		missing.append("Pinned rAthena git commit/revision")
	if effective_packetver <= 0:
		missing.append("Effective PACKETVER (from server src/config/packets.hpp)")
	if not is_verified_against_user_server:
		missing.append("Live server endpoint verification (against your running pre-renewal server)")
	return missing


func register_packet(logical_name: String, opcode: int, byte_length: int) -> void:
	packet_ids[logical_name] = opcode
	packet_lengths[opcode] = byte_length


func register_ignored_packet(opcode: int, byte_length: int) -> void:
	ignored_packet_ids[opcode] = true
	# The generated table is authoritative for lengths; only fill gaps.
	if not packet_lengths.has(opcode):
		packet_lengths[opcode] = byte_length


## Loads a generated length table as the framing baseline. Explicit register_packet
## calls made afterwards override individual entries.
func load_generated_lengths(lengths: Dictionary) -> void:
	packet_lengths = {}
	for opcode in lengths:
		packet_lengths[int(opcode)] = int(lengths[opcode])


func get_opcode(logical_name: String) -> int:
	return int(packet_ids.get(logical_name, -1))


func is_ignored(opcode: int) -> bool:
	return ignored_packet_ids.has(opcode)


## Pinned profile derived directly from the cloned official rAthena repository:
## - Commit: 1c3305835acb7387463b9e1395c2b58082bc8a1b
## - Effective PACKETVER: 20211103 (PACKETVER_RE_NUM = 20211103)
## - Obfuscation: clif_cryptKey = {0, 0, 0} (clif_obfuscation.hpp > 20180307)
static func create_rathena_20211103_pinned() -> ProtocolProfile:
	var p := ProtocolProfile.new()
	p.profile_name = "rathena_20211103_pinned"
	p.pinned_rathena_revision = PINNED_CLONE_REVISION
	p.effective_packetver = PINNED_CLONE_PACKETVER
	p.is_pre_renewal = true
	p.is_verified_against_user_server = false

	p.client_version_field = 55
	p.client_type = 0
	p.obfuscation_enabled = false
	p.obfuscation_keys = [0, 0, 0]
	p.obfuscate_first_map_packet = true
	p.load_generated_lengths(GeneratedLengths20211103.LENGTHS)

	p.expects_char_aid_echo = true
	p.expects_map_aid_echo = false
	p.char_info_stride = 175 # src/common/packets.hpp: int64 hp/maxhp/sp/maxsp
	p.char_info_64bit_hpsp = true
	p.hc_accept_enter_header_bytes = 27
	p.ac_accept_login_is_modern = true
	p.hc_notify_zonesvr_is_modern = true
	p.cz_enter_length = 23 # clif_shuffle.hpp:4745 (PACKETVER_RE_NUM >= 20211103)
	p.zc_accept_enter_has_font = true
	p.zc_accept_enter_has_sex = false # src/map/packets.hpp:562-571 (0x02EB)
	p.zc_use_skill_32bit_level = true
	p.zc_skillinfo_is_v2_no_name = true # packets_struct.hpp:4234-4287
	p.zc_ack_touseskill_32bit_items = true # packets_struct.hpp:2445-2447

	# Login Server (src/common/packets.hpp)
	p.register_packet("CA_LOGIN", 0x0064, 55)
	p.register_packet("AC_ACCEPT_LOGIN", 0x0AC4, -1)
	p.register_packet("AC_ACCEPT_LOGIN_LEGACY", 0x0069, -1)
	p.register_packet("AC_REFUSE_LOGIN", 0x083E, 26)
	p.register_packet("AC_REFUSE_LOGIN_LEGACY", 0x006A, 23)

	# Character Server (src/common/packets.hpp + src/char/char_clif.cpp)
	p.register_packet("CH_ENTER", 0x0065, 17)
	p.register_packet("HC_ACCEPT_ENTER", 0x006B, -1)
	p.register_packet("HC_ACCEPT_ENTER_NEO_LIST", 0x099D, -1)
	p.register_packet("HC_REFUSE_ENTER", 0x006C, 3)
	p.register_packet("CH_SELECT_CHAR", 0x0066, 3)
	p.register_packet("CH_MAKE_CHAR", 0x0A39, 36)          # packets.hpp PACKETVER >= 20151001
	p.register_packet("HC_ACCEPT_MAKECHAR", 0x0B6F, 177)   # PACKETVER_RE_NUM >= 20211103
	p.register_packet("HC_REFUSE_MAKECHAR", 0x006E, 3)
	p.register_packet("HC_NOTIFY_ZONESVR", 0x0AC5, 156)
	p.register_packet("HC_NOTIFY_ZONESVR_LEGACY", 0x0071, 28)

	# Map Server Entry & State (src/map/clif_shuffle.hpp + packets.hpp)
	p.register_packet("CZ_ENTER", 0x0436, 23)
	p.register_packet("ZC_AID", 0x0283, 6)
	p.register_packet("ZC_ACCEPT_ENTER", 0x02EB, 13)
	p.register_packet("ZC_ACCEPT_ENTER_2015", 0x0A18, 14)
	p.register_packet("ZC_ACCEPT_ENTER_LEGACY", 0x0073, 11)
	p.register_packet("CZ_NOTIFY_ACTORINIT", 0x007D, 2)
	p.register_packet("CZ_REQUEST_TIME", 0x0360, 6)
	p.register_packet("ZC_NOTIFY_TIME", 0x007F, 6)
	p.register_packet("SC_NOTIFY_BAN", 0x0081, 3)

	# Movement & Map
	p.register_packet("CZ_REQUEST_MOVE", 0x035F, 5)
	p.register_packet("ZC_NOTIFY_PLAYERMOVE", 0x0087, 12)
	p.register_packet("ZC_STOPMOVE", 0x0088, 10)
	p.register_packet("ZC_NPCACK_MAPMOVE", 0x0091, 22)

	# Other units: monsters, NPCs, other players (src/map/packets_struct.hpp, packets.hpp)
	p.register_packet("ZC_NOTIFY_VANISH", 0x0080, 7)
	p.register_packet("ZC_NOTIFY_MOVEENTRY", 0x09FD, -1)  # packet_unit_walking
	p.register_packet("ZC_NOTIFY_NEWENTRY", 0x09FE, -1)   # packet_spawn_unit
	p.register_packet("ZC_NOTIFY_STANDENTRY", 0x09FF, -1) # packet_idle_unit
	p.register_packet("ZC_NOTIFY_ACT", 0x08C8, 34)        # attacks, damage, sit/stand

	# Status & Params
	p.register_packet("ZC_PAR_CHANGE", 0x00B0, 8)
	p.register_packet("ZC_LONGPAR_CHANGE", 0x00B1, 8)
	p.register_packet("ZC_STATUS", 0x00BD, 44)
	p.register_packet("CZ_STATUS_CHANGE", 0x00BB, 5)       # clif_packetdb.hpp: parseable_packet(0x00bb,5,clif_parse_StatusUp,2,4)
	p.register_packet("ZC_STATUS_CHANGE_ACK", 0x00BC, 6)   # packets_struct.hpp PACKET_ZC_STATUS_CHANGE_ACK
	p.register_packet("ZC_COUPLESTATUS", 0x0141, 14)

	# Skills & Hotbar (src/map/packets_struct.hpp)
	p.register_packet("ZC_SKILLINFO_LIST", 0x0B32, -1)
	p.register_packet("ZC_SKILLINFO_UPDATE", 0x0B33, 17)
	p.register_packet("ZC_ADD_SKILL", 0x0B31, 17)
	p.register_packet("ZC_ACK_TOUSESKILL", 0x0110, 14)
	p.register_packet("CZ_UPGRADE_SKILLLEVEL", 0x0112, 4)
	p.register_packet("CZ_USE_SKILL", 0x0438, 10)
	p.register_packet("CZ_USE_SKILL_TOGROUND", 0x0366, 10)
	p.register_packet("ZC_USE_SKILL", 0x09CB, 17)
	p.register_packet("ZC_USE_SKILL_LEGACY", 0x011A, 15)
	p.register_packet("ZC_NOTIFY_SKILL", 0x0114, 31)
	p.register_packet("ZC_NOTIFY_SKILL2", 0x01DE, 33)
	p.register_packet("ZC_NOTIFY_GROUNDSKILL", 0x0117, 18)

	# Inventory (packets_struct.hpp, PACKETVER_RE_NUM >= 20200723 layouts)
	p.register_packet("ZC_INVENTORY_START", 0x0B08, -1)
	p.register_packet("ZC_INVENTORY_ITEMLIST_NORMAL", 0x0B09, -1)
	p.register_packet("ZC_INVENTORY_ITEMLIST_EQUIP", 0x0B39, -1)
	p.register_packet("ZC_INVENTORY_END", 0x0B0B, 4)
	p.register_packet("ZC_ITEM_PICKUP_ACK", 0x0B41, 70)
	p.register_packet("ZC_DELETE_ITEM_FROM_BODY", 0x07FA, 8)
	p.register_packet("ZC_USE_ITEM_ACK", 0x01C8, 15)
	p.register_packet("ZC_REQ_WEAR_EQUIP_ACK", 0x0999, 11)
	p.register_packet("ZC_REQ_TAKEOFF_EQUIP_ACK", 0x099A, 9)
	p.register_packet("CZ_USE_ITEM", 0x0439, 8)
	p.register_packet("CZ_REQ_WEAR_EQUIP", 0x0998, 8)
	p.register_packet("CZ_REQ_TAKEOFF_EQUIP", 0x00AB, 4)

	# Known non-gameplay server packets so stream framing never desyncs
	_register_combat_and_chat_packets(p)
	_register_common_ignored_packets(p)
	return p


## Alternative profile for older PACKETVER 20180620 servers (unpinned reference).
static func create_unverified_reference_20180620() -> ProtocolProfile:
	var p := create_rathena_20211103_pinned()
	p.profile_name = "reference_20180620_unverified"
	p.pinned_rathena_revision = "UNPINNED_REFERENCE_20180620"
	p.effective_packetver = 20180620
	p.load_generated_lengths(GeneratedLengths20180620.LENGTHS)
	p.char_info_stride = 155
	p.char_info_64bit_hpsp = false
	p.unit_entry_has_shield = false # PACKETVER_RE_NUM 20180620 < 20180704
	p.cz_enter_length = 19
	p.zc_skillinfo_is_v2_no_name = false
	p.zc_ack_touseskill_32bit_items = false

	p.register_packet("CZ_ENTER", 0x0436, 19)
	p.register_packet("HC_ACCEPT_MAKECHAR", 0x006D, 157)
	p.register_packet("ZC_SKILLINFO_LIST", 0x010F, -1)
	p.register_packet("ZC_SKILLINFO_UPDATE", 0x010E, 11)
	p.register_packet("ZC_ADD_SKILL", 0x0111, 39)
	p.register_packet("ZC_ACK_TOUSESKILL", 0x0110, 10)
	# Inventory decoders follow the 20211103 layouts; older item lists differ, so skip them.
	for op in [0x0B08, 0x0B09, 0x0B39, 0x0B0B, 0x0B41, 0x07FA, 0x01C8, 0x0999, 0x099A]:
		p.register_ignored_packet(op, int(p.packet_lengths.get(op, -1)))
	return p


## Attack and chat: the same opcodes in both profiles (clif_packetdb.hpp / clif_shuffle.hpp).
static func _register_combat_and_chat_packets(p: ProtocolProfile) -> void:
	p.register_packet("CZ_REQUEST_ACT", 0x0437, 7)
	p.register_packet("CZ_REQUEST_CHAT", 0x00F3, -1)
	p.register_packet("ZC_NOTIFY_CHAT", 0x008D, -1)
	p.register_packet("ZC_NOTIFY_PLAYERCHAT", 0x008E, -1)
	p.register_packet("ZC_BROADCAST", 0x009A, -1)
	p.register_packet("ZC_BROADCAST2", 0x01C3, -1)
	p.register_packet("ZC_NPC_CHAT", 0x02C1, -1)
	_register_npc_dialog_packets(p)
	# Character select from the game (clif_packetdb.hpp: 0x00b2 clif_parse_Restart; clif_charselectok).
	p.register_packet("CZ_RESTART", 0x00B2, 3)
	p.register_packet("ZC_RESTART_ACK", 0x00B3, 3)
	p.register_packet("ZC_ACK_REQ_DISCONNECT", 0x018B, 4)


## NPC talk: the same opcodes in both profiles (clif_packetdb.hpp, packets.hpp, packets_struct.hpp).
static func _register_npc_dialog_packets(p: ProtocolProfile) -> void:
	p.register_packet("CZ_CONTACTNPC", 0x0090, 7)
	p.register_packet("CZ_CHOOSE_MENU", 0x00B8, 7)
	p.register_packet("CZ_REQ_NEXT_SCRIPT", 0x00B9, 6)
	p.register_packet("CZ_CLOSE_DIALOG", 0x0146, 6)
	p.register_packet("CZ_INPUT_EDITDLG", 0x0143, 10)
	p.register_packet("CZ_INPUT_EDITDLGSTR", 0x01D5, -1)
	p.register_packet("ZC_SAY_DIALOG", 0x00B4, -1)
	p.register_packet("ZC_WAIT_DIALOG", 0x00B5, 6)
	p.register_packet("ZC_CLOSE_DIALOG", 0x00B6, 6)
	p.register_packet("ZC_MENU_LIST", 0x00B7, -1)
	p.register_packet("ZC_OPEN_EDITDLG", 0x0142, 6)
	p.register_packet("ZC_OPEN_EDITDLGSTR", 0x01D4, 6)
	p.register_packet("ZC_CLEAR_DIALOG", 0x08D6, 6)
	# Not drawn yet: cut-in pictures, minimap marks and the text alignment of newer clients.
	p.register_ignored_packet(0x01B3, 67)  # ZC_SHOW_IMAGE (cutin)
	p.register_ignored_packet(0x0144, 23)  # ZC_COMPASS (viewpoint)
	p.register_ignored_packet(0x0BA1, 3)   # ZC_DIALOG_TEXT_ALIGN (20211103)


static func _register_common_ignored_packets(p: ProtocolProfile) -> void:
	p.register_ignored_packet(0x082D, -1)  # HC_ACCEPT_ENTER2
	p.register_ignored_packet(0x020D, -1)  # HC_BLOCK_CHARACTER
	p.register_ignored_packet(0x08B9, 12)  # HC_SECOND_PASSWD_LOGIN
	p.register_ignored_packet(0x09A0, 6)   # HC_CHARLIST_NOTIFY
	p.register_ignored_packet(0x02B9, 191) # ZC_SHORTCUT_KEY_LIST
	p.register_ignored_packet(0x07D9, 268) # ZC_SHORTCUT_KEY_LIST_V2
	p.register_ignored_packet(0x0A00, 269) # ZC_SHORTCUT_KEY_LIST_V3
	p.register_ignored_packet(0x0B20, 271) # ZC_SHORTCUT_KEY_LIST_V4 (20190522+)
	p.register_ignored_packet(0x02C9, 3)   # ZC_PARTY_CONFIG
	p.register_ignored_packet(0x02DA, 3)   # ZC_CONFIG_NOTIFY
	p.register_ignored_packet(0x099B, 8)   # ZC_MAPPROPERTY_R2
	p.register_ignored_packet(0x01D6, 4)   # ZC_MAPPROPERTY
	p.register_ignored_packet(0x00BE, 5)   # ZC_STATUS_CHANGE
	p.register_ignored_packet(0x013A, 4)   # ZC_ATTACK_RANGE
	p.register_ignored_packet(0x01D7, 15)  # ZC_SPRITE_CHANGE2 (15 bytes for PACKETVER >= 20180704/20181121)
	p.register_ignored_packet(0x090F, -1)  # ZC_NOTIFY_NEWENTRY10
	p.register_ignored_packet(0x0B0A, -1)  # equipment item list before 20200723 (0x0B39 is decoded instead)
	p.register_ignored_packet(0x0ACB, 12)  # ZC_LONGLONGPAR_CHANGE
	p.register_ignored_packet(0x0ADE, 6)   # ZC_REPUTE / misc
	p.register_ignored_packet(0x0B1D, 2)   # ZC_PING_LIVE
	p.register_ignored_packet(0x0AC2, -1)  # ZC_MAIL_LIST (rodexmailList)
	p.register_ignored_packet(0x0AE4, 89)  # ZC_ADD_MEMBER_TO_GROUP (partymemberinfo)
	p.register_ignored_packet(0x0AE5, -1)  # ZC_GROUP_LIST (partyinfo)


## Loads overrides from a Godot ConfigFile (e.g. res://config/local_server.cfg).
## Returns { "ok": bool, "profile": ProtocolProfile, "endpoint": Dictionary, "error": String }.
static func load_with_config_file(cfg_path: String) -> Dictionary:
	var profile := create_rathena_20211103_pinned()
	var endpoint := {"host": "52.63.183.124", "login_port": 6900}
	if not FileAccess.file_exists(cfg_path):
		return {"ok": false, "profile": profile, "endpoint": endpoint, "error": "Config file not found: %s" % cfg_path}

	var cfg := ConfigFile.new()
	var err := cfg.load(cfg_path)
	if err != OK:
		return {"ok": false, "profile": profile, "endpoint": endpoint, "error": "Failed to parse config (%d)" % err}

	var pv := int(cfg.get_value("protocol", "effective_packetver", PINNED_CLONE_PACKETVER))
	if pv == 20180620:
		profile = create_unverified_reference_20180620()
	elif pv != PINNED_CLONE_PACKETVER:
		return {
			"ok": false,
			"profile": profile,
			"endpoint": endpoint,
			"error": "No packet tables for PACKETVER %d. Generate them with tools/packetgen (see README) and add a profile." % pv,
		}

	endpoint["host"] = str(cfg.get_value("server", "host", "52.63.183.124"))
	endpoint["login_port"] = int(cfg.get_value("server", "login_port", 6900))

	profile.profile_name = str(cfg.get_value("protocol", "profile_name", profile.profile_name))
	profile.pinned_rathena_revision = str(cfg.get_value("protocol", "pinned_rathena_revision", profile.pinned_rathena_revision))
	profile.effective_packetver = pv
	profile.is_pre_renewal = bool(cfg.get_value("protocol", "is_pre_renewal", true))
	profile.is_verified_against_user_server = bool(cfg.get_value("protocol", "verified", false))
	profile.client_version_field = int(cfg.get_value("protocol", "client_version_field", profile.client_version_field))
	profile.client_type = int(cfg.get_value("protocol", "client_type", profile.client_type))

	profile.obfuscation_enabled = bool(cfg.get_value("obfuscation", "enabled", false))
	profile.obfuscation_keys = [
		int(cfg.get_value("obfuscation", "key0", 0)),
		int(cfg.get_value("obfuscation", "key1", 0)),
		int(cfg.get_value("obfuscation", "key2", 0)),
	]
	profile.obfuscate_first_map_packet = bool(cfg.get_value("obfuscation", "obfuscate_first_map_packet", true))

	return {"ok": true, "profile": profile, "endpoint": endpoint, "error": ""}
