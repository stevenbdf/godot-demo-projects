extends Control

var effect: AudioEffect
var recording: AudioStreamWAV

var stereo := true
var mix_rate := 44100  # This is the default mix rate on recordings.
var format := AudioStreamWAV.FORMAT_16_BITS  # This is the default format on recordings.

# Vapi configuration - replace with your actual values
var vapi_api_key := "7776c1d9-9282-4bf3-b2a1-dd0a7b85d214"
var vapi_assistant_id := "8b7a5d45-04ca-414e-912b-2ab35bcc315f"
var http_request: HTTPRequest
var websocket: WebSocketPeer
var websocket_url: String = ""
var is_websocket_connected: bool = false
var last_audio_size: int = 0  # Track how much audio we've already sent
var vapi_audio_player: AudioStreamPlayer
var incoming_audio_buffer: PackedByteArray = PackedByteArray()
var audio_stream_generator: AudioStreamGenerator
var audio_stream_playback: AudioStreamGeneratorPlayback
var is_streaming_vapi_audio: bool = false


func _ready() -> void:
	var idx := AudioServer.get_bus_index("Record")
	effect = AudioServer.get_bus_effect(idx, 0)
	
	# Initialize HTTPRequest node for Vapi API calls
	http_request = HTTPRequest.new()
	add_child(http_request)
	http_request.request_completed.connect(_on_vapi_request_completed)
	
	# Initialize WebSocket
	websocket = WebSocketPeer.new()
	
	# Initialize Vapi audio player with continuous streaming
	audio_stream_generator = AudioStreamGenerator.new()
	audio_stream_generator.mix_rate = mix_rate
	audio_stream_generator.buffer_length = 1.0  # 1 second buffer for smooth playback
	
	vapi_audio_player = AudioStreamPlayer.new()
	add_child(vapi_audio_player)
	vapi_audio_player.stream = audio_stream_generator
	vapi_audio_player.volume_db = 0.0  # Normal volume


func _process(_delta: float) -> void:
	# Handle websocket updates
	if websocket:
		websocket.poll()
		
		var state: WebSocketPeer.State = websocket.get_ready_state()
		
		# Debug: Print state changes
		if state != WebSocketPeer.STATE_OPEN and is_websocket_connected:
			print("DEBUG: WebSocket state changed from OPEN to: ", state)
		
		if state == WebSocketPeer.STATE_OPEN and not is_websocket_connected:
			is_websocket_connected = true
			print("WebSocket connected successfully!")
			print("DEBUG: WebSocket state is now OPEN")
			$Status.text = "Status: Recording... WebSocket connected"
		elif state == WebSocketPeer.STATE_CLOSED and is_websocket_connected:
			is_websocket_connected = false
			print("WebSocket connection closed")
			print("DEBUG: WebSocket state is now CLOSED")
			$Status.text = "Status: WebSocket disconnected"
		elif state == WebSocketPeer.STATE_CONNECTING:
			print("DEBUG: WebSocket is still connecting...")
		
		# Handle incoming messages from Vapi
		if is_websocket_connected:
			while websocket.get_available_packet_count() > 0:
				var packet: PackedByteArray = websocket.get_packet()
				if packet.size() > 0:
					print("DEBUG: Received ", packet.size(), " bytes from Vapi")
					handle_incoming_audio(packet)
		
		# Send audio data if connected and recording
		if is_websocket_connected and effect.is_recording_active():
			send_audio_to_websocket()


func _on_record_button_pressed() -> void:
	if effect.is_recording_active():
		recording = effect.get_recording()
		$PlayButton.disabled = false
		$SaveButton.disabled = false
		effect.set_recording_active(false)
		recording.set_mix_rate(mix_rate)
		recording.set_format(format)
		recording.set_stereo(stereo)
		$RecordButton.text = "Record"
		$Status.text = ""
		
		# Close websocket connection when stopping recording
		if is_websocket_connected:
			websocket.close()
			is_websocket_connected = false
			print("WebSocket connection closed")
		
		# Reset audio tracking and stop Vapi audio stream
		last_audio_size = 0
		incoming_audio_buffer.clear()
		stop_vapi_audio_stream()
	else:
		$PlayButton.disabled = true
		$SaveButton.disabled = true
		effect.set_recording_active(true)
		$RecordButton.text = "Stop"
		$Status.text = "Status: Recording..."
		
		# Reset audio tracking for new recording
		last_audio_size = 0
		
		# Make Vapi API call to create a call
		call_vapi_api()


func _on_play_button_pressed() -> void:
	print_rich("\n[b]Playing recording:[/b] %s" % recording)
	print_rich("[b]Format:[/b] %s" % ("8-bit uncompressed" if recording.format == 0 else "16-bit uncompressed" if recording.format == 1 else "IMA ADPCM compressed"))
	print_rich("[b]Mix rate:[/b] %s Hz" % recording.mix_rate)
	print_rich("[b]Stereo:[/b] %s" % ("Yes" if recording.stereo else "No"))
	var data := recording.get_data()
	print_rich("[b]Size:[/b] %s bytes" % data.size())
	$AudioStreamPlayer.stream = recording
	$AudioStreamPlayer.play()


