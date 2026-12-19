@tool
extends EditorPlugin


var _settings_manager: Node
var _event_manager: Node

var _dock_instance: Control
var _timer_afk: Timer

var _main_screen: TabContainer = null

var _is_playing_scene: bool = false
var _load_failed: bool = false
var _debug: bool = false

var _sections: Dictionary = {}
var _today: String = ""


func _enter_tree():
	_settings_manager = preload("res://addons/project-time-tracker/settings_manager.gd").new()
	add_child(_settings_manager)	
	
	_debug = ProjectSettings.get_setting(PTTSettingsManager.DEBUG_ENABLED)
	
	_event_manager = preload("res://addons/project-time-tracker/events_manager.gd").new()
	add_child(_event_manager)	
	
	_timer_afk = Timer.new()
	_timer_afk.wait_time = ProjectSettings.get_setting(PTTSettingsManager.AFK_TIMER)
	_timer_afk.one_shot = true
	add_child(_timer_afk)	
	
	_dock_instance = preload("res://addons/project-time-tracker/tracker_dock.tscn").instantiate()
	_dock_instance.name = "Project Time Tracker"
	add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_BL, _dock_instance)
	
	_load_sections()
	

func _exit_tree():
	_save_external_data()	# https://github.com/godotengine/godot/issues/118929
	remove_control_from_docks(_dock_instance)
	_dock_instance.queue_free()


func _ready() -> void:
	# If project parameters have changed maybe they're ours.
	ProjectSettings.settings_changed.connect(
	func():
		_debug = ProjectSettings.get_setting(PTTSettingsManager.DEBUG_ENABLED)
		_timer_afk.wait_time = ProjectSettings.get_setting(PTTSettingsManager.AFK_TIMER)
		_main_screen = null
	)
	
	# Signal from 2D, 3D, Script, Game, etc. workspace
	main_screen_changed.connect(
		func(screen_name):
			if _debug : print("Project time tracker:"," main_screen_changed ", screen_name)
			
			_dock_instance.set_tracked_section(screen_name)
	)
	
	# Signal from Godot focused windows
	_event_manager.on_focused_window.connect(
		func(window_name):
			if _debug : print("Project time tracker:"," on_focused_window ", window_name)
			
			# Main Godot window
			if window_name == ProjectSettings.get_setting("application/config/name"):
				_dock_instance.set_tracked_section(_get_main_screen_button_is_pressed() )
				_timer_afk.start()
				
			# Floating main screen dock (Script, 2D, 3D, Game...)
			elif window_name.ends_with(" - Godot Engine"):
				_dock_instance.set_tracked_section(window_name.trim_suffix(" - Godot Engine"))
				_timer_afk.start()
			
			# The floating game window is outside the Godot windows scope
			elif window_name == "External" and _is_playing_scene:
				_dock_instance.set_tracked_section("Game")
				_timer_afk.stop()

			# Maybe an external editor
			elif window_name == "External" and not _is_playing_scene:
				_dock_instance.set_tracked_section("External")
				_timer_afk.stop()
	)
	
	# Signal from project or scene running
	_event_manager.on_playing_scene.connect(
		func():
			if _debug : print("Project time tracker:"," on_playing_scene ")
			
			_dock_instance.set_tracked_section("Game")
			_is_playing_scene = true
	)
	
	# Signal from project or scene stopping
	_event_manager.on_stopping_scene.connect(
		func():
			if _debug : print("Project time tracker:"," on_stopping_scene ")
			
			_is_playing_scene = false
	)
	
	# Signal from AFK timer
	_timer_afk.timeout.connect(
		func():
			if _debug : print("Project time tracker:"," timeout ")
			
			if ProjectSettings.get_setting(PTTSettingsManager.AFK_USE_AFK):
				_dock_instance.subtract_to_current_section(ProjectSettings.get_setting(PTTSettingsManager.AFK_TIMER))
				_dock_instance.set_tracked_section("AFK")
	)
	
	_timer_afk.start()



# #######################################
# Editor pluging methods
# #######################################
func _make_visible(visible):
	if _dock_instance:
		_dock_instance.visible = visible


func _save_external_data():
	_store_sections()
	
	if ProjectSettings.get_setting(PTTSettingsManager.LOG_JOURNAL_ENABLED):
		_store_log_journal()


func _get_plugin_icon():
	return preload("res://addons/project-time-tracker/icon.png")



