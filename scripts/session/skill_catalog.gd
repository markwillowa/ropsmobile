class_name SkillCatalog
extends RefCounted
## Local presentation metadata for pre-renewal RO skills.
## Server state (ZC_SKILLINFO_LIST / ZC_SKILLINFO_UPDATE) remains authoritative
## for learned levels, SP cost, range, upgradable status, and skill points.

enum TargetType {
	PASSIVE = 0,
	SELF = 1,
	TARGET = 2,
	GROUND = 3,
}

const SKILLS := {
	1: {
		"name": "Basic Skill",
		"code": "NV_BASIC",
		"target": TargetType.PASSIVE,
		"short": "BAS",
		"desc": "Enables basic actions, sitting, trading, and party commands.",
	},
	2: {
		"name": "Sword Mastery",
		"code": "SM_SWORD",
		"target": TargetType.PASSIVE,
		"short": "SWD",
		"desc": "Increases damage dealt with one-handed swords and daggers.",
	},
	5: {
		"name": "Bash",
		"code": "SM_BASH",
		"target": TargetType.TARGET,
		"short": "BSH",
		"desc": "Strikes a single target with heavy physical damage.",
	},
	6: {
		"name": "Provoke",
		"code": "SM_PROVOKE",
		"target": TargetType.TARGET,
		"short": "PRV",
		"desc": "Raises a target's attack while lowering its defense.",
	},
	7: {
		"name": "Magnum Break",
		"code": "SM_MAGNUM",
		"target": TargetType.SELF,
		"short": "MAG",
		"desc": "Unleashes a fire-elemental shockwave around the caster.",
	},
	8: {
		"name": "Endure",
		"code": "SM_ENDURE",
		"target": TargetType.SELF,
		"short": "END",
		"desc": "Prevents flinching from enemy attacks and boosts MDEF.",
	},
	10: {
		"name": "Sight",
		"code": "MG_SIGHT",
		"target": TargetType.SELF,
		"short": "SGT",
		"desc": "Reveals hidden enemies around the caster.",
	},
	14: {
		"name": "Cold Bolt",
		"code": "MG_COLDBOLT",
		"target": TargetType.TARGET,
		"short": "CBL",
		"desc": "Drops water-elemental ice bolts on a single target.",
	},
	17: {
		"name": "Fire Ball",
		"code": "MG_FIREBALL",
		"target": TargetType.TARGET,
		"short": "FBL",
		"desc": "Hurls a blazing sphere that splashes around the target.",
	},
	18: {
		"name": "Fire Wall",
		"code": "MG_FIREWALL",
		"target": TargetType.GROUND,
		"short": "FWL",
		"desc": "Raises a barrier of fire on a target ground cell.",
	},
	19: {
		"name": "Fire Bolt",
		"code": "MG_FIREBOLT",
		"target": TargetType.TARGET,
		"short": "FBT",
		"desc": "Strikes a single target with fire-elemental bolts.",
	},
	20: {
		"name": "Lightning Bolt",
		"code": "MG_LIGHTNINGBOLT",
		"target": TargetType.TARGET,
		"short": "LBT",
		"desc": "Calls down wind-elemental lightning on a single target.",
	},
	21: {
		"name": "Thunderstorm",
		"code": "MG_THUNDERSTORM",
		"target": TargetType.GROUND,
		"short": "THS",
		"desc": "Summons lightning strikes over a targeted ground area.",
	},
	28: {
		"name": "Heal",
		"code": "AL_HEAL",
		"target": TargetType.TARGET,
		"short": "HEL",
		"desc": "Restores HP to self or a selected target.",
	},
	29: {
		"name": "Increase Agility",
		"code": "AL_INCAGI",
		"target": TargetType.TARGET,
		"short": "AGI",
		"desc": "Boosts AGI and movement speed for self or an ally.",
	},
	34: {
		"name": "Blessing",
		"code": "AL_BLESSING",
		"target": TargetType.TARGET,
		"short": "BLS",
		"desc": "Temporarily increases STR, INT, and DEX.",
	},
	46: {
		"name": "Double Strafe",
		"code": "AC_DOUBLE",
		"target": TargetType.TARGET,
		"short": "DBL",
		"desc": "Fires two rapid arrows at a target.",
	},
	47: {
		"name": "Arrow Shower",
		"code": "AC_SHOWER",
		"target": TargetType.GROUND,
		"short": "ARS",
		"desc": "Rains arrows onto a ground area, knocking targets back.",
	},
	51: {
		"name": "Hiding",
		"code": "TF_HIDING",
		"target": TargetType.SELF,
		"short": "HID",
		"desc": "Conceals the caster underground.",
	},
	142: {
		"name": "First Aid",
		"code": "NV_FIRSTAID",
		"target": TargetType.SELF,
		"short": "AID",
		"desc": "Restores a small amount of HP using minimal SP.",
	},
}


static func get_metadata(skill_id: int, server_name: String = "", server_inf: int = 0) -> Dictionary:
	if SKILLS.has(skill_id):
		var meta: Dictionary = SKILLS[skill_id].duplicate()
		if not server_name.is_empty():
			meta["name"] = server_name
		return meta

	var target := infer_target_from_inf(server_inf)
	var fallback_name := server_name if not server_name.is_empty() else ("Skill #%d" % skill_id)
	var short_label := fallback_name.substr(0, mini(3, fallback_name.length())).to_upper()
	return {
		"name": fallback_name,
		"code": "ID_%d" % skill_id,
		"target": target,
		"short": short_label,
		"desc": "Server skill (ID %d)." % skill_id,
	}


## Maps rAthena skill inf bitmask (1=enemy, 2=ground, 4=self, 16=ally) to TargetType.
static func infer_target_from_inf(inf: int) -> int:
	if inf == 0:
		return TargetType.PASSIVE
	if (inf & 2) != 0:
		return TargetType.GROUND
	if (inf & 4) != 0 and (inf & 1) == 0 and (inf & 16) == 0:
		return TargetType.SELF
	return TargetType.TARGET


static func target_type_label(target_type: int) -> String:
	match target_type:
		TargetType.PASSIVE: return "Passive"
		TargetType.SELF: return "Self"
		TargetType.TARGET: return "Target"
		TargetType.GROUND: return "Ground"
		_: return "Unknown"