func _on_play_music_pressed() -> void:
	if $AudioStreamPlayer2.playing:
		$AudioStreamPlayer2.stop()
		$PlayMusic.text = "Play Music"
	else:
		$AudioStreamPlayer2.play()
		$PlayMusic.text = "Stop Music"


func _on_save_button_pressed() -> void:
	var save_path: String = $SaveButton/Filename.text
	recording.save_to_wav(save_path)
	$Status.text = "Status: Saved WAV file to: %s\n(%s)" % [save_path, ProjectSettings.globalize_path(save_path)]


func _on_mix_rate_option_button_item_selected(index: int) -> void:
	match index:
		0:
			mix_rate = 11025
		1:
			mix_rate = 16000
		2:
			mix_rate = 22050
		3:
			mix_rate = 32000
		4:
			mix_rate = 44100
		5:
			mix_rate = 48000
	if recording != null:
		recording.set_mix_rate(mix_rate)


func _on_format_option_button_item_selected(index: int) -> void:
	match index:
		0:
			format = AudioStreamWAV.FORMAT_8_BITS
		1:
			format = AudioStreamWAV.FORMAT_16_BITS
		2:
			format = AudioStreamWAV.FORMAT_IMA_ADPCM
	if recording != null:
		recording.set_format(format)


func _on_stereo_check_button_toggled(button_pressed: bool) -> void:
	stereo = button_pressed
	if recording != null:
		recording.set_stereo(stereo)


func _on_open_user_folder_button_pressed() -> void:
	OS.shell_open(ProjectSettings.globalize_path("user://"))


func call_vapi_api() -> void:
	# Check if API key and assistant ID are configured
	if vapi_api_key == "YOUR_API_KEY" or vapi_assistant_id == "YOUR_ASSISTANT_ID":
		print("Please configure your Vapi API key and assistant ID in the script")
		$Status.text = "Status: Please configure Vapi credentials"
		return
	
	# Prepare the request payload
	var payload: Dictionary = {
		"assistantId": vapi_assistant_id,
		"transport": {
			"provider": "vapi.websocket",
			"audioFormat": {
				"format": "pcm_s16le",
				"container": "raw",
				"sampleRate": mix_rate
			}
		}
	}
	
	# Convert payload to JSON
	var json_string: String = JSON.stringify(payload)
	
	# Prepare headers
	var headers: Array[String] = [
		"Authorization: Bearer " + vapi_api_key,
		"Content-Type: application/json"
	]
	
	# Make the POST request
	print("Making Vapi API call...")
	var error: Error = http_request.request("https://api.vapi.ai/call", headers, HTTPClient.METHOD_POST, json_string)
	
	if error != OK:
		print("Failed to make request: ", error)
		$Status.text = "Status: Failed to make API request"


