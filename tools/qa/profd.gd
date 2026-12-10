extends RefCounted
## Lane cit-idle-perf (2026-12-10): the sink for tools/qa/prof_wrap.py wrappers (inclusive usec + calls per function).
## Nothing in the committed sim calls this; only wrapped throwaway copies in cloud worktrees do.

static var us := {}
static var calls := {}

static func add(k: StringName, d: int) -> void:
	us[k] = int(us.get(k, 0)) + d
	calls[k] = int(calls.get(k, 0)) + 1

static func reset() -> void:
	us.clear()
	calls.clear()
