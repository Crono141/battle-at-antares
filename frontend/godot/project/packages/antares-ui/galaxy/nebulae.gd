extends Node2D
## Nebulae: the closest zoom level's picture (STARBG.LBX), one picture pixel per map unit, from
## the nebula's top-left, as the legacy map places them at its closest zoom. Rendered look (owner,
## 2026-12-15, `galaxy.rendered`): the same pictures through nebula.gdshader (drifting wisps,
## glow, hot cores, twinkling stars inside).

const NEBULA_SHADER := preload("nebula.gdshader")

@onready var galaxy: Node2D = get_parent()

var _material: ShaderMaterial


func _process(_delta: float) -> void:
	var wanted: ShaderMaterial = null
	if galaxy.rendered:
		if _material == null:
			_material = ShaderMaterial.new()
			_material.shader = NEBULA_SHADER
		wanted = _material
	if material != wanted:
		material = wanted


func _draw() -> void:
	for nebula: Dictionary in galaxy.data.get("nebulae", []):
		galaxy.art.draw(self, "STARBG.LBX", int(nebula.sprite), 0, Vector2(float(nebula.x), float(nebula.y)), 1.0)