func _on_vapi_request_completed(_result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	print("Vapi API Response:")
	print("Response code: ", response_code)
	
	if response_code == 200 or response_code == 201:
		# Parse the JSON response
		var json: JSON = JSON.new()
		var parse_result: Error = json.parse(body.get_string_from_utf8())
		
		if parse_result == OK:
			var response_data: Variant = json.data
			print("Response data: ", response_data)
			
			# Extract and connect to the websocket URL
			if response_data.has("transport") and response_data["transport"].has("websocketCallUrl"):
				websocket_url = response_data["transport"]["websocketCallUrl"]
				print("WebSocket URL: ", websocket_url)
				$Status.text = "Status: Recording... Connecting to WebSocket"
				
				print("DEBUG: Attempting to connect to WebSocket...")
				print("DEBUG: WebSocket state before connect: ", websocket.get_ready_state())
				
				# Connect to the websocket
				var error: Error = websocket.connect_to_url(websocket_url)
				print("DEBUG: connect_to_url() returned error code: ", error)
				
				if error != OK:
					print("Failed to connect to WebSocket: ", error)
					$Status.text = "Status: Recording... (WebSocket connection failed)"
				else:
					print("DEBUG: WebSocket connection initiated successfully")
					print("DEBUG: WebSocket state after connect: ", websocket.get_ready_state())
			else:
				print("WebSocket URL not found in response")
				$Status.text = "Status: Recording... (WebSocket URL not found)"
		else:
			print("Failed to parse JSON response")
			$Status.text = "Status: Recording... (Failed to parse response)"
	else:
		print("API request failed with code: ", response_code)
		print("Response body: ", body.get_string_from_utf8())
		$Status.text = "Status: Recording... (API request failed)"


func send_audio_to_websocket() -> void:
	if not is_websocket_connected or not effect.is_recording_active():
		return
	
	# Check websocket state before sending
	var current_state: WebSocketPeer.State = websocket.get_ready_state()
	if current_state != WebSocketPeer.STATE_OPEN:
		print("DEBUG: WebSocket not in OPEN state, cannot send data")
		return
	
	# Get the current recording to access real-time audio data
	var current_recording: AudioStreamWAV = effect.get_recording()
	if not current_recording:
		return
	
	# Get the raw PCM data
	var audio_data: PackedByteArray = current_recording.get_data()
	var current_size: int = audio_data.size()
	
	# Only send new audio data (data that we haven't sent yet)
	if current_size > last_audio_size:
		# Extract only the new audio data since last send
		var new_data_size: int = current_size - last_audio_size
		var new_audio_data: PackedByteArray = audio_data.slice(last_audio_size, current_size)
		
		# Convert stereo to mono (16-bit samples, so 4 bytes per stereo sample)
		if stereo:
			new_audio_data = convert_stereo_to_mono(new_audio_data)
		
		print("DEBUG: Total audio size: ", current_size, " bytes, New data: ", new_data_size, " bytes")
		
		# Send in smaller chunks to avoid overwhelming the websocket
		var chunk_size: int = 4096  # 4KB chunks
		var bytes_sent: int = 0
		
		while bytes_sent < new_audio_data.size():
			var chunk_end: int = min(bytes_sent + chunk_size, new_audio_data.size())
			var chunk: PackedByteArray = new_audio_data.slice(bytes_sent, chunk_end)
			
			var error: Error = websocket.send(chunk, WebSocketPeer.WRITE_MODE_BINARY)
			if error != OK:
				print("Failed to send audio chunk: ", error, " (chunk size: ", chunk.size(), " bytes)")
				return  # Stop sending if we get an error
			else:
				print("Sent chunk: ", chunk.size(), " bytes")
			
			bytes_sent += chunk.size()
		
		# Update our tracking of how much we've sent
		last_audio_size = current_size
		print("DEBUG: Successfully sent ", new_data_size, " bytes of new audio data")
	
	# Note: We no longer clear the recording buffer since we're tracking position


func convert_stereo_to_mono(stereo_data: PackedByteArray) -> PackedByteArray:
	# Convert 16-bit stereo PCM to mono by averaging left and right channels
	var mono_data: PackedByteArray = PackedByteArray()
	
	# Each sample is 4 bytes total: 2 bytes left channel + 2 bytes right channel
	for i in range(0, stereo_data.size(), 4):
		if i + 3 < stereo_data.size():
			# Read left channel (16-bit signed, little-endian)
			var left: int = stereo_data[i] | (stereo_data[i + 1] << 8)
			if left >= 32768:
				left -= 65536  # Convert to signed
			
			# Read right channel (16-bit signed, little-endian)  
			var right: int = stereo_data[i + 2] | (stereo_data[i + 3] << 8)
			if right >= 32768:
				right -= 65536  # Convert to signed
			
			# Average the channels
			var mono_sample: int = int((left + right) / 2.0)
			
			# Convert back to unsigned for byte array
			if mono_sample < 0:
				mono_sample += 65536
			
			# Write mono sample (16-bit little-endian)
			mono_data.append(mono_sample & 0xFF)
			mono_data.append((mono_sample >> 8) & 0xFF)
	
	return mono_data


func handle_incoming_audio(audio_data: PackedByteArray) -> void:
	# Start continuous streaming if not already started
	if not is_streaming_vapi_audio:
		start_vapi_audio_stream()
	
	# Convert incoming PCM data to audio samples and push to stream
	push_audio_to_continuous_stream(audio_data)


func start_vapi_audio_stream() -> void:
	if not is_streaming_vapi_audio:
		vapi_audio_player.play()
		audio_stream_playback = vapi_audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
		is_streaming_vapi_audio = true
		print("DEBUG: Started continuous Vapi audio stream")


func push_audio_to_continuous_stream(audio_data: PackedByteArray) -> void:
	if not audio_stream_playback or not is_streaming_vapi_audio:
		return
	
	# Convert 16-bit PCM bytes to float samples
	var samples: PackedFloat32Array = PackedFloat32Array()
	
	# Each sample is 2 bytes (16-bit mono)
	for i in range(0, audio_data.size(), 2):
		if i + 1 < audio_data.size():
			# Read 16-bit signed sample (little-endian)
			var sample_int: int = audio_data[i] | (audio_data[i + 1] << 8)
			if sample_int >= 32768:
				sample_int -= 65536  # Convert to signed
			
			# Convert to float (-1.0 to 1.0)
			var sample_float: float = sample_int / 32768.0
			samples.append(sample_float)
	
	# Push samples to the continuous audio stream
	if samples.size() > 0:
		# Check available buffer space
		var available_frames: int = audio_stream_playback.get_frames_available()
		var samples_to_push: int = min(samples.size(), available_frames)
		
		if samples_to_push > 0:
			# Push samples as stereo frames (mono source, duplicate to both channels)
			for i in range(samples_to_push):
				audio_stream_playback.push_frame(Vector2(samples[i], samples[i]))
			
			print("DEBUG: Pushed ", samples_to_push, " samples to continuous stream (", audio_data.size(), " bytes)")
		else:
			print("DEBUG: Audio stream buffer full, dropping ", samples.size(), " samples")


func stop_vapi_audio_stream() -> void:
	if is_streaming_vapi_audio:
		vapi_audio_player.stop()
		is_streaming_vapi_audio = false
		audio_stream_playback = null
		print("DEBUG: Stopped continuous Vapi audio stream")
