extends Spatial

func play_easter_egg_audio(hit = null):
	if not hit:
		return

	var audio = hit.get_node_or_null("AudioStreamPlayer3D")
	if not audio or not audio.stream:
		return

	audio.stop()
	audio.play(0.16)
