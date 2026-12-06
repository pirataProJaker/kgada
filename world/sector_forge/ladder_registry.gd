class_name LadderRegistry
extends RefCounted
## Registro estático de escaleras de mano (verticales) generadas por las recetas del ObjectEngine.
## Las recetas llaman `LadderRegistry.add(transform_local_a_mundo, centro_local, tamaño)` y
## `SectorForgeTacticalLayer` crea un `LadderZone` (Area3D) por cada entrada tras `engine.commit()`.

static var zones: Array[Dictionary] = []


static func clear() -> void:
	zones.clear()


## `base_t`: transform de la estructura; `local_center`/`size`: caja de trepado en espacio local de la estructura.
static func add(base_t: Transform3D, local_center: Vector3, size: Vector3) -> void:
	zones.append({
		"transform": base_t * Transform3D(Basis.IDENTITY, local_center),
		"size": size,
	})
