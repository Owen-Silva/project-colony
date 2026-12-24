extends RefCounted
## Lane flaky-tests: ports for the loopback socket tests (not a test file: the runner loads tests/test_*.gd only).
## The tests used to take fixed per-PID ports (42000-43899, 44000-49999, 50000-51999). On Linux all of those sit in
## the OS's ephemeral range (32768-60999), so any other socket on the runner could already hold one and the host's
## bind failed "Already in use" (seen once on test_mp_net). Now the OS picks a port that is free right now, and the
## host retries with a fresh one if the bind still fails (another socket took it between the probe and the bind).

const TRIES := 8

## A loopback port free right now, picked by the OS (-1 if even that fails).
static func os_port() -> int:
	var probe := TCPServer.new()
	if probe.listen(0, "127.0.0.1") != OK:
		return -1
	var p := probe.get_local_port()
	probe.stop()
	return p

## h.start_host(sim, name, port) on an OS-picked free port, retried on a bind failure only (any other error is the
## code under test speaking and is returned at once). Returns "" or the error; the port is port_of(h).
static func start_host(h, sim, name: String) -> String:
	var err := "no free loopback port"
	for i in TRIES:
		var p := os_port()
		if p <= 0:
			continue
		err = h.start_host(sim, name, p)
		if err == "" or not err.begins_with("could not listen"):
			return err
	return err

## A port free right now from this process's own range, for a test that must name the port before anything listens on it
## (a main's host_port, --port=). Two suite parts run side by side on one machine: when both counted up from 41790 they
## took the same port between the probe and the bind ("Already in use", v0.3.0). Now each process has OWN_SPAN ports of
## its own by its id (OWN_SLOTS is a prime: Windows ids are all multiples of 4), below Linux's ephemeral range (32768 up)
## and never the game's 41730. Every call moves on, so two calls never give the same port in a row. -1: none is free.
const OWN_FROM := 20000
const OWN_SPAN := 50
const OWN_SLOTS := 241
static var _own_next := 0

static func own_port() -> int:
	var first := OWN_FROM + OS.get_process_id() % OWN_SLOTS * OWN_SPAN
	for i in OWN_SPAN:
		var p := first + _own_next
		_own_next = (_own_next + 1) % OWN_SPAN
		var probe := TCPServer.new()
		var err := probe.listen(p, "127.0.0.1")
		probe.stop()
		if err == OK:
			return p
	return -1

## The port a started host listens on.
static func port_of(h) -> int:
	return h._server.get_local_port()
