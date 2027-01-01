/*
 * clang -arch x86_64 runloop_stall.c -framework CoreFoundation
 * CFRunLoopRunInMode with nothing but its time-out to wait for.  macOS 26.7.2: every pass comes back.  pearOS (dv26, 2027-01-01): passes stay in
 * mach_msg until something else wakes the loop, and then answer "timed out".  Dispatch timers, mk_timer and port sets on their own work there.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
static volatile int done, woken;
static void nothing(void *i) {}
static CFRunLoopRef loop;
static void *watch(void *a) { int last = -1; for (;;) { sleep(3); if (done == last) { printf("pass %d stuck, waking\n", done); fflush(stdout); woken++; CFRunLoopWakeUp(loop); if (woken > 6) _exit(1); } last = done; } }
int main(void) {
	CFRunLoopSourceContext c = { .perform = nothing };
	loop = CFRunLoopGetCurrent();
	CFRunLoopAddSource(loop, CFRunLoopSourceCreate(0, 0, &c), kCFRunLoopDefaultMode);
	pthread_t t; pthread_create(&t, 0, watch, 0);
	for (done = 0; done < 200; done++) {
		int w = woken; CFAbsoluteTime a = CFAbsoluteTimeGetCurrent();
		int r = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
		if (woken != w) printf("came back after the wake: result %d after %.2f s\n", r, CFAbsoluteTimeGetCurrent() - a);
	}
	printf("%d passes\n", done); return 0;
}
