extends Label
## A label whose tooltip wraps: long help text breaks into lines at most MAX_TIP_WIDTH wide (and
## never wider than the window), instead of running off the window's edge in one line.

const MAX_TIP_WIDTH := 460.0


func _make_custom_tooltip(for_text: String) -> Object:
	if for_text.is_empty():
		return null
	var font := get_theme_font("font", "TooltipLabel")
	var font_size := get_theme_font_size("font_size", "TooltipLabel")
	var width := minf(MAX_TIP_WIDTH, get_viewport_rect().size.x - 40.0)
	var lines: PackedStringArray = []
	for paragraph in for_text.split("\n"):
		var para := TextParagraph.new()
		para.add_string(paragraph, font, font_size)
		para.width = width
		para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
		for i in para.get_line_count():
			var span := para.get_line_range(i)
			lines.append(paragraph.substr(span.x, span.y - span.x).strip_edges())
	var tip := Label.new()
	tip.theme_type_variation = &"TooltipLabel"
	tip.text = "\n".join(lines)
	return tip
