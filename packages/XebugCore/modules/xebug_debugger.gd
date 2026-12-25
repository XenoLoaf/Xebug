## Core debug-tooling module: debug properties, watch expressions, polling
## watchpoints, logpoints, and breakpoint management.
##
## Everything here works on stock Godot. Capabilities that require engine
## support (true stepping, conditional breakpoints, data watchpoints) are
## reported as unavailable and are provided by the engine-aware tier.
class_name XebugDebugger
extends XebugModule

const STORE_PATH: String = "user://xebug/debug_profile.json"
const POLL_INTERVAL: float = 0.25
const STORE_SCHEMA_VERSION: int = 1
const MAX_NATIVE_WATCHES: int = 64
const UNSAFE_TOKENS: Array = [
	"load", "preload", "OS", "FileAccess", "DirAccess", "ResourceLoader",
	"ClassDB", "Engine", "DisplayServer", "Input", "ProjectSettings",
	"JavaScriptBridge",
]

var _watch_store: XebugWatchStore = XebugWatchStore.new()
var _breakpoint_store: XebugBreakpointStore = XebugBreakpointStore.new()
var _poll_accum: float = 0.0
var _poll_forced: bool = false
var _ui_overlay: XebugDebugOverlay = null
var _pump_refresh_accum: int = 0


func _init() -> void:
	module_name = "XebugDebugger"
	module_version = "0.1.0"
	module_author = "XenoLoaf"
	module_description = "Debug properties, watch expressions, logpoints, and breakpoint management."


func _register_commands() -> void:
	register_command("xebug.capabilities", Callable(self, "_cmd_capabilities"),
		"Lists the debug capabilities available in this build.", "xebug.capabilities")
	register_command("dbg.session", Callable(self, "_cmd_session"),
		"Shows the current debug session state.", "dbg.session")
	register_command("dbg.eval", Callable(self, "_cmd_eval"),
		"Evaluates a GDScript expression, optionally against a node.", "dbg.eval <expression> [--on <node_path>]")
	register_command("dbg.watch.add", Callable(self, "_cmd_watch_add"),
		"Adds a persistent watch expression.", "dbg.watch.add <expression> [label] [--on <node_path>] [--when <condition>] [--log <message>]")
	register_command("dbg.watch.list", Callable(self, "_cmd_watch_list"),
		"Lists persistent watches.", "dbg.watch.list")
	register_command("dbg.watch.remove", Callable(self, "_cmd_watch_remove"),
		"Removes a watch by id or label.", "dbg.watch.remove <id|label>")
	register_command("dbg.watch.clear", Callable(self, "_cmd_watch_clear"),
		"Removes all watches.", "dbg.watch.clear")
	register_command("dbg.watch.eval", Callable(self, "_cmd_watch_eval"),
		"Evaluates all enabled watches now.", "dbg.watch.eval")
	register_command("dbg.watch.poll", Callable(self, "_cmd_watch_poll"),
		"Turns polling on or off (on = poll even when the console is hidden).", "dbg.watch.poll <on|off>")
	register_command("watch.property", Callable(self, "_cmd_watch_property"),
		"Watches a node property and reports changes.", "watch.property <node_path> <property> [--when <condition>] [--log <message>]")
	register_command("log.point", Callable(self, "_cmd_log_point"),
		"Logs an expression's value without pausing.", "log.point <expression> [label] [--on <node_path>] [--when <condition>]")
	register_command("break.list", Callable(self, "_cmd_break_list"),
		"Lists managed breakpoints.", "break.list")
	register_command("break.set", Callable(self, "_cmd_break_set"),
		"Adds a breakpoint (line applied; condition/hit/log stored for advanced backends).",
		"break.set <source> <line> [--condition <expr>] [--hit <n>] [--log <message>] [--group <name>]")
	register_command("break.remove", Callable(self, "_cmd_break_remove"),
		"Removes a breakpoint by id or source:line.", "break.remove <id|source:line>")
	register_command("break.clear", Callable(self, "_cmd_break_clear"),
		"Removes all managed breakpoints.", "break.clear")
	register_command("break.enable", Callable(self, "_cmd_break_enable"),
		"Enables a breakpoint by id.", "break.enable <id>")
	register_command("break.disable", Callable(self, "_cmd_break_disable"),
		"Disables a breakpoint by id.", "break.disable <id>")
	register_command("break.status", Callable(self, "_cmd_break_status"),
		"Shows breakpoint backend status.", "break.status")
	register_command("debug.status", Callable(self, "_cmd_debug_status"),
		"Shows the engine debugger stepping state.", "debug.status")
	register_command("debug.pause", Callable(self, "_cmd_debug_pause"),
		"Enters the engine debug loop (requires an attached editor debugger).", "debug.pause")
	register_command("debug.resume", Callable(self, "_cmd_debug_resume"),
		"Clears stepping state so execution continues to the next breakpoint.", "debug.resume")
	register_command("debug.step_in", Callable(self, "_cmd_debug_step_in"),
		"Arms step-into for the next line (editor resumes a paused frame).", "debug.step_in")
	register_command("debug.step_over", Callable(self, "_cmd_debug_step_over"),
		"Arms step-over for the next line (editor resumes a paused frame).", "debug.step_over")
	register_command("debug.step_out", Callable(self, "_cmd_debug_step_out"),
		"Arms step-out for the next line (editor resumes a paused frame).", "debug.step_out")
	register_command("debug.run_to", Callable(self, "_cmd_debug_run_to"),
		"Runs until the given source line, then pauses.", "debug.run_to <source> <line>")
	register_command("debug.stack", Callable(self, "_cmd_debug_stack"),
		"Lists the paused call stack.", "debug.stack")
	register_command("debug.locals", Callable(self, "_cmd_debug_locals"),
		"Lists locals for a paused frame.", "debug.locals [frame]")
	register_command("debug.members", Callable(self, "_cmd_debug_members"),
		"Lists member variables for a paused frame.", "debug.members [frame]")
	register_command("debug.globals", Callable(self, "_cmd_debug_globals"),
		"Lists globals for a paused frame.", "debug.globals [frame]")
	register_command("debug.eval_frame", Callable(self, "_cmd_debug_eval_frame"),
		"Evaluates an expression in a paused frame.", "debug.eval_frame <expression> [frame]")
	register_command("debug.watch.add", Callable(self, "_cmd_debug_watch_add"),
		"Adds a native line watchpoint.", "debug.watch.add <expression> [--break]")
	register_command("debug.watch.list", Callable(self, "_cmd_debug_watch_list"),
		"Lists native watchpoints.", "debug.watch.list")
	register_command("debug.watch.remove", Callable(self, "_cmd_debug_watch_remove"),
		"Removes a native watchpoint by id.", "debug.watch.remove <id>")
	register_command("debug.watch.clear", Callable(self, "_cmd_debug_watch_clear"),
		"Removes all native watchpoints.", "debug.watch.clear")
	register_command("dbg.ui", Callable(self, "_cmd_ui"),
		"Opens, closes, or toggles the debug workspace overlay.", "dbg.ui [open|close|toggle]")
	register_command("dbg.palette", Callable(self, "_cmd_palette"),
		"Opens the debug workspace command palette.", "dbg.palette")


