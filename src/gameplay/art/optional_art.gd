extends RefCounted
## 贴图允许缺省。玩法和编辑器加载不依赖原画文件。

static var markers: Dictionary[Color, Texture2D] = {}


static func texture(path: String) -> Texture2D:
	if not path.is_empty() and ResourceLoader.exists(path, "Texture2D"):
		return load(path) as Texture2D
	return null


static func marker(color: Color) -> Texture2D:
	if not markers.has(color):
		var pixels := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
		pixels.fill(Color.TRANSPARENT)
		pixels.fill_rect(Rect2i(2, 1, 12, 14), color.darkened(0.5))
		pixels.fill_rect(Rect2i(3, 2, 10, 11), color)
		markers[color] = ImageTexture.create_from_image(pixels)
	return markers[color]
