extends RefCounted
## v0.2.2 transport (lane v022-tr-core, plan lane C): goods moving between colony stock, port buffers and holds.
## Outpost model (plan 2.4, Owen 2026-12-13): goods in a port buffer are NOT colony stock. A port is either
## stock-side (side 1: joined to storage) or an outpost (side 0). Loading takes from the port buffer first, then, at a
## stock-side port, withdraws (honouring stock_reserved) the resources the line names explicitly (an "all goods" line
## never empties the storage). Unloading deposits into stock (room_for) at a stock-side port, else fills the buffer.
## Every move is a transfer: nothing is created or destroyed here (the conservation test sums stock + buffers + holds).

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")

## The colony of player `pid` (null when none).
static func col(sim, pid: int):
	if pid < 0 or pid >= sim.players.size() or sim.players[pid] == null:
		return null
	return sim.players[pid].colony

static func buf_total(p: Dictionary) -> int:
	var n := 0
	for x in p.buf:
		n += int(x)
	return n

static func buf_room(p: Dictionary) -> int:
	return maxi(0, int(p.cap) - buf_total(p))

## Withdrawable stock of r (unreserved).
static func stock_free(c, r: int) -> int:
	if c == null:
		return 0
	return maxi(0, int(c.stock[r]) - int(c.stock_reserved[r]))

## What colony.withdraw would really give of r: with citizens only the public share, never what families own.
static func can_take(c, r: int) -> int:
	var have := stock_free(c, r)
	if c != null and c.get("cit") != null:
		have = mini(have, int(c.cit.public_stock(r)))
	return have

## Load up to `room` units the line carries from port p into `hold`. Returns units moved.
static func take(sim, p: Dictionary, l: Dictionary, room: int, hold: Array) -> int:
	var moved := 0
	if room <= 0:
		return 0
	var buf: Array = p.buf
	for r in Defs.RES_COUNT:
		if moved >= room:
			break
		if int(buf[r]) <= 0 or not Lines.carries(l, r):
			continue
		var k := mini(int(buf[r]), room - moved)
		buf[r] = int(buf[r]) - k
		hold[r] = int(hold[r]) + k
		moved += k
	if int(p.side) == 1 and moved < room:
		var c = col(sim, int(p.pid))
		if c != null:
			for r in l.res:
				if moved >= room:
					break
				r = int(r)
				if not Lines.carries(l, r) or stock_free(c, r) <= 0:
					continue
				var got: int = c.hand_out(r, room - moved)
				hold[r] = int(hold[r]) + got
				moved += got
	return moved

## Is there anything at port p this line could load now?
static func avail(sim, p: Dictionary, l: Dictionary) -> bool:
	var buf: Array = p.buf
	for r in Defs.RES_COUNT:
		if int(buf[r]) > 0 and Lines.carries(l, r):
			return true
	if int(p.side) == 1:
		var c = col(sim, int(p.pid))
		for r in l.res:
			if Lines.carries(l, int(r)) and can_take(c, int(r)) > 0:
				return true
	return false

## Unload `hold` at port p: into stock (stock-side, as much as room_for allows) or into the buffer (outpost, up to
## its cap). Returns units moved; what did not fit stays in the hold.
static func put(sim, p: Dictionary, hold: Array) -> int:
	var moved := 0
	if int(p.side) == 1:
		var c = col(sim, int(p.pid))
		if c == null:
			return 0
		for r in Defs.RES_COUNT:
			var n := int(hold[r])
			if n <= 0:
				continue
			var g: int = c.deposit_goods(r, n)
			hold[r] = n - g
			moved += g
		return moved
	var room := buf_room(p)
	var buf: Array = p.buf
	for r in Defs.RES_COUNT:
		if room <= 0:
			break
		var n := mini(int(hold[r]), room)
		if n <= 0:
			continue
		hold[r] = int(hold[r]) - n
		buf[r] = int(buf[r]) + n
		room -= n
		moved += n
	return moved

## Goods with nowhere else to go (a port or vessel lost): into stock as far as it fits; the rest is added to `lost`.
static func to_stock(sim, pid: int, goods: Array, lost: Array) -> void:
	var c = col(sim, pid)
	for r in Defs.RES_COUNT:
		var n := int(goods[r])
		if n <= 0:
			continue
		var g: int = c.deposit_goods(r, n) if c != null else 0
		goods[r] = 0
		if n > g:
			lost[r] = int(lost[r]) + n - g

## Can the town pay [[res, n], ...] x times? With citizens only the public share may leave (colony.withdraw), however
## much lies in the stores. The buttons that spend it ask this too, so they never offer what `pay` refuses.
static func can_pay(sim, pid: int, cost: Array, times: int) -> bool:
	var c = col(sim, pid)
	if c == null:
		return false
	for e in cost:
		var r := int(e[0])
		if can_take(c, r) < int(e[1]) * times:
			return false
	return true

## Pay [[res, n], ...] x times from stock: all or nothing. True when paid.
static func pay(sim, pid: int, cost: Array, times: int) -> bool:
	if not can_pay(sim, pid, cost, times):
		return false
	var c = col(sim, pid)
	var got := []
	for e in cost:
		var want: int = int(e[1]) * times
		var g: int = c.hand_out(int(e[0]), want)
		got.append([int(e[0]), g])
		if g < want:                    # citizens: only the public share may leave; undo everything
			for b in got:
				give_back(c, int(b[0]), int(b[1]))
			return false
	return true

## Goods hand_out() took for a payment that fails after all: back in stock, public again, and never carried away.
static func give_back(c, r: int, n: int) -> void:
	c.stock[r] += n
	if c.get("cit") != null:
		c.cit.redeposit(0, r, n)
	c.note_moved(r, -n)