func _on_module_enabled() -> void:
	_load_state()


func _on_module_disabled() -> void:
	_save_state()


# ── Public UI API ────────────────────────────────────────────────────


## Returns the live watch store used by the debug workspace.
func get_watch_store() -> XebugWatchStore:
	return _watch_store


## Returns the live breakpoint store used by the debug workspace.
func get_breakpoint_store() -> XebugBreakpointStore:
	return _breakpoint_store


## Persists the current watches and breakpoints.
func save_state() -> void:
	_save_state()


## Evaluates an expression against an optional node path.
func evaluate(p_expression: String, p_base_path: String = "") -> XebugDebugValue:
	return _evaluate_expression(p_expression, _resolve_base(p_base_path))


## Adds an expression watch and returns its id.
func add_expression_watch(p_expression: String, p_label: String = "", p_base_path: String = "") -> int:
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "expression"
	watch.expression = p_expression
	watch.label = p_label if not p_label.is_empty() else p_expression
	watch.base_path = p_base_path
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return watch_id


## Adds a property watchpoint and returns its id.
func add_property_watch(p_node_path: String, p_property: String, p_condition: String = "") -> int:
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "property"
	watch.base_path = p_node_path
	watch.property = p_property
	watch.label = "%s.%s" % [p_node_path, p_property]
	watch.condition = p_condition
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return watch_id


## Adds a logpoint and returns its id.
func add_logpoint(p_expression: String, p_label: String = "", p_base_path: String = "") -> int:
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "logpoint"
	watch.expression = p_expression
	watch.label = p_label if not p_label.is_empty() else p_expression
	watch.base_path = p_base_path
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return watch_id


## Removes a watch by id.
func remove_watch(p_id: int) -> bool:
	var removed: bool = _watch_store.remove(p_id)
	if removed:
		_save_state()
	return removed


## Adds a breakpoint and returns its id.
func add_breakpoint(p_source: String, p_line: int, p_condition: String = "", p_hit_target: int = 0, p_log_message: String = "") -> int:
	var bp: XebugBreakpoint = XebugBreakpoint.new()
	bp.source = p_source
	bp.line = p_line
	bp.condition = p_condition
	bp.hit_target = p_hit_target
	bp.log_message = p_log_message
	var bp_id: int = _breakpoint_store.add(bp)
	_apply_breakpoint(bp)
	_save_state()
	return bp_id


## Removes a breakpoint by id.
func remove_breakpoint(p_id: int) -> bool:
	var bp: XebugBreakpoint = _breakpoint_store.get_by_id(p_id)
	if bp == null:
		return false
	_breakpoint_store.remove(p_id)
	_remove_from_engine(bp)
	_save_state()
	return true


## Enables or disables a breakpoint by id.
func set_breakpoint_enabled(p_id: int, p_enabled: bool) -> bool:
	var bp: XebugBreakpoint = _breakpoint_store.get_by_id(p_id)
	if bp == null:
		return false
	bp.enabled = p_enabled
	if p_enabled:
		_apply_breakpoint(bp)
	else:
		_remove_from_engine(bp)
	_save_state()
	return true


## Returns the current session state dictionary.
func get_session_state() -> Dictionary:
	var result: Dictionary = _cmd_session(PackedStringArray())
	return result.get("session", {})


func _process(delta: float) -> void:
	if _watch_store.size() == 0:
		return
	_poll_accum += delta
	if _poll_accum < POLL_INTERVAL:
		return
	_poll_accum = 0.0
	var console: XebugConsole = XebugConsole.peek_instance()
	if console == null:
		return
	if not _poll_forced and not console.is_console_active():
		return
	_poll_once(console)