# #######################################
# Private methods
# #######################################
func _load_sections() -> void:
	if _debug : print("Project time tracker:"," _load_sections()")
	
	var path = _save_file_path()
	
	if (!FileAccess.file_exists(path)):
		return
	
	var file = FileAccess.open(path, FileAccess.READ)
	var error = FileAccess.get_open_error()
	if (error != OK):
		printerr("Project Time Tracker : Failed to open file '" + path + "' for reading (Error " + str(error) + ")")
		return
	
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or typeof(json.data) != TYPE_DICTIONARY:
		printerr("Project Time Tracker: Parse error " + json.get_error_message() + " at line " + str(json.get_error_line()) )
		_load_failed = true

		return
		
	var parse_result: Dictionary = json.data
	
	# Update v2.X.X -> v3.0.X
	_sections.erase("Editor")
	if _sections.has("AssetLib"):
		_sections["Asset Store"] = _sections["AssetLib"]
		_sections.erase("AssetLib")
	
	_today = Time.get_date_string_from_system()
	
	# Update v3.0.X -> v3.1.X
	if not _sections.has("Global"):
		_dock_instance.restore_tracked_sections(_sections)
		_sections.clear()
		return
	
	# Same day
	if _sections.has(_today):
		_dock_instance.restore_tracked_sections(_sections["Global"], _sections[_today])
	# New day
	else:
		_dock_instance.restore_tracked_sections(_sections["Global"])


func _store_sections() -> void:
	if _debug : print("Project time tracker:"," _store_sections()")
	
	if _load_failed:
		return
		
	var tracked_sections = _dock_instance.get_tracked_sections()
	_sections["Global"] = tracked_sections["Global"]
	_sections[_today] = tracked_sections["Today"]
	
	var stored_string = JSON.stringify(_sections, "  ")
	var path = _save_file_path()
	
	var file = FileAccess.open(path, FileAccess.WRITE)
	var error = FileAccess.get_open_error()
	if (error != OK):
		printerr("Failed to open file '" + path + "' for writing (Error " + str(error) + ")")
		return
	
	file.store_string(stored_string)
	error = file.get_error()
	if (error != OK):
		printerr("Failed to store tracked sections (Error " + str(error) + ")")
	
	file.close()


func _store_log_journal() -> void:
	if _debug : print("Project time tracker:"," _store_log_journal()")
	
	var tracked_sections: Dictionary = _dock_instance.get_tracked_sections()["Today"]

	var log: String = _today
	for section in tracked_sections:
		log += " - " + section + ": " + Time.get_time_string_from_unix_time(tracked_sections[section])
	
	var path = _log_journal_file_path()
	var lines: PackedStringArray = []

	#  If the file exists, reads all entries in the log
	if FileAccess.file_exists(path):
		var file = FileAccess.open(path, FileAccess.READ)
		lines = file.get_as_text().split("\n")
		file.close()
		
		# Deletes the last line of the file if is ""
		if lines.size() > 0 and lines[-1] == "":
			lines.remove_at(lines.size() - 1)
	
	# Replaces the log entry if the date already exists, or adds it if it does not
	if lines.size() > 0 and lines[-1].begins_with(Time.get_date_string_from_system() ):
		lines[-1] = log
	else:
		lines.append(log)

	# Writes all log entries
	var file = FileAccess.open(path, FileAccess.WRITE)
	for line in lines:
		file.store_line(line)
	file.close()

	
func _save_file_path() -> String:
	var path: String
	match ProjectSettings.get_setting(PTTSettingsManager.SAVE_FILE_LOCATION):
		"Project (res://)":
			path = "res://"
		"User data (user://)":
			path = "user://"
		"Custom":
			path = ProjectSettings.get_setting(PTTSettingsManager.SAVE_FILE_CUSTOM_LOCATION) + "/"
			
	path += ProjectSettings.get_setting(PTTSettingsManager.SAVE_FILE_NAME)
	path += ".json"
	
	if _debug : print("Project time tracker:"," _save_file_path() ", path)
	return path


func _log_journal_file_path() -> String:
	var path: String
	match ProjectSettings.get_setting(PTTSettingsManager.LOG_JOURNAL_FILE_LOCATION):
		"Project (res://)":
			path = "res://"
		"User data (user://)":
			path = "user://"
		"Custom":
			path = ProjectSettings.get_setting(PTTSettingsManager.LOG_JOURNAL_FILE_CUSTOM_LOCATION) + "/"
			
	path += ProjectSettings.get_setting(PTTSettingsManager.LOG_JOURNAL_FILE_NAME)
	path += ".txt"
	
	if _debug : print("Project time tracker:"," _log_journal_file_path() ", path)
	return path


# Which button on the main screen (2D, 3D, script, etc.) is being pressed
func _get_main_screen_button_is_pressed() -> String:
	if _main_screen == null or not is_instance_valid(_main_screen):
		_main_screen = _find_main_screen()
		
	if _main_screen == null:
		return ""

	var dock: Control = _main_screen.get_current_tab_control()
	if dock:
		return String(dock.name)
	else:
		return ""


func _find_main_screen() -> TabContainer:
	var base: Control = EditorInterface.get_base_control()
	var found = base.find_children("*", "EditorMainScreen", true, false) #No owner for the editor node
	
	if found.is_empty():
		return null
		
	return found[0] as TabContainer
