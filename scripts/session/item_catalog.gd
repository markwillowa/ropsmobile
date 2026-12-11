class_name ItemCatalog
extends RefCounted
## Item names for the inventory windows. The server only sends item IDs; names come
## from a table generated from rAthena's pre-renewal item DB
## (tools/itemgen/generate_item_names.py).

const _NAMES := preload("res://scripts/session/generated/item_names_pre_re.gd")


static func item_name(item_id: int) -> String:
	return str(_NAMES.NAMES.get(item_id, "Item #%d" % item_id))
