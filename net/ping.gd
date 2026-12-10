extends RefCounted
## Multiplayer ping math (lane ping-list). Session layer only: never the sim, the lockstep turns or the state hash.
## The host pings each active peer every Session.PING_EVERY_MS ({t: "ping", ms}), the peer echoes it ({t: "pong", ms}),
## and the host keeps a smoothed round trip per peer. A client measures its own round trip to the host the same way.
## Bars: 3 green under GREEN_UNDER ms, 2 yellow under YELLOW_UNDER ms, 1 red at YELLOW_UNDER or more, 0 = no ping.

const GREEN_UNDER := 100
const YELLOW_UNDER := 250
const SMOOTH := 0.3          # weight of a new sample (exponential moving average)
const MAX_SAMPLE_MS := 60000 # a stale or bogus echo (clock wrapped, replayed) is ignored

## The smoothed round trip after one more sample. prev < 0 = no value yet (the sample itself); a bad sample keeps prev.
static func smooth(prev: int, sample: int) -> int:
	if sample < 0 or sample > MAX_SAMPLE_MS:
		return prev
	if prev < 0:
		return sample
	return int(round(prev + (sample - prev) * SMOOTH))

## Signal bars for a ping: 3 (< 100 ms), 2 (< 250 ms), 1 (250 ms or more), 0 (no ping: offline, the host, unknown).
static func bars(ms: int) -> int:
	if ms < 0:
		return 0
	if ms < GREEN_UNDER:
		return 3
	if ms < YELLOW_UNDER:
		return 2
	return 1

## "123 ms", or "" when there is no ping.
static func text(ms: int) -> String:
	return "" if ms < 0 else "%d ms" % ms

## A pings table off the wire ({"<pid>": ms}, JSON floats) as {pid: ms} ints; junk entries are dropped.
static func parse_table(raw) -> Dictionary:
	var out := {}
	if not raw is Dictionary:
		return out
	for k in raw:
		var v = raw[k]
		if (v is int or v is float) and String(k).is_valid_int():
			out[int(String(k))] = int(v)
	return out

## {pid: ms} as the wire table {"<pid>": ms}.
static func to_wire(table: Dictionary) -> Dictionary:
	var out := {}
	for pid in table:
		out[str(int(pid))] = int(table[pid])
	return out
