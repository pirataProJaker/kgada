extends ObjectDefinition
class_name ConsumableConfig
## Definición de ítem consumible de combate (vendaje, botiquín, placa de chaleco,
## casco balístico o caja de munición). Se usa con clic izquierdo cuando está
## seleccionado en el hotbar (ver `player/consumable_controller.gd`).

@export_enum("heal", "armor", "helmet", "ammo") var consumable_type: String = "heal"
@export var heal_amount: float = 0.0
@export var stops_bleeding: bool = false
@export var clears_leg_slow: bool = false
@export var armor_amount: float = 0.0
@export var helmet_amount: float = 0.0
@export var ammo_mags: int = 0
@export var use_cooldown: float = 0.9
@export var use_label: String = "Usar"
