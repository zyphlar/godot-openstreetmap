extends RefCounted

# Tells whether a browser hides what the graphics card can do, which some privacy settings do against fingerprinting

# WebGL 2 promises at least 16 textures, and protected browsers also return noise for pixels that a page reads
const CHECK = """(() => {
	const gl = document.createElement('canvas').getContext('webgl2');
	if (!gl) return false;
	const pixel = new Uint8Array(4);
	gl.clearColor(0.2, 0.4, 0.6, 1.0);
	gl.clear(gl.COLOR_BUFFER_BIT);
	gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
	const isNoisy = [51, 102, 153, 255].some((value, i) => Math.abs(value-pixel[i]) > 2);
	const isLimited = gl.getParameter(gl.MAX_TEXTURE_IMAGE_UNITS) < 16;
	const extension = gl.getExtension('WEBGL_lose_context');
	if (extension) extension.loseContext();
	return isNoisy || isLimited;
})()"""

# Godot prepares every shader for baked lightmaps together with all kinds of lights, which takes browsers seconds and never gets drawn
# Remove this from your game when it uses lightmaps
const SKIP_UNUSED_SHADERS = """(() => {
	const context = window.WebGL2RenderingContext;
	if (!context || context.skipsUnusedShaders) return;
	context.skipsUnusedShaders = true;
	const empty = '#version 300 es\\nprecision mediump float;\\nvoid main() {}';
	const shaderSource = context.prototype.shaderSource;
	context.prototype.shaderSource = function(shader, source) {
		const isUnused = source.includes('#ifndef DISABLE_LIGHTMAP') && !/^#define (DISABLE_LIGHTMAP|MODE_RENDER_DEPTH)/m.test(source);
		return shaderSource.call(this, shader, isUnused ? empty : source);
	};
})()"""

# Browsers can't show a picture that is larger than their biggest texture, and protected ones only allow 2048 pixels while they claim a doubled pixel density
# Godot multiplies the size of the window by the density, and this lowers it as far as needed. Returns the size of the biggest texture
const LIMIT_PICTURE = """(() => {
	if (window.biggestTexture) return window.biggestTexture;
	const gl = document.createElement('canvas').getContext('webgl2');
	if (!gl) return 0;
	const limit = Math.min(gl.getParameter(gl.MAX_TEXTURE_SIZE), gl.getParameter(gl.MAX_RENDERBUFFER_SIZE), ...gl.getParameter(gl.MAX_VIEWPORT_DIMS));
	const extension = gl.getExtension('WEBGL_lose_context');
	if (extension) extension.loseContext();
	let owner = window;
	while (owner && !Object.getOwnPropertyDescriptor(owner, 'devicePixelRatio')) owner = Object.getPrototypeOf(owner);
	const density = owner && Object.getOwnPropertyDescriptor(owner, 'devicePixelRatio').get;
	if (!density || !(limit > 0)) return 0;
	Object.defineProperty(window, 'devicePixelRatio', { configurable: true, get: () => Math.min(density.call(window) || 1, limit/Math.max(window.innerWidth, window.innerHeight, 1)) });
	window.biggestTexture = limit;
	return limit;
})()"""

static var is_protected = null

# Call this before anything gets drawn
static func skip_unused_shaders():
	if OS.has_feature("web"):
		JavaScriptBridge.eval(SKIP_UNUSED_SHADERS, true)

# Call this at the start and pass the main window, or pages stay black in browsers with small limits
static func limit_picture(window: Window):
	if !OS.has_feature("web"):
		return
	var limit = int(JavaScriptBridge.eval(LIMIT_PICTURE, true))
	if limit > 0 and limit < 4096:
		RenderingServer.directional_shadow_atlas_set_size(limit, true)
		window.positional_shadow_atlas_size = min(window.positional_shadow_atlas_size, limit)

static func hides_graphics() -> bool:
	if is_protected == null:
		is_protected = true if OS.has_feature("web") and JavaScriptBridge.eval(CHECK, true) else false
	return is_protected

# Some privacy settings turn sound off for all pages
static func has_sound() -> bool:
	return !OS.has_feature("web") or (true if JavaScriptBridge.eval("Boolean(window.AudioContext || window.webkitAudioContext)", true) else false)

# Browsers keep showing the version that they stored until all pages of an app are closed, and this reloads the page with the new one
static func update_app():
	if OS.has_feature("web") and JavaScriptBridge.pwa_needs_update():
		JavaScriptBridge.pwa_update()

# Pages that stay open for days only look for a new version when they're asked to
static func check_for_update():
	if OS.has_feature("web"):
		JavaScriptBridge.eval("if (navigator.serviceWorker) navigator.serviceWorker.getRegistration().then(r => r && r.update()).catch(() => {});", true)

# Phones and tablets have a finger as their main pointer, and this also knows tablets that claim to be computers
static func is_on_phone() -> bool:
	return OS.has_feature("web") and !JavaScriptBridge.eval("matchMedia('(hover: hover) and (pointer: fine)').matches", true)

static func get_host() -> String:
	return str(JavaScriptBridge.eval("location.hostname", true))

# Returns the part of the address that browsers use for settings of a whole site, such as example.com
static func get_site_domain() -> String:
	var labels = get_host().split(".")
	if labels[-1].is_valid_int() or labels.size() < 3:
		return ".".join(labels)
	var count = 3 if labels[-1].length() == 2 and labels[-2].length() <= 3 else 2
	return ".".join(labels.slice(-count))

# Returns the address of a file beside the web page
static func get_page_url(file: String) -> String:
	return str(JavaScriptBridge.eval("new URL(%s, location.href).href" % JSON.stringify(file), true))

# Saves a file in the download folder of the browser, and the game goes on meanwhile
static func download(url: String):
	JavaScriptBridge.eval("{ const link = document.createElement('a'); link.href = %s; link.download = ''; document.body.append(link); link.click(); link.remove(); }" % JSON.stringify(url), true)
