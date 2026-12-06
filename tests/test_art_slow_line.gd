extends SceneTree
## Card art over a slow or broken line: a picture that takes longer than the old 30 s total timeout still arrives, a
## stalled download is abandoned without blocking the source for other pictures, a refused connection pauses the source
## only briefly, and a card face asks again for a picture whose first load failed.
## Run it with node tests/run_art_slow_line.mjs, which starts the throttled server and sets ART_TEST_SERVER/ART_TEST_FILES.
const Face = preload("res://scripts/ui/card_face.gd")
var checks := 0
var failures := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures += 1; push_error(message)

func _initialize() -> void:
	call_deferred("run")

func _picture(seed: int, side: int) -> PackedByteArray:
	var image := Image.create(side, side, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new(); rng.seed = seed
	for y in side:
		for x in side: image.set_pixel(x, y, Color(rng.randf(), rng.randf(), rng.randf()))
	return image.save_png_to_buffer()

func _publish(bytes: PackedByteArray) -> String:
	var digest := HashingContext.new(); digest.start(HashingContext.HASH_SHA256); digest.update(bytes)
	var name := digest.finish().hex_encode()
	var file := FileAccess.open(OS.get_environment("ART_TEST_FILES").path_join(name + ".bin"), FileAccess.WRITE)
	file.store_buffer(bytes); file.close()
	return name

func _fresh_cache() -> void:
	CardArtCache.directory = "user://_test-art-slow-line"
	if DirAccess.dir_exists_absolute(CardArtCache.directory):
		for name in DirAccess.get_files_at(CardArtCache.directory): DirAccess.remove_absolute(ProjectSettings.globalize_path(CardArtCache.directory.path_join(name)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CardArtCache.directory))
	CardArtCache.textures.clear(); CardArtCache.failures.clear(); CardArtCache._skip_until.clear()

func run() -> void:
	var server := OS.get_environment("ART_TEST_SERVER")
	if server.is_empty():
		push_error("ART_TEST_SERVER is not set"); quit(1); return
	_fresh_cache()
	# 1. A 260 KB picture at 8 KB/s takes over 30 s: the old fixed timeout gave up on it, the stall timeout does not.
	var slow_id := _publish(_picture(1, 300))
	CardArtCache.remote_roots = [server + "/slow/"]
	var started := Time.get_ticks_msec()
	var texture: Texture2D = await CardArtCache.load_art(slow_id, self)
	var took := (Time.get_ticks_msec() - started) / 1000.0
	print("slow picture: %.1f s, %s" % [took, "loaded" if texture else "failed"])
	check(texture != null and took > 30.0, "A picture slower than 30 s on a slow line still loads (%.1f s)" % took)
	# 2. A download that stops moving is abandoned after stall_ms, and the source stays usable for other pictures.
	_fresh_cache()
	CardArtCache.stall_ms = 2000
	var stall_id := _publish(_picture(2, 120))
	CardArtCache.remote_roots = [server + "/stall/"]
	started = Time.get_ticks_msec()
	var stalled: PackedByteArray = await CardArtCache.download("data/art/" + stall_id + ".bin", 5 * 1024 * 1024, self)
	took = (Time.get_ticks_msec() - started) / 1000.0
	check(stalled.is_empty() and took < 6.0, "A stalled download is abandoned after the stall time (%.1f s)" % took)
	check(CardArtCache._skip_until.is_empty(), "A slow or stalled source is not skipped for the other pictures")
	CardArtCache.remote_roots = [server + "/fast/"]
	check(not (await CardArtCache.download("data/art/" + stall_id + ".bin", 5 * 1024 * 1024, self)).is_empty(), "The next picture from the same source downloads")
	# 3. A refused connection pauses the source briefly, not for five minutes.
	_fresh_cache()
	CardArtCache.remote_roots = ["http://127.0.0.1:1/"]
	var refused: PackedByteArray = await CardArtCache.download("data/art/" + stall_id + ".bin", 5 * 1024 * 1024, self)
	var pause := int(CardArtCache._skip_until.get("http://127.0.0.1:1/", 0)) - Time.get_ticks_msec()
	check(refused.is_empty() and pause > 0 and pause <= CardArtCache.unreachable_ms, "A refused source pauses for at most %d ms (%d)" % [CardArtCache.unreachable_ms, pause])
	# 4. A card face whose picture failed asks again and shows it once the line works.
	_fresh_cache()
	var retry_id := _publish(_picture(3, 100))
	Face.art_retry_seconds = [1.0, 1.0, 1.0]
	CardArtCache.remote_roots = ["http://127.0.0.1:1/"]
	var face := Face.new(); face.spec = {"name": "测试", "kind": "unit", "cost": 1, "attack": 1, "health": 1, "keywords": [], "abilities": []}
	face.size = Face.full_size(220); root.add_child(face)
	face.art_id = retry_id; face.refresh_art()
	await process_frame
	while CardArtCache.running.has(retry_id): await process_frame
	check(face.artwork == null, "The first attempt fails while the source refuses connections")
	CardArtCache.remote_roots = [server + "/fast/"]; CardArtCache._skip_until.clear(); CardArtCache.failures.clear()
	var waited := 0.0
	while face.artwork == null and waited < 6.0:
		await create_timer(0.25).timeout; waited += 0.25
	check(face.artwork != null, "The card asks again and shows the picture once the line works (%.1f s)" % waited)
	face.queue_free()
	_fresh_cache()
	print("ART SLOW LINE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