# ── Capabilities and session ─────────────────────────────────────────


func _cmd_capabilities(_args: PackedStringArray) -> Dictionary:
	var caps: Array[String] = [
		"console",
		"commands",
		"modules",
		"inspect.read",
		"inspect.write",
		"watch.expression",
		"watch.property",
		"logpoint.poll",
		"breakpoint.line",
		"breakpoint.metadata",
		"dbg.eval",
	]
	caps.append("debug_build" if OS.is_debug_build() else "release_build")
	if _engine_active():
		caps.append("engine_debugger.active")
	if _native_debug_supported():
		caps.append("engine_aware")
	var console: XebugConsole = XebugConsole.peek_instance()
	if console != null:
		for provider: Object in console.get_providers():
			var provider_id: Variant = provider.get("provider_id")
			if provider_id != null:
				caps.append("provider:%s" % String(provider_id))
	var lines: PackedStringArray = PackedStringArray()
	for cap: String in caps:
		lines.append("  " + cap)
	return {
		"ok": true,
		"command": "xebug.capabilities",
		"message": "Capabilities (%d):\n%s" % [caps.size(), "\n".join(lines)],
		"capabilities": caps,
	}


func _cmd_session(_args: PackedStringArray) -> Dictionary:
	var console: XebugConsole = XebugConsole.peek_instance()
	var session: Dictionary = {
		"live": true,
		"paused": false,
		"engine_debugger": _engine_active(),
		"console_active": console != null and console.is_console_active(),
		"watches": _watch_store.size(),
		"breakpoints": _breakpoint_store.size(),
	}
	return {
		"ok": true,
		"command": "dbg.session",
		"message": "Session: debugger=%s console=%s watches=%d breakpoints=%d" % [
			"active" if session["engine_debugger"] else "inactive",
			"open" if session["console_active"] else "closed",
			session["watches"],
			session["breakpoints"],
		],
		"session": session,
	}


# ── Evaluation and watches ───────────────────────────────────────────


