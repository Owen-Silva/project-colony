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

## The port a started host listens on.
static func port_of(h) -> int:
	return h._server.get_local_port()
