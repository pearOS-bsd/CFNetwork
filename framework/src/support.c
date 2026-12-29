/* pearOS: what the built files take from the parts that are not built (BSD-2-Clause) */
#include "CFNetworkInternal.h"
#include <sys/utsname.h>
#include <stdlib.h>

/* "program/build CFNetwork/version Darwin/release", sent with a CONNECT request */
CFStringRef _CFNetworkUserAgentString(void) {
	static CFStringRef agent;
	if (!agent) {
		struct utsname u;
		uname(&u);
		CFBundleRef main = CFBundleGetMainBundle();
		CFTypeRef build = main ? CFBundleGetValueForInfoDictionaryKey(main, kCFBundleVersionKey) : NULL;
		agent = CFStringCreateWithFormat(NULL, NULL, CFSTR("%s/%@ CFNetwork/129.20 Darwin/%s"), getprogname(), build ? build : CFSTR("1"), u.release);
	}
	return agent;
}
