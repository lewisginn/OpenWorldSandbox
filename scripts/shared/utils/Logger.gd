## Logger.gd
## Centralised logging with level filtering, file output, and source tagging.
## Autoload name: Logger
## Usage: Logger.info("WorldManager", "Chunk loaded at %v" % chunk_pos)
extends Node

enum Level { DEBUG = 0, INFO = 1, WARN = 2, ERROR = 3 }

# ─── Config ────────────────────────────────────────────────────────────────────
var current_level : int  = Level.DEBUG
var write_to_file : bool = true
var _log_file     : FileAccess = null
var _log_path     : String = ""

# ─── Level labels and terminal colours ─────────────────────────────────────────
const _LABELS := { 0: "DBG", 1: "INF", 2: "WRN", 3: "ERR" }
const _COLORS := { 0: "\u001b[37m", 1: "\u001b[32m", 2: "\u001b[33m", 3: "\u001b[31m" }
const _RESET  := "\u001b[0m"

# ───────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	if write_to_file:
		_open_log_file()

# ─── Public API ────────────────────────────────────────────────────────────────

func debug(source: String, msg: String) -> void:
	_log(Level.DEBUG, source, msg)

func info(source: String, msg: String) -> void:
	_log(Level.INFO, source, msg)

func warn(source: String, msg: String) -> void:
	_log(Level.WARN, source, msg)

func error(source: String, msg: String) -> void:
	_log(Level.ERROR, source, msg)

# ─── Internal ──────────────────────────────────────────────────────────────────

func _log(level: int, source: String, msg: String) -> void:
	if level < current_level:
		return

	var timestamp : String = Time.get_datetime_string_from_system(false, true)
	var label     : String = _LABELS.get(level, "???")
	var line      : String = "[%s][%s][%s] %s" % [timestamp, label, source, msg]

	# Coloured console output (stripped in release builds)
	if OS.is_debug_build():
		var color : String = _COLORS.get(level, "")
		print(color + line + _RESET)
	else:
		print(line)

	# File output
	if write_to_file and _log_file:
		_log_file.store_line(line)

func _open_log_file() -> void:
	DirAccess.make_dir_recursive_absolute(Constants.LOGS_DIR)
	var date := Time.get_date_string_from_system()
	_log_path  = Constants.LOGS_DIR + "game_%s.log" % date
	_log_file  = FileAccess.open(_log_path, FileAccess.WRITE)
	if not _log_file:
		push_warning("Logger: Could not open log file at %s" % _log_path)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_CRASH:
		if _log_file:
			_log_file.close()
