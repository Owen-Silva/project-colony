/* Lane trailer (cloud renders only): the film clock.
 *
 * Movie Maker gives the game a fixed 30 fps, but a software-rendered 1080p frame takes about a second of real time,
 * and the game times its cosmetic effects (tracers, muzzle flashes, bursts, fading bodies) by Time.get_ticks_msec().
 * Without this a flash that a player sees for ten frames is gone after one. Preloaded into the engine, this answers the
 * engine's clock (CLOCK_MONOTONIC_RAW) with the film's time once shoot.gd starts to roll: it sets FILM_FRAME before every
 * frame. Before that, and for every other clock, the real time. The game itself is not changed.
 *
 *   gcc -shared -fPIC -O2 -o filmclock.so filmclock.c -ldl       LD_PRELOAD=filmclock.so godot ...
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static _Atomic long long film_ns = 0; /* 0 = not rolling */
static long long base_ns = 0;

static int real_time(clockid_t c, struct timespec *t) { return (int)syscall(SYS_clock_gettime, c, t); }

int clock_gettime(clockid_t c, struct timespec *t) {
	long long f = c == CLOCK_MONOTONIC_RAW ? atomic_load(&film_ns) : 0;
	if (!f)
		return real_time(c, t);
	t->tv_sec = f / 1000000000LL;
	t->tv_nsec = f % 1000000000LL;
	return 0;
}

int setenv(const char *name, const char *value, int over) {
	static int (*real_setenv)(const char *, const char *, int) = 0;
	if (!strcmp(name, "FILM_FRAME")) {
		if (!base_ns) {
			struct timespec t;
			real_time(CLOCK_MONOTONIC_RAW, &t);
			base_ns = t.tv_sec * 1000000000LL + t.tv_nsec;
		}
		atomic_store(&film_ns, base_ns + atoll(value) * 1000000000LL / 30);
		return 0;
	}
	if (!real_setenv)
		real_setenv = (int (*)(const char *, const char *, int))dlsym(RTLD_NEXT, "setenv");
	return real_setenv(name, value, over);
}
