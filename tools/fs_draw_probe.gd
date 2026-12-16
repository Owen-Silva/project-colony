extends SceneTree
## fs-draw (measuring only): does this engine build support canvas_item instance uniforms?
func _initialize() -> void:
	print("PROBE has_set_isp=", ClassDB.class_has_method("CanvasItem", "set_instance_shader_parameter"))
	print("PROBE has_geom_isp=", ClassDB.class_has_method("GeometryInstance3D", "set_instance_shader_parameter"))
	var sh := Shader.new()
	sh.code = "shader_type canvas_item;\ninstance uniform int crest = 0;\nvoid fragment() { COLOR.r = float(crest); }\n"
	print("PROBE uniforms=", sh.get_shader_uniform_list(true))
	quit()