func _cmd_eval(args: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = _parse_flags(args)
	var positional: PackedStringArray = parsed.get("pos", PackedStringArray())
	if positional.is_empty():
		return _err("dbg.eval", "Usage: dbg.eval <expression> [--on <node_path>]")
	var flags: Dictionary = parsed.get("flags", {})
	var base: Object = _resolve_base(String(flags.get("--on", "")))
	var blocked: String = _blocked_expression_token(positional[0])
	if not blocked.is_empty() and not flags.has("--unsafe"):
		return _err("dbg.eval", "Expression contains a blocked identifier '%s'. Add --unsafe to allow it." % blocked)
	var result: XebugDebugValue = _evaluate_expression(positional[0], base)
	if not result.error.is_empty():
		return _err("dbg.eval", result.error)
	return {
		"ok": true,
		"command": "dbg.eval",
		"message": "%s = %s" % [positional[0], result.preview],
		"value": result.to_dictionary(),
	}


func _cmd_watch_add(args: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = _parse_flags(args)
	var positional: PackedStringArray = parsed.get("pos", PackedStringArray())
	if positional.is_empty():
		return _err("dbg.watch.add", "Usage: dbg.watch.add <expression> [label] [--on <node_path>] [--when <condition>] [--log <message>]")
	var flags: Dictionary = parsed.get("flags", {})
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "expression"
	watch.expression = positional[0]
	var blocked: String = _blocked_expression_token(watch.expression)
	if not blocked.is_empty() and not flags.has("--unsafe"):
		return _err("dbg.watch.add", "Expression contains a blocked identifier '%s'. Add --unsafe to allow it." % blocked)
	watch.label = positional[1] if positional.size() > 1 else positional[0]
	watch.base_path = String(flags.get("--on", ""))
	watch.condition = String(flags.get("--when", ""))
	watch.log_message = String(flags.get("--log", ""))
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return {
		"ok": true,
		"command": "dbg.watch.add",
		"message": "Added watch #%d: %s" % [watch_id, watch.label],
		"watch": watch.to_dictionary(),
	}


func _cmd_watch_list(_args: PackedStringArray) -> Dictionary:
	var watches: Array[XebugWatch] = _watch_store.all()
	var lines: PackedStringArray = PackedStringArray()
	if watches.is_empty():
		lines.append("No watches.")
	for watch: XebugWatch in watches:
		var state: String = "on" if watch.enabled else "off"
		var value: String = watch.last_preview if not watch.last_preview.is_empty() else "<not evaluated>"
		lines.append("  #%d [%s] %s = %s" % [watch.id, state, watch.label, value])
	return {
		"ok": true,
		"command": "dbg.watch.list",
		"message": "\n".join(lines),
		"watches": _watches_to_array(watches),
	}


func _cmd_watch_remove(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("dbg.watch.remove", "Usage: dbg.watch.remove <id|label>")
	var removed: int = _watch_store.remove_by_token(args[0])
	if removed == 0:
		return _err("dbg.watch.remove", "Watch not found: %s" % args[0])
	_save_state()
	return {"ok": true, "command": "dbg.watch.remove", "message": "Removed %d watch(es)." % removed}


func _cmd_watch_clear(_args: PackedStringArray) -> Dictionary:
	var count: int = _watch_store.size()
	_watch_store.clear()
	_save_state()
	return {"ok": true, "command": "dbg.watch.clear", "message": "Cleared %d watch(es)." % count}


func _cmd_watch_eval(_args: PackedStringArray) -> Dictionary:
	var console: XebugConsole = XebugConsole.peek_instance()
	var lines: PackedStringArray = PackedStringArray()
	var evaluated: int = 0
	for watch: XebugWatch in _watch_store.all():
		if not watch.enabled:
			continue
		var result: XebugDebugValue = _evaluate_watch(watch)
		evaluated += 1
		if not result.error.is_empty():
			watch.last_error = result.error
			lines.append("  #%d %s = <error: %s>" % [watch.id, watch.label, result.error])
			continue
		watch.last_error = ""
		watch.last_preview = result.preview
		watch.last_ts = int(Time.get_unix_time_from_system())
		lines.append("  #%d %s = %s" % [watch.id, watch.label, result.preview])
	if console != null and not lines.is_empty():
		for line: String in lines:
			console.append_output_line(line)
	return {
		"ok": true,
		"command": "dbg.watch.eval",
		"message": "Evaluated %d watch(es).\n%s" % [evaluated, "\n".join(lines)],
	}


func _cmd_watch_poll(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("dbg.watch.poll", "Usage: dbg.watch.poll <on|off>")
	_poll_forced = args[0].to_lower() == "on"
	return {
		"ok": true,
		"command": "dbg.watch.poll",
		"message": "Watch polling forced %s." % ("on" if _poll_forced else "off"),
	}


func _cmd_watch_property(args: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = _parse_flags(args)
	var positional: PackedStringArray = parsed.get("pos", PackedStringArray())
	if positional.size() < 2:
		return _err("watch.property", "Usage: watch.property <node_path> <property> [--when <condition>] [--log <message>]")
	var flags: Dictionary = parsed.get("flags", {})
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "property"
	watch.base_path = positional[0]
	watch.property = positional[1]
	watch.label = "%s.%s" % [positional[0], positional[1]]
	watch.condition = String(flags.get("--when", ""))
	var blocked: String = _blocked_expression_token(watch.condition)
	if not blocked.is_empty() and not flags.has("--unsafe"):
		return _err("watch.property", "Condition contains a blocked identifier '%s'. Add --unsafe to allow it." % blocked)
	watch.log_message = String(flags.get("--log", ""))
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return {
		"ok": true,
		"command": "watch.property",
		"message": "Watching %s (id #%d)." % [watch.label, watch_id],
		"watch": watch.to_dictionary(),
	}


func _cmd_log_point(args: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = _parse_flags(args)
	var positional: PackedStringArray = parsed.get("pos", PackedStringArray())
	if positional.is_empty():
		return _err("log.point", "Usage: log.point <expression> [label] [--on <node_path>] [--when <condition>]")
	var flags: Dictionary = parsed.get("flags", {})
	var watch: XebugWatch = XebugWatch.new()
	watch.kind = "logpoint"
	watch.expression = positional[0]
	var blocked: String = _blocked_expression_token(watch.expression)
	if not blocked.is_empty() and not flags.has("--unsafe"):
		return _err("log.point", "Expression contains a blocked identifier '%s'. Add --unsafe to allow it." % blocked)
	watch.label = positional[1] if positional.size() > 1 else positional[0]
	watch.log_message = positional[1] if positional.size() > 1 else ""
	watch.base_path = String(flags.get("--on", ""))
	watch.condition = String(flags.get("--when", ""))
	var watch_id: int = _watch_store.add(watch)
	_save_state()
	return {
		"ok": true,
		"command": "log.point",
		"message": "Added logpoint #%d: %s" % [watch_id, watch.label],
		"watch": watch.to_dictionary(),
	}


# ── Breakpoints ──────────────────────────────────────────────────────


func _cmd_break_list(_args: PackedStringArray) -> Dictionary:
	var bps: Array[XebugBreakpoint] = _breakpoint_store.all()
	var lines: PackedStringArray = PackedStringArray()
	if bps.is_empty():
		lines.append("No breakpoints.")
	for bp: XebugBreakpoint in bps:
		var state: String = "on" if bp.enabled else "off"
		var extras: PackedStringArray = PackedStringArray()
		if not bp.condition.is_empty():
			extras.append("when %s" % bp.condition)
		if bp.hit_target > 0:
			extras.append("hit>=%d" % bp.hit_target)
		if not bp.log_message.is_empty():
			extras.append("log %s" % bp.log_message)
		var suffix: String = "" if extras.is_empty() else " {%s}" % ", ".join(extras)
		lines.append("  #%d [%s] %s:%d%s" % [bp.id, state, bp.source, bp.line, suffix])
	return {
		"ok": true,
		"command": "break.list",
		"message": "\n".join(lines),
		"breakpoints": _breakpoints_to_array(bps),
	}


func _cmd_break_set(args: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = _parse_flags(args)
	var positional: PackedStringArray = parsed.get("pos", PackedStringArray())
	if positional.size() < 2:
		return _err("break.set", "Usage: break.set <source> <line> [--condition <expr>] [--hit <n>] [--log <message>] [--group <name>]")
	var flags: Dictionary = parsed.get("flags", {})
	var bp: XebugBreakpoint = XebugBreakpoint.new()
	bp.source = positional[0]
	bp.line = int(positional[1])
	bp.condition = String(flags.get("--condition", ""))
	bp.hit_target = int(flags.get("--hit", "0"))
	bp.log_message = String(flags.get("--log", ""))
	bp.group = String(flags.get("--group", ""))
	var bp_id: int = _breakpoint_store.add(bp)
	var applied: bool = _apply_breakpoint(bp)
	_save_state()
	var note: String = "" if applied else " (stored; EngineDebugger is not active)"
	return {
		"ok": true,
		"command": "break.set",
		"message": "Breakpoint #%d at %s:%d%s" % [bp_id, bp.source, bp.line, note],
		"breakpoint": bp.to_dictionary(),
	}


func _cmd_break_remove(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("break.remove", "Usage: break.remove <id|source:line>")
	var bp: XebugBreakpoint = _breakpoint_store.remove_by_token(args[0])
	if bp == null:
		return _err("break.remove", "Breakpoint not found: %s" % args[0])
	_remove_from_engine(bp)
	_save_state()
	return {"ok": true, "command": "break.remove", "message": "Removed breakpoint #%d." % bp.id}


func _cmd_break_clear(_args: PackedStringArray) -> Dictionary:
	var count: int = _breakpoint_store.size()
	_breakpoint_store.clear()
	if _engine_active():
		EngineDebugger.clear_breakpoints()
	_save_state()
	return {"ok": true, "command": "break.clear", "message": "Cleared %d breakpoint(s)." % count}


func _cmd_break_enable(args: PackedStringArray) -> Dictionary:
	return _set_breakpoint_enabled(args, true)


func _cmd_break_disable(args: PackedStringArray) -> Dictionary:
	return _set_breakpoint_enabled(args, false)


func _set_breakpoint_enabled(args: PackedStringArray, enabled: bool) -> Dictionary:
	if args.is_empty():
		return _err("break.enable", "Usage: break.enable|break.disable <id>")
	var bp: XebugBreakpoint = _breakpoint_store.get_by_id(int(args[0]))
	if bp == null:
		return _err("break.enable", "Breakpoint not found: %s" % args[0])
	bp.enabled = enabled
	if enabled:
		_apply_breakpoint(bp)
	else:
		_remove_from_engine(bp)
	_save_state()
	return {
		"ok": true,
		"command": "break.enable" if enabled else "break.disable",
		"message": "Breakpoint #%d %s." % [bp.id, "enabled" if enabled else "disabled"],
	}


func _cmd_break_status(_args: PackedStringArray) -> Dictionary:
	return {
		"ok": true,
		"command": "break.status",
		"message": "EngineDebugger active: %s | managed breakpoints: %d" % [
			"yes" if _engine_active() else "no", _breakpoint_store.size()
		],
		"engine_active": _engine_active(),
		"breakpoints": _breakpoint_store.size(),
	}


# ── Execution control ────────────────────────────────────────────────


func _cmd_debug_status(_args: PackedStringArray) -> Dictionary:
	var bridge: Object = _engine_provider()
	var has_bridge: bool = bridge != null and bridge.has_method("has_debug_bridge") and bool(bridge.call("has_debug_bridge"))
	var paused: bool = has_bridge and bool(bridge.call("is_debug_paused"))
	var data: Dictionary = {
		"active": _engine_active(),
		"paused": paused,
		"bridge": has_bridge,
		"lines_left": 0,
		"depth": 0,
		"skipping": false,
	}
	if _engine_active():
		data["lines_left"] = EngineDebugger.get_lines_left()
		data["depth"] = EngineDebugger.get_depth()
		data["skipping"] = EngineDebugger.is_skipping_breakpoints()
	return {
		"ok": true,
		"command": "debug.status",
		"message": "Engine debugger: %s | paused=%s pump=%s | lines_left=%d depth=%d" % [
			"active" if data["active"] else "inactive",
			"yes" if paused else "no",
			"yes" if has_bridge else "no",
			int(data["lines_left"]), int(data["depth"]),
		],
		"data": data,
	}


func _cmd_debug_pause(_args: PackedStringArray) -> Dictionary:
	if not _engine_active():
		return _err("debug.pause", "No active engine debugger. Launch from the editor with remote debug.")
	var bridge: Object = _engine_provider()
	if bridge != null and bridge.has_method("is_debug_paused") and bool(bridge.call("is_debug_paused")):
		return {"ok": true, "command": "debug.pause", "message": "Already paused in the debug loop."}
	EngineDebugger.debug(true, false)
	return {"ok": true, "command": "debug.pause", "message": "Resumed from the debug loop."}


func _cmd_debug_resume(_args: PackedStringArray) -> Dictionary:
	if not _engine_active():
		return _err("debug.resume", "No active engine debugger.")
	EngineDebugger.set_lines_left(-1)
	EngineDebugger.set_depth(-1)
	var queued: bool = _request_engine_action("continue")
	return {
		"ok": true,
		"command": "debug.resume",
		"message": "Continue queued for the pause pump." if queued else "Stepping state cleared. Use the editor's Continue to leave a paused frame.",
	}


func _cmd_debug_step_in(_args: PackedStringArray) -> Dictionary:
	return _arm_step("debug.step_in", -1, "step_in")


func _cmd_debug_step_over(_args: PackedStringArray) -> Dictionary:
	return _arm_step("debug.step_over", 0, "step_over")


func _cmd_debug_step_out(_args: PackedStringArray) -> Dictionary:
	return _arm_step("debug.step_out", 1, "step_out")


func _cmd_debug_run_to(args: PackedStringArray) -> Dictionary:
	if args.size() < 2:
		return _err("debug.run_to", "Usage: debug.run_to <source> <line>")
	if not _engine_active():
		return _err("debug.run_to", "No active engine debugger. The editor must attach before run-to-line.")
	if not EngineDebugger.has_method("set_breakpoint_temporary"):
		return _err("debug.run_to", "Temporary breakpoints require an engine-aware build.")
	var source: String = args[0]
	var line: int = int(args[1])
	EngineDebugger.insert_breakpoint(line, source)
	Engine.get_singleton("EngineDebugger").call("set_breakpoint_temporary", line, source, true)
	EngineDebugger.set_lines_left(-1)
	EngineDebugger.set_depth(-1)
	var queued: bool = _request_engine_action("continue")
	return {
		"ok": true,
		"command": "debug.run_to",
		"message": "Run-to %s:%d armed; %s." % [
			source, line, "continue queued" if queued else "resume from the editor"],
	}


func _cmd_debug_stack(_args: PackedStringArray) -> Dictionary:
	if not _native_debug_supported():
		return _err("debug.stack", "Paused-frame inspection requires an engine-aware build.")
	if not _engine_active():
		return _err("debug.stack", "No active engine debugger.")
	var frames: Array = Engine.get_singleton("EngineDebugger").call("get_stack_frames")
	var paused_index: int = -1
	if EngineDebugger.has_method("get_paused_frame_index"):
		paused_index = int(Engine.get_singleton("EngineDebugger").call("get_paused_frame_index"))
	var lines: PackedStringArray = PackedStringArray()
	for frame: Dictionary in frames:
		var frame_index: int = int(frame.get("index", 0))
		lines.append("  #%d%s %s:%d in %s" % [
			frame_index,
			" [paused]" if frame_index == paused_index else "",
			String(frame.get("source", "?")),
			int(frame.get("line", 0)),
			String(frame.get("function", "?")),
		])
	return {"ok": true, "command": "debug.stack", "message": "\n".join(lines), "frames": frames}


func _cmd_debug_locals(args: PackedStringArray) -> Dictionary:
	return _frame_vars("debug.locals", args, 0)


func _cmd_debug_members(args: PackedStringArray) -> Dictionary:
	return _frame_vars("debug.members", args, 1)


func _cmd_debug_globals(args: PackedStringArray) -> Dictionary:
	return _frame_vars("debug.globals", args, 2)


func _frame_vars(p_command: String, p_args: PackedStringArray, p_kind: int) -> Dictionary:
	if not _native_debug_supported():
		return _err(p_command, "Paused-frame inspection requires an engine-aware build.")
	if not _engine_active():
		return _err(p_command, "No active engine debugger.")
	var frame: int = int(p_args[0]) if not p_args.is_empty() else _default_paused_frame()
	var entries: Array
	match p_kind:
		1:
			entries = Engine.get_singleton("EngineDebugger").call("get_frame_members", frame)
		2:
			entries = Engine.get_singleton("EngineDebugger").call("get_frame_globals", frame)
		_:
			entries = Engine.get_singleton("EngineDebugger").call("get_frame_locals", frame)
	var lines: PackedStringArray = PackedStringArray()
	for entry: Dictionary in entries:
		lines.append("  %s = %s" % [String(entry.get("name", "?")), str(entry.get("value", null))])
	return {"ok": true, "command": p_command, "message": "\n".join(lines), "vars": entries}


func _cmd_debug_eval_frame(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("debug.eval_frame", "Usage: debug.eval_frame <expression> [frame]")
	if not _native_debug_supported():
		return _err("debug.eval_frame", "Paused-frame evaluation requires an engine-aware build.")
	if not _engine_active():
		return _err("debug.eval_frame", "No active engine debugger.")
	var frame: int = int(args[1]) if args.size() > 1 else _default_paused_frame()
	var text: String = Engine.get_singleton("EngineDebugger").call("evaluate_in_frame", frame, args[0])
	return {"ok": true, "command": "debug.eval_frame", "message": text}


func _default_paused_frame() -> int:
	if EngineDebugger.has_method("get_paused_frame_index"):
		return int(Engine.get_singleton("EngineDebugger").call("get_paused_frame_index"))
	return 0


func _cmd_debug_watch_add(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("debug.watch.add", "Usage: debug.watch.add <expression> [--break]")
	if not _native_debug_supported():
		return _err("debug.watch.add", "Native watchpoints require an engine-aware build.")
	var expression: String = args[0]
	var log_only: bool = true
	var unsafe: bool = false
	for arg: String in args:
		if arg == "--break":
			log_only = false
		elif arg == "--unsafe":
			unsafe = true
	var blocked: String = _blocked_expression_token(expression)
	if not blocked.is_empty() and not unsafe:
		return _err("debug.watch.add", "Expression contains a blocked identifier '%s'. Add --unsafe to allow it." % blocked)
	var watch_id: int = int(Engine.get_singleton("EngineDebugger").call("add_watch", expression, log_only))
	if watch_id < 0:
		return _err("debug.watch.add", "Native watch limit reached (%d)." % MAX_NATIVE_WATCHES)
	return {
		"ok": true,
		"command": "debug.watch.add",
		"message": "Native watch #%d: %s (%s)." % [
			watch_id, expression, "log" if log_only else "break"],
		"id": watch_id,
	}


func _cmd_debug_watch_list(_args: PackedStringArray) -> Dictionary:
	if not _native_debug_supported():
		return _err("debug.watch.list", "Native watchpoints require an engine-aware build.")
	var watches: Array = Engine.get_singleton("EngineDebugger").call("list_watches")
	var lines: PackedStringArray = PackedStringArray()
	for watch: Dictionary in watches:
		lines.append("  #%d %s = %s (%s)" % [
			int(watch.get("id", 0)), String(watch.get("expression", "?")),
			String(watch.get("last_value", "<not evaluated>")),
			"log" if bool(watch.get("log_only", true)) else "break",
		])
	return {"ok": true, "command": "debug.watch.list", "message": "\n".join(lines), "watches": watches}


func _cmd_debug_watch_remove(args: PackedStringArray) -> Dictionary:
	if args.is_empty():
		return _err("debug.watch.remove", "Usage: debug.watch.remove <id>")
	if not _native_debug_supported():
		return _err("debug.watch.remove", "Native watchpoints require an engine-aware build.")
	var removed: bool = bool(Engine.get_singleton("EngineDebugger").call("remove_watch", int(args[0])))
	var message: String = ""
	if removed:
		message = "Removed native watch #%s." % args[0]
	else:
		message = "Watch not found: %s" % args[0]
	return {"ok": removed, "command": "debug.watch.remove", "message": message}


func _cmd_debug_watch_clear(_args: PackedStringArray) -> Dictionary:
	if not _native_debug_supported():
		return _err("debug.watch.clear", "Native watchpoints require an engine-aware build.")
	Engine.get_singleton("EngineDebugger").call("clear_watches")
	return {"ok": true, "command": "debug.watch.clear", "message": "Cleared native watchpoints."}


func _native_debug_supported() -> bool:
	return EngineDebugger.has_method("get_stack_frames")


## Returns the first blocked identifier in an expression, or "".
func _blocked_expression_token(expression: String) -> String:
	if expression.strip_edges().is_empty():
		return ""
	for token: String in UNSAFE_TOKENS:
		var regex: RegEx = RegEx.new()
		if regex.compile("\\b%s\\b" % token) != OK:
			continue
		if regex.search(expression) != null:
			return token
	return ""


func _arm_step(p_command: String, p_depth: int, p_action: String) -> Dictionary:
	if not _engine_active():
		return _err(p_command, "No active engine debugger. The editor must attach before stepping.")
	EngineDebugger.set_depth(p_depth)
	EngineDebugger.set_lines_left(1)
	var queued: bool = _request_engine_action(p_action)
	return {
		"ok": true,
		"command": p_command,
		"message": "Stepping armed (depth=%d); %s." % [
			p_depth, "queued for the pause pump" if queued else "editor Continue resumes the frame"],
	}


## Called by the engine pause pump to refresh the overlay periodically.
func process_debug_actions() -> void:
	_pump_refresh_accum += 1
	if _pump_refresh_accum < 10:
		return
	_pump_refresh_accum = 0
	if _ui_overlay != null and is_instance_valid(_ui_overlay) and _ui_overlay.is_open():
		_ui_overlay.get_workspace().refresh()


func _request_engine_action(p_action: String) -> bool:
	var provider: Object = _engine_provider()
	if provider == null or not provider.has_method("request_debug_action"):
		return false
	return bool(provider.call("request_debug_action", p_action))


func _engine_provider() -> Object:
	var console: XebugConsole = XebugConsole.peek_instance()
	if console == null:
		return null
	return console.get_provider("engine")


# ── Debug workspace UI ───────────────────────────────────────────────


func _cmd_ui(args: PackedStringArray) -> Dictionary:
	var overlay: XebugDebugOverlay = _ensure_ui()
	if overlay == null:
		return _err("dbg.ui", "Debug workspace could not be created.")
	var mode: String = args[0].to_lower() if not args.is_empty() else "toggle"
	match mode:
		"open":
			overlay.open()
		"close":
			overlay.close()
		_:
			overlay.toggle()
	return {
		"ok": true,
		"command": "dbg.ui",
		"message": "Debug workspace %s." % ("opened" if overlay.is_open() else "closed"),
	}


func _cmd_palette(_args: PackedStringArray) -> Dictionary:
	var overlay: XebugDebugOverlay = _ensure_ui()
	if overlay == null:
		return _err("dbg.palette", "Debug workspace could not be created.")
	overlay.open()
	overlay.get_workspace().open_palette()
	return {"ok": true, "command": "dbg.palette", "message": "Command palette opened."}


func _ensure_ui() -> XebugDebugOverlay:
	if _ui_overlay != null and is_instance_valid(_ui_overlay):
		return _ui_overlay
	var console: XebugConsole = XebugConsole.peek_instance()
	if console == null:
		return null
	_ui_overlay = XebugDebugOverlay.new(console)
	add_child(_ui_overlay)
	return _ui_overlay


# ── Internals ────────────────────────────────────────────────────────


func _engine_active() -> bool:
	return EngineDebugger.is_active()


func _apply_breakpoint(bp: XebugBreakpoint) -> bool:
	if not bp.enabled or not _engine_active():
		return false
	EngineDebugger.insert_breakpoint(bp.line, bp.source)
	if not bp.condition.is_empty() and EngineDebugger.has_method("set_breakpoint_condition"):
		Engine.get_singleton("EngineDebugger").call("set_breakpoint_condition", bp.line, bp.source, bp.condition)
	if bp.hit_target > 0 and EngineDebugger.has_method("set_breakpoint_hit_target"):
		Engine.get_singleton("EngineDebugger").call("set_breakpoint_hit_target", bp.line, bp.source, bp.hit_target)
	if not bp.log_message.is_empty() and EngineDebugger.has_method("set_breakpoint_log"):
		Engine.get_singleton("EngineDebugger").call("set_breakpoint_log", bp.line, bp.source, bp.log_message)
	return true


func _remove_from_engine(bp: XebugBreakpoint) -> void:
	if not _engine_active():
		return
	EngineDebugger.remove_breakpoint(bp.line, bp.source)


func _evaluate_watch(watch: XebugWatch) -> XebugDebugValue:
	if watch.kind == "property":
		var node: Node = _resolve_node(watch.base_path)
		if node == null:
			return XebugDebugValue.error_value("Node not found: %s" % watch.base_path)
		if not (watch.property in node):
			return XebugDebugValue.error_value("Property not found: %s" % watch.property)
		return XebugDebugValue.from_variant(node.get(watch.property))
	return _evaluate_expression(watch.expression, _resolve_base(watch.base_path))


func _evaluate_expression(expression: String, base: Object) -> XebugDebugValue:
	if expression.strip_edges().is_empty():
		return XebugDebugValue.error_value("Empty expression")
	var expr: Expression = Expression.new()
	if expr.parse(expression, PackedStringArray()) != OK:
		return XebugDebugValue.error_value(expr.get_error_text())
	var result: Variant = expr.execute([], base, false, false)
	if expr.has_execute_failed():
		return XebugDebugValue.error_value(expr.get_error_text())
	return XebugDebugValue.from_variant(result)


func _poll_once(console: XebugConsole) -> void:
	for watch: XebugWatch in _watch_store.all():
		if not watch.enabled:
			continue
		var result: XebugDebugValue = _evaluate_watch(watch)
		if not result.error.is_empty():
			if watch.last_error != result.error:
				watch.last_error = result.error
				_log(console, "[ERR] watch %s: %s" % [watch.label, result.error])
			continue
		watch.last_error = ""
		if not watch.condition.is_empty():
			var cond: XebugDebugValue = _evaluate_expression(watch.condition, _resolve_base(watch.base_path))
			if not cond.error.is_empty() or not bool(cond.value):
				continue
		if watch.last_preview == result.preview:
			continue
		var first: bool = watch.last_preview.is_empty()
		watch.last_preview = result.preview
		watch.hits += 1
		watch.last_ts = int(Time.get_unix_time_from_system())
		if watch.kind == "logpoint":
			var prefix: String = watch.log_message if not watch.log_message.is_empty() else watch.label
			_log(console, "[LOG] %s: %s" % [prefix, result.preview])
		elif not first:
			_log(console, "[WATCH] %s = %s" % [watch.label, result.preview])


func _log(console: XebugConsole, message: String) -> void:
	if console != null:
		console.append_output_line(message)


func _resolve_node(path: String) -> Node:
	var root: Window = _scene_root()
	if root == null:
		return null
	if path.is_empty():
		return root
	return root.get_node_or_null(NodePath(path))


func _resolve_base(path: String) -> Object:
	return _resolve_node(path)


func _scene_root() -> Window:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.root


func _parse_flags(args: PackedStringArray) -> Dictionary:
	var positional: PackedStringArray = PackedStringArray()
	var flags: Dictionary = {}
	var i: int = 0
	while i < args.size():
		var token: String = args[i]
		if token.begins_with("--"):
			if i + 1 < args.size() and not args[i + 1].begins_with("--"):
				flags[token] = args[i + 1]
				i += 2
			else:
				flags[token] = true
				i += 1
		else:
			positional.append(token)
			i += 1
	return {"pos": positional, "flags": flags}


func _watches_to_array(watches: Array[XebugWatch]) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for watch: XebugWatch in watches:
		var entry: Dictionary = watch.to_dictionary()
		entry["last_preview"] = watch.last_preview
		entry["last_error"] = watch.last_error
		entry["hits"] = watch.hits
		items.append(entry)
	return items


func _breakpoints_to_array(bps: Array[XebugBreakpoint]) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for bp: XebugBreakpoint in bps:
		var entry: Dictionary = bp.to_dictionary()
		entry["hit_count"] = bp.hit_count
		items.append(entry)
	return items


func _save_state() -> void:
	var dir: DirAccess = DirAccess.open("user://")
	if dir != null and not dir.dir_exists("xebug"):
		dir.make_dir("xebug")
	var file: FileAccess = FileAccess.open(STORE_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"schema_version": STORE_SCHEMA_VERSION,
		"watches": _watch_store.to_dictionary(),
		"breakpoints": _breakpoint_store.to_dictionary(),
	}))
	file.close()


func _load_state() -> void:
	if not FileAccess.file_exists(STORE_PATH):
		return
	var file: FileAccess = FileAccess.open(STORE_PATH, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	var json: JSON = JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return
	var data: Dictionary = json.data as Dictionary
	if data.get("watches") is Dictionary:
		_watch_store.load_from_dictionary(data["watches"] as Dictionary)
	if data.get("breakpoints") is Dictionary:
		_breakpoint_store.load_from_dictionary(data["breakpoints"] as Dictionary)


func _err(command: String, message: String) -> Dictionary:
	return {"ok": false, "command": command, "message": message}
