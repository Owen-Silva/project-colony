extends RefCounted
## Lane net-fix: what the host does with messages no real client sends. Real WebSockets on 127.0.0.1 (tests/net_rig.gd).

const Rig = preload("res://tests/net_rig.gd")

const SAM := "guard-sam-key-0123456789abcdef"

## A2: a desync report counts only from a player in the world, its log line is short, and there is one per few seconds.
func test_net_guard_desync_report(t) -> void:
	var r = Rig.new(t, "ng_desync")
	if r.h == null:
		return
	var x = r.raw()
	r.pump(func(): return x.open(), 3000)
	x.say({"t": "desync_seen", "info": {"turn": 5}})
	r.wait(200)
	t.check(r.logged("saw a desync") == 0, "a stranger's desync report is not logged")
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c), "Sam is in: '%s'" % r.ended(c))
	var long := "x".repeat(20000)
	for i in 50:
		c._send_client({"t": "desync_seen", "info": {"turn": "soon", "why": long}})
	c._send_client({"t": "desync_seen", "info": [1, 2]})
	r.wait(300)
	t.check(r.logged("saw a desync") == 1, "51 reports, one line: %d" % r.logged("saw a desync"))
	var size := 0
	for l in r.logs:
		size = maxi(size, String(l).length())
	t.check(size < 1000, "the longest log line has %d characters" % size)
	t.check(r.logged("sent the world to Sam again") >= 1, "the report still gets Sam the host's world again")
	r.stop()
