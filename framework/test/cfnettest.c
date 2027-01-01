/*
 * pearOS: the same calls on the CFNetwork given on the command line (the system's or ours); run.sh compares the two outputs.
 *   cfnettest PATH/CFNetwork SECTION        SECTION = constants (names on stdin) | message | auth | host | service | stream | tls | proxy
 * Functions are taken with dlsym from that file, so both frameworks can be tested without replacing the one the process links.  BSD-2-Clause.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <netinet/in.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

typedef CFTypeRef Msg;
static void *lib;

static void *need(const char *name) {
	void *p = dlsym(lib, name);
	if (!p) { printf("missing %s\n", name); exit(3); }
	return p;
}
#define F(ret, name, ...) static ret (*name##_)(__VA_ARGS__)
#define L(name) *(void **)&name##_ = need(#name)
#define K(name) (*(CFStringRef *)need(#name))

static void show(const char *label, CFTypeRef o) {
	if (!o) { printf("%s: (null)\n", label); return; }
	if (CFGetTypeID(o) == CFStringGetTypeID()) {
		char b[4096] = "";
		CFStringGetCString(o, b, sizeof(b), kCFStringEncodingUTF8);
		printf("%s: %s\n", label, b);
	} else if (CFGetTypeID(o) == CFDataGetTypeID()) {
		printf("%s: [%ld] ", label, (long)CFDataGetLength(o));
		for (CFIndex i = 0; i < CFDataGetLength(o); i++) {
			unsigned char c = CFDataGetBytePtr(o)[i];
			if (c >= 32 && c < 127) putchar(c); else printf("\\x%02x", c);
		}
		putchar('\n');
	} else if (CFGetTypeID(o) == CFNumberGetTypeID()) {
		long long v = 0;
		CFNumberGetValue(o, kCFNumberLongLongType, &v);
		printf("%s: #%lld\n", label, v);
	} else if (CFGetTypeID(o) == CFBooleanGetTypeID()) {
		printf("%s: %s\n", label, CFBooleanGetValue(o) ? "true" : "false");
	} else if (CFGetTypeID(o) == CFURLGetTypeID()) {
		show(label, CFURLGetString(o));
	} else if (CFGetTypeID(o) == CFArrayGetTypeID()) {
		printf("%s: array %ld\n", label, (long)CFArrayGetCount(o));
		for (CFIndex i = 0; i < CFArrayGetCount(o); i++) {
			char l[256];
			snprintf(l, sizeof(l), "%s[%ld]", label, (long)i);
			show(l, CFArrayGetValueAtIndex(o, i));
		}
	} else if (CFGetTypeID(o) == CFDictionaryGetTypeID()) {
		CFIndex n = CFDictionaryGetCount(o);
		const void **keys = malloc(n * sizeof(void *));
		CFDictionaryGetKeysAndValues(o, keys, NULL);
		CFMutableArrayRef sorted = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
		for (CFIndex i = 0; i < n; i++) CFArrayAppendValue(sorted, keys[i]);
		CFArraySortValues(sorted, CFRangeMake(0, n), (CFComparatorFunction)CFStringCompare, NULL);
		printf("%s: dictionary %ld\n", label, (long)n);
		for (CFIndex i = 0; i < n; i++) {
			char k[128] = "", l[512];
			CFStringGetCString(CFArrayGetValueAtIndex(sorted, i), k, sizeof(k), kCFStringEncodingUTF8);
			snprintf(l, sizeof(l), "%s.%s", label, k);
			show(l, CFDictionaryGetValue(o, CFArrayGetValueAtIndex(sorted, i)));
		}
		CFRelease(sorted);
		free(keys);
	} else if (CFGetTypeID(o) == CFErrorGetTypeID()) {
		CFStringRef d = CFErrorGetDomain((CFErrorRef)o);
		show(label, d);
		printf("%s code: %ld\n", label, (long)CFErrorGetCode((CFErrorRef)o));
	} else {
		printf("%s: type %lu\n", label, (unsigned long)CFGetTypeID(o));
	}
}
static void spin(double s, volatile int *done) {
	CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + s;
	while (!(done && *done) && CFAbsoluteTimeGetCurrent() < end)
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
}
static CFURLRef url(const char *s) {
	return CFURLCreateWithBytes(NULL, (const UInt8 *)s, strlen(s), kCFStringEncodingUTF8, NULL);
}

/* ---- constants */
static sigjmp_buf jb;
static void onsig(int s) { siglongjmp(jb, 1); }
static void constants(void) {
	char n[256];
	signal(SIGSEGV, onsig);
	signal(SIGBUS, onsig);
	while (scanf("%255s", n) == 1) {
		if (strncmp(n, "_k", 2) && strncmp(n, "__k", 3)) continue;
		if (!strncmp(n, "_kNSURLSessionLaunchOnDemand", 28)) continue;	/* Objective-C storage, not built */
		void **p = dlsym(lib, n + 1);
		if (!p) continue;	/* not exported: counted by build.sh */
		if (sigsetjmp(jb, 1)) continue;
		if (!strncmp(n, "_kCFStreamError", 15) && (uintptr_t)*p >> 32 != 0x7ff8) printf("%s: %d\n", n, *(int *)p);	/* 32-bit variables */
		else if ((uintptr_t)*p < 0x100000000ULL) printf("%s: %d\n", n, (int)(uintptr_t)*p);
		else if (!strcmp(n, "_kCFURLResponseExpectedContentLengthUnknown")) printf("%s: %lld\n", n, *(long long *)p);
		else show(n, *p);
	}
}

/* ---- CFHTTPMessage */
F(Msg, CFHTTPMessageCreateRequest, CFAllocatorRef, CFStringRef, CFURLRef, CFStringRef);
F(Msg, CFHTTPMessageCreateResponse, CFAllocatorRef, CFIndex, CFStringRef, CFStringRef);
F(Msg, CFHTTPMessageCreateEmpty, CFAllocatorRef, Boolean);
F(Msg, CFHTTPMessageCreateCopy, CFAllocatorRef, Msg);
F(Boolean, CFHTTPMessageAppendBytes, Msg, const UInt8 *, CFIndex);
F(Boolean, CFHTTPMessageIsHeaderComplete, Msg);
F(Boolean, CFHTTPMessageIsRequest, Msg);
F(void, CFHTTPMessageSetHeaderFieldValue, Msg, CFStringRef, CFStringRef);
F(void, CFHTTPMessageSetBody, Msg, CFDataRef);
F(CFDataRef, CFHTTPMessageCopyBody, Msg);
F(CFDataRef, CFHTTPMessageCopySerializedMessage, Msg);
F(CFDictionaryRef, CFHTTPMessageCopyAllHeaderFields, Msg);
F(CFStringRef, CFHTTPMessageCopyHeaderFieldValue, Msg, CFStringRef);
F(CFStringRef, CFHTTPMessageCopyRequestMethod, Msg);
F(CFURLRef, CFHTTPMessageCopyRequestURL, Msg);
F(CFStringRef, CFHTTPMessageCopyResponseStatusLine, Msg);
F(CFStringRef, CFHTTPMessageCopyVersion, Msg);
F(CFIndex, CFHTTPMessageGetResponseStatusCode, Msg);
F(Boolean, CFHTTPMessageAddAuthentication, Msg, Msg, CFStringRef, CFStringRef, CFStringRef, Boolean);
static void message_functions(void) {
	L(CFHTTPMessageCreateRequest); L(CFHTTPMessageCreateResponse); L(CFHTTPMessageCreateEmpty); L(CFHTTPMessageCreateCopy);
	L(CFHTTPMessageAppendBytes); L(CFHTTPMessageIsHeaderComplete); L(CFHTTPMessageIsRequest); L(CFHTTPMessageSetHeaderFieldValue);
	L(CFHTTPMessageSetBody); L(CFHTTPMessageCopyBody); L(CFHTTPMessageCopySerializedMessage); L(CFHTTPMessageCopyAllHeaderFields);
	L(CFHTTPMessageCopyHeaderFieldValue); L(CFHTTPMessageCopyRequestMethod); L(CFHTTPMessageCopyRequestURL);
	L(CFHTTPMessageCopyResponseStatusLine); L(CFHTTPMessageCopyVersion); L(CFHTTPMessageGetResponseStatusCode);
	L(CFHTTPMessageAddAuthentication);
}
/* header lines in no particular order on either system: compare them sorted */
static void show_message(const char *label, CFDataRef d) {
	if (!d) { show(label, d); return; }
	long n = CFDataGetLength(d);
	char *text = malloc(n + 1), *lines[64];
	memcpy(text, CFDataGetBytePtr(d), n);
	text[n] = 0;
	char *end = strstr(text, "\r\n\r\n"), *p = strstr(text, "\r\n");
	int count = 0;
	printf("%s: [%ld]", label, n);
	if (end && p && p < end) {
		*p = 0;
		printf(" %s |", text);
		for (p += 2; p < end + 2 && count < 64;) {
			char *q = strstr(p, "\r\n");
			*q = 0;
			lines[count++] = p;
			p = q + 2;
		}
		qsort_b(lines, count, sizeof(*lines), ^(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); });
		for (int i = 0; i < count; i++) printf(" %s |", lines[i]);
		printf(" body %s\n", end + 4);
	} else {
		printf(" %s\n", text);
	}
	free(text);
}
static void dump(const char *label, Msg m) {
	printf("== %s\n", label);
	if (!m) { printf("(null)\n"); return; }
	printf("request %d complete %d\n", CFHTTPMessageIsRequest_(m), CFHTTPMessageIsHeaderComplete_(m));
	show("version", CFHTTPMessageCopyVersion_(m));
	if (CFHTTPMessageIsRequest_(m)) {
		show("method", CFHTTPMessageCopyRequestMethod_(m));
		show("url", CFHTTPMessageCopyRequestURL_(m));
	} else {
		printf("code %ld\n", (long)CFHTTPMessageGetResponseStatusCode_(m));
		show("status", CFHTTPMessageCopyResponseStatusLine_(m));
	}
	show("headers", CFHTTPMessageCopyAllHeaderFields_(m));
	show("body", CFHTTPMessageCopyBody_(m));
	show_message("serialized", CFHTTPMessageCopySerializedMessage_(m));
}
static Msg parse(Boolean request, const char *text, int step) {
	Msg m = CFHTTPMessageCreateEmpty_(NULL, request);
	size_t n = strlen(text);
	for (size_t i = 0; i < n; i += step) {
		if (!CFHTTPMessageAppendBytes_(m, (const UInt8 *)text + i, n - i < (size_t)step ? n - i : step)) {
			printf("append failed at %zu\n", i);
			break;
		}
	}
	return m;
}
static void message(void) {
	message_functions();
	const char *urls[] = { "http://example.com", "http://example.com/a%20b?q=1#f", "https://user:pw@example.com:8443/x", "http://[::1]:80/" };
	for (int i = 0; i < 4; i++) {
		Msg m = CFHTTPMessageCreateRequest_(NULL, CFSTR("GET"), url(urls[i]), K(kCFHTTPVersion1_1));
		dump(urls[i], m);
	}
	Msg m = CFHTTPMessageCreateRequest_(NULL, CFSTR("post"), url("http://example.com/p"), K(kCFHTTPVersion1_0));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("content-type"), CFSTR("text/plain"));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("X-CUSTOM-thing"), CFSTR("one"));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("x-custom-Thing"), CFSTR("two"));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("www-authenticate"), CFSTR("a"));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("Gone"), CFSTR("x"));
	CFHTTPMessageSetHeaderFieldValue_(m, CFSTR("gone"), NULL);
	CFHTTPMessageSetBody_(m, CFDataCreate(NULL, (const UInt8 *)"hello\0world", 11));
	dump("post", m);
	show("lookup", CFHTTPMessageCopyHeaderFieldValue_(m, CFSTR("CONTENT-TYPE")));
	show("absent", CFHTTPMessageCopyHeaderFieldValue_(m, CFSTR("Nothing")));
	dump("copy", CFHTTPMessageCreateCopy_(NULL, m));
	dump("response 200", CFHTTPMessageCreateResponse_(NULL, 200, NULL, K(kCFHTTPVersion1_1)));
	dump("response 404", CFHTTPMessageCreateResponse_(NULL, 404, NULL, K(kCFHTTPVersion1_0)));
	dump("response text", CFHTTPMessageCreateResponse_(NULL, 299, CFSTR("Fine Then"), K(kCFHTTPVersion1_1)));
	int codes[] = { 100, 101, 201, 204, 206, 301, 302, 304, 307, 400, 401, 403, 407, 418, 500, 503, 505, 599 };
	for (unsigned i = 0; i < sizeof(codes) / sizeof(*codes); i++)
		show("line", CFHTTPMessageCopyResponseStatusLine_(CFHTTPMessageCreateResponse_(NULL, codes[i], NULL, K(kCFHTTPVersion1_1))));
	const char *req = "GET /a/b?c HTTP/1.1\r\nHost: example.org:81\r\nA: 1\r\na: 2\r\nLong: x\r\n\ty\r\nSet-Cookie: a=1\r\nSet-Cookie: b=2\r\n\r\ntail";
	dump("parse request", parse(TRUE, req, 1000));
	dump("parse request bytewise", parse(TRUE, req, 1));
	dump("parse response", parse(FALSE, "HTTP/1.1 206 Partial Content\r\nContent-Length: 3\r\nempty:\r\n\r\nabc", 7));
	dump("lf only", parse(FALSE, "HTTP/1.0 200 OK\nA: b\n\nbody", 1000));
	dump("no reason", parse(FALSE, "HTTP/1.1 200\r\n\r\n", 1000));
	dump("partial", parse(FALSE, "HTTP/1.1 200 OK\r\nA: b\r\n", 1000));
	dump("garbage", parse(FALSE, "garbage\r\n\r\n", 1000));
	dump("garbage request", parse(TRUE, "nonsense\r\n\r\n", 1000));
	dump("bad header", parse(FALSE, "HTTP/1.1 200 OK\r\nnocolon\r\n\r\n", 1000));
}
static void auth(void) {
	message_functions();
	const char *challenges[] = { "Basic realm=\"r\"", "basic realm=r" };
	for (int i = 0; i < 2; i++) {
		Msg response = CFHTTPMessageCreateResponse_(NULL, 401, NULL, K(kCFHTTPVersion1_1));
		CFHTTPMessageSetHeaderFieldValue_(response, CFSTR("WWW-Authenticate"), CFStringCreateWithCString(NULL, challenges[i], kCFStringEncodingUTF8));
		Msg request = CFHTTPMessageCreateRequest_(NULL, CFSTR("GET"), url("http://example.com/x"), K(kCFHTTPVersion1_1));
		printf("add %d\n", CFHTTPMessageAddAuthentication_(request, response, CFSTR("Aladdin"), CFSTR("open sesame"), NULL, FALSE));
		dump(challenges[i], request);
	}
	Msg request = CFHTTPMessageCreateRequest_(NULL, CFSTR("GET"), url("http://example.com/x"), K(kCFHTTPVersion1_1));
	printf("forced %d\n", CFHTTPMessageAddAuthentication_(request, NULL, CFSTR("u"), CFSTR("p"), K(kCFHTTPAuthenticationSchemeBasic), FALSE));
	dump("forced basic", request);
	printf("proxy %d\n", CFHTTPMessageAddAuthentication_(request, NULL, CFSTR("u2"), CFSTR("p2"), K(kCFHTTPAuthenticationSchemeBasic), TRUE));
	dump("proxy basic", request);
}

/* ---- CFHost */
F(CFTypeRef, CFHostCreateWithName, CFAllocatorRef, CFStringRef);
F(CFTypeRef, CFHostCreateWithAddress, CFAllocatorRef, CFDataRef);
F(CFTypeRef, CFHostCreateCopy, CFAllocatorRef, CFTypeRef);
F(Boolean, CFHostStartInfoResolution, CFTypeRef, int, CFStreamError *);
F(CFArrayRef, CFHostGetAddressing, CFTypeRef, Boolean *);
F(CFArrayRef, CFHostGetNames, CFTypeRef, Boolean *);
F(CFDataRef, CFHostGetReachability, CFTypeRef, Boolean *);
F(Boolean, CFHostSetClient, CFTypeRef, void *, void *);
F(void, CFHostScheduleWithRunLoop, CFTypeRef, CFRunLoopRef, CFStringRef);
F(void, CFHostUnscheduleFromRunLoop, CFTypeRef, CFRunLoopRef, CFStringRef);
F(void, CFHostCancelInfoResolution, CFTypeRef, int);
static void host_functions(void) {
	L(CFHostCreateWithName); L(CFHostCreateWithAddress); L(CFHostCreateCopy); L(CFHostStartInfoResolution); L(CFHostGetAddressing);
	L(CFHostGetNames); L(CFHostGetReachability); L(CFHostSetClient); L(CFHostScheduleWithRunLoop); L(CFHostUnscheduleFromRunLoop);
	L(CFHostCancelInfoResolution);
}
static void addresses(const char *label, CFArrayRef list, int count) {
	if (!list) { printf("%s: (null)\n", label); return; }
	if (count) { printf("%s: %s\n", label, CFArrayGetCount(list) ? "some" : "none"); return; }
	char seen[32][80];
	int n = 0;
	for (CFIndex i = 0; i < CFArrayGetCount(list) && n < 32; i++) {
		CFDataRef d = CFArrayGetValueAtIndex(list, i);
		const struct sockaddr *a = (const void *)CFDataGetBytePtr(d);
		char ip[64] = "?";
		if (a->sa_family == AF_INET) inet_ntop(AF_INET, &((const struct sockaddr_in *)a)->sin_addr, ip, sizeof(ip));
		if (a->sa_family == AF_INET6) inet_ntop(AF_INET6, &((const struct sockaddr_in6 *)a)->sin6_addr, ip, sizeof(ip));
		snprintf(seen[n++], 80, "%s len %ld", ip, (long)CFDataGetLength(d));
	}
	qsort(seen, n, 80, (void *)strcmp);
	for (int i = 0; i < n; i++) printf("%s: %s\n", label, seen[i]);
}
static volatile int host_done;
static void host_callback(CFTypeRef h, int type, const CFStreamError *e, void *info) {
	printf("callback type %d error %ld/%d info %s\n", type, e ? (long)e->domain : 0, e ? (int)e->error : 0, (char *)info);
	host_done = 1;
}
static void resolve(const char *name, int type, int vague) {
	CFTypeRef h = CFHostCreateWithName_(NULL, CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8));
	CFStreamError e = { 0, 0 };
	Boolean ok = CFHostStartInfoResolution_(h, type, &e), resolved = 7;
	printf("== %s type %d: %d error %ld/%d\n", name, type, ok, (long)e.domain, (int)e.error);
	if (type == 0) { CFArrayRef a = CFHostGetAddressing_(h, &resolved); addresses("address", a, vague); }
	if (type == 1) show("names", CFHostGetNames_(h, &resolved));
	printf("resolved %d\n", resolved);
}
static void host(void) {
	host_functions();
	resolve("localhost", 0, 0);
	resolve("127.0.0.1", 0, 0);
	resolve("::1", 0, 0);
	resolve("apple.com", 0, 1);
	resolve("nonexistent.invalid", 0, 0);
	resolve("localhost", 2, 0);
	CFTypeRef h = CFHostCreateWithName_(NULL, CFSTR("localhost"));
	Boolean resolved = 7;
	addresses("before", CFHostGetAddressing_(h, &resolved), 0);
	printf("resolved %d\n", resolved);
	show("name", CFHostGetNames_(h, NULL));
	show("copy name", CFHostGetNames_(CFHostCreateCopy_(NULL, h), NULL));
	CFHostClientContext_dummy:;
	struct { CFIndex v; void *info; void *r, *rel, *d; } ctx = { 0, "async", 0, 0, 0 };
	printf("client %d\n", CFHostSetClient_(h, (void *)host_callback, &ctx));
	CFHostScheduleWithRunLoop_(h, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	CFStreamError e = { 0, 0 };
	printf("async start %d\n", CFHostStartInfoResolution_(h, 0, &e));
	spin(10, &host_done);
	addresses("after", CFHostGetAddressing_(h, &resolved), 0);
	CFHostUnscheduleFromRunLoop_(h, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	struct sockaddr_in a = { .sin_len = sizeof(a), .sin_family = AF_INET };
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	CFDataRef data = CFDataCreate(NULL, (void *)&a, sizeof(a));
	CFTypeRef r = CFHostCreateWithAddress_(NULL, data);
	addresses("by address", CFHostGetAddressing_(r, &resolved), 0);
	printf("resolved %d\n", resolved);
	printf("reverse %d\n", CFHostStartInfoResolution_(r, 1, &e));
	show("reverse names", CFHostGetNames_(r, &resolved));
	CFTypeRef g = CFHostCreateWithName_(NULL, CFSTR("localhost"));
	printf("reach %d\n", CFHostStartInfoResolution_(g, 2, &e));
	CFDataRef flags = CFHostGetReachability_(g, &resolved);
	show("flags", flags);
}

/* ---- CFNetService */
F(CFTypeRef, CFNetServiceCreate, CFAllocatorRef, CFStringRef, CFStringRef, CFStringRef, SInt32);
F(CFTypeRef, CFNetServiceCreateCopy, CFAllocatorRef, CFTypeRef);
F(CFStringRef, CFNetServiceGetDomain, CFTypeRef);
F(CFStringRef, CFNetServiceGetType, CFTypeRef);
F(CFStringRef, CFNetServiceGetName, CFTypeRef);
F(CFStringRef, CFNetServiceGetTargetHost, CFTypeRef);
F(SInt32, CFNetServiceGetPortNumber, CFTypeRef);
F(CFDataRef, CFNetServiceGetTXTData, CFTypeRef);
F(Boolean, CFNetServiceSetTXTData, CFTypeRef, CFDataRef);
F(CFDataRef, CFNetServiceCreateTXTDataWithDictionary, CFAllocatorRef, CFDictionaryRef);
F(CFDictionaryRef, CFNetServiceCreateDictionaryWithTXTData, CFAllocatorRef, CFDataRef);
F(Boolean, CFNetServiceRegisterWithOptions, CFTypeRef, CFOptionFlags, CFStreamError *);
F(Boolean, CFNetServiceResolveWithTimeout, CFTypeRef, CFTimeInterval, CFStreamError *);
F(CFArrayRef, CFNetServiceGetAddressing, CFTypeRef);
F(void, CFNetServiceCancel, CFTypeRef);
F(Boolean, CFNetServiceSetClient, CFTypeRef, void *, void *);
F(void, CFNetServiceScheduleWithRunLoop, CFTypeRef, CFRunLoopRef, CFStringRef);
F(CFTypeRef, CFNetServiceBrowserCreate, CFAllocatorRef, void *, void *);
F(void, CFNetServiceBrowserScheduleWithRunLoop, CFTypeRef, CFRunLoopRef, CFStringRef);
F(Boolean, CFNetServiceBrowserSearchForServices, CFTypeRef, CFStringRef, CFStringRef, CFStreamError *);
F(Boolean, CFNetServiceBrowserSearchForDomains, CFTypeRef, Boolean, CFStreamError *);
F(void, CFNetServiceBrowserStopSearch, CFTypeRef, CFStreamError *);
F(void, CFNetServiceBrowserInvalidate, CFTypeRef);
F(CFTypeRef, CFNetServiceMonitorCreate, CFAllocatorRef, CFTypeRef, void *, void *);
F(void, CFNetServiceMonitorScheduleWithRunLoop, CFTypeRef, CFRunLoopRef, CFStringRef);
F(Boolean, CFNetServiceMonitorStart, CFTypeRef, int, CFStreamError *);
F(void, CFNetServiceMonitorStop, CFTypeRef, CFStreamError *);
static char service_name[64];
static volatile int registered, found, removed, monitored;
static CFTypeRef found_service;
static void register_callback(CFTypeRef s, CFStreamError *e, void *info) {
	printf("register callback %ld/%d\n", (long)e->domain, (int)e->error);
	registered = 1;
}
static void browse_callback(CFTypeRef b, CFOptionFlags flags, CFTypeRef o, CFStreamError *e, void *info) {
	if (e && e->error) { printf("browse error %ld/%d\n", (long)e->domain, (int)e->error); found = 1; return; }
	if (!o || CFGetTypeID(o) == CFStringGetTypeID()) return;
	char n[128] = "";
	CFStringGetCString(CFNetServiceGetName_(o), n, sizeof(n), kCFStringEncodingUTF8);
	if (strcmp(n, service_name)) return;
	printf("browse %s domain %d\n", flags & 4 ? "removed" : "found", !!(flags & 2));
	show("type", CFNetServiceGetType_(o));
	show("domain", CFNetServiceGetDomain_(o));
	if (flags & 4) removed = 1;
	else if (!found) { found = 1; found_service = CFRetain(o); }
}
static void monitor_callback(CFTypeRef m, CFTypeRef s, int type, CFDataRef data, CFStreamError *e, void *info) {
	printf("monitor type %d error %d\n", type, e ? (int)e->error : 0);
	show("monitor data", data);
	monitored++;
}
static void service(void) {
	L(CFNetServiceCreate); L(CFNetServiceCreateCopy); L(CFNetServiceGetDomain); L(CFNetServiceGetType); L(CFNetServiceGetName);
	L(CFNetServiceGetTargetHost); L(CFNetServiceGetPortNumber); L(CFNetServiceGetTXTData); L(CFNetServiceSetTXTData);
	L(CFNetServiceCreateTXTDataWithDictionary); L(CFNetServiceCreateDictionaryWithTXTData); L(CFNetServiceRegisterWithOptions);
	L(CFNetServiceResolveWithTimeout); L(CFNetServiceGetAddressing); L(CFNetServiceCancel); L(CFNetServiceSetClient);
	L(CFNetServiceScheduleWithRunLoop); L(CFNetServiceBrowserCreate); L(CFNetServiceBrowserScheduleWithRunLoop);
	L(CFNetServiceBrowserSearchForServices); L(CFNetServiceBrowserSearchForDomains); L(CFNetServiceBrowserStopSearch);
	L(CFNetServiceBrowserInvalidate); L(CFNetServiceMonitorCreate); L(CFNetServiceMonitorScheduleWithRunLoop);
	L(CFNetServiceMonitorStart); L(CFNetServiceMonitorStop);
	snprintf(service_name, sizeof(service_name), "pear %d", (int)getpid());
	CFStringRef name = CFStringCreateWithCString(NULL, service_name, kCFStringEncodingUTF8);

	const void *k[] = { CFSTR("path"), CFSTR("flag"), CFSTR("bin") };
	const void *v[] = { CFSTR("/x"), CFSTR(""), CFDataCreate(NULL, (const UInt8 *)"\1\2", 2) };
	CFDictionaryRef dict = CFDictionaryCreate(NULL, k, v, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDataRef txt = CFNetServiceCreateTXTDataWithDictionary_(NULL, dict);
	printf("txt length %ld\n", txt ? (long)CFDataGetLength(txt) : -1);
	show("txt dictionary", txt ? CFNetServiceCreateDictionaryWithTXTData_(NULL, txt) : NULL);
	show("empty dictionary", CFNetServiceCreateDictionaryWithTXTData_(NULL, CFDataCreate(NULL, (const UInt8 *)"", 0)));
	show("bad txt", CFNetServiceCreateDictionaryWithTXTData_(NULL, CFDataCreate(NULL, (const UInt8 *)"\x09zz", 3)));

	CFTypeRef s = CFNetServiceCreate_(NULL, CFSTR(""), CFSTR("_pearcfn._tcp"), name, 12345);
	show("type", CFNetServiceGetType_(s));
	show("domain", CFNetServiceGetDomain_(s));
	show("host", CFNetServiceGetTargetHost_(s));
	printf("port %d\n", (int)CFNetServiceGetPortNumber_(s));
	show("addresses", CFNetServiceGetAddressing_(s));
	printf("set txt %d\n", CFNetServiceSetTXTData_(s, txt));
	show("copy type", CFNetServiceGetType_(CFNetServiceCreateCopy_(NULL, s)));
	struct { CFIndex v; void *info; void *r, *rel, *d; } ctx = { 0, 0, 0, 0, 0 };
	CFNetServiceSetClient_(s, (void *)register_callback, &ctx);
	CFNetServiceScheduleWithRunLoop_(s, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	CFStreamError e = { 0, 0 };
	printf("register %d %ld/%d\n", CFNetServiceRegisterWithOptions_(s, 0, &e), (long)e.domain, (int)e.error);
	spin(3, &registered);

	CFTypeRef b = CFNetServiceBrowserCreate_(NULL, (void *)browse_callback, &ctx);
	CFNetServiceBrowserScheduleWithRunLoop_(b, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	printf("browse %d\n", CFNetServiceBrowserSearchForServices_(b, CFSTR(""), CFSTR("_pearcfn._tcp"), &e));
	spin(10, &found);
	if (found_service) {
		printf("resolve %d %ld/%d\n", CFNetServiceResolveWithTimeout_(found_service, 10, &e), (long)e.domain, (int)e.error);
		printf("port %d\n", (int)CFNetServiceGetPortNumber_(found_service));
		printf("host %s\n", CFNetServiceGetTargetHost_(found_service) ? "present" : "absent");
		CFArrayRef a = CFNetServiceGetAddressing_(found_service);
		printf("addresses %s\n", a && CFArrayGetCount(a) ? "some" : "none");
		CFDataRef t = CFNetServiceGetTXTData_(found_service);
		show("resolved txt", t ? CFNetServiceCreateDictionaryWithTXTData_(NULL, t) : NULL);
		CFTypeRef m = CFNetServiceMonitorCreate_(NULL, found_service, (void *)monitor_callback, &ctx);
		CFNetServiceMonitorScheduleWithRunLoop_(m, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
		printf("monitor %d\n", CFNetServiceMonitorStart_(m, 16, &e));
		spin(5, (volatile int *)&monitored);
		CFNetServiceMonitorStop_(m, NULL);
	}
	CFNetServiceCancel_(s);
	spin(5, &removed);
	CFNetServiceBrowserStopSearch_(b, &e);
	CFNetServiceBrowserInvalidate_(b);

	CFTypeRef bad = CFNetServiceCreate_(NULL, CFSTR(""), CFSTR("nonsense"), name, 1);
	e.domain = 0; e.error = 0;
	Boolean ok = CFNetServiceRegisterWithOptions_(bad, 0, &e);
	printf("bad type %d %ld/%d\n", ok, (long)e.domain, (int)e.error);
	CFTypeRef none = CFNetServiceCreate_(NULL, CFSTR("local."), CFSTR("_pearcfn._tcp."), CFSTR("nobody here"), 0);
	ok = CFNetServiceResolveWithTimeout_(none, 2, &e);
	printf("resolve nobody %d %ld/%d\n", ok, (long)e.domain, (int)e.error);
}

/* ---- socket streams */
F(void, CFStreamCreatePairWithSocketToCFHost, CFAllocatorRef, CFTypeRef, SInt32, CFReadStreamRef *, CFWriteStreamRef *);
static int listener, mode;	/* 0 echo "pong", 1 HTTP CONNECT proxy, 2 SOCKS 5 */
static int port;
static char server_read[8];	/* printed by the client, so the order of the lines is fixed */
static void *serve(void *x) {
	for (;;) {
		int c = accept(listener, NULL, NULL);
		if (c < 0) return NULL;
		unsigned char b[2048];
		ssize_t n;
		if (mode == 2) {
			n = read(c, b, sizeof(b));
			printf("proxy got"); for (int i = 0; i < n; i++) printf(" %02x", b[i]); printf("\n");
			write(c, "\5\0", 2);
			n = read(c, b, sizeof(b));
			printf("proxy got"); for (int i = 0; i < n; i++) printf(" %02x", b[i]); printf("\n");
			write(c, "\5\0\0\1\0\0\0\0\0\0", 10);
		}
		if (mode == 1) {
			n = read(c, b, sizeof(b) - 1);
			b[n > 0 ? n : 0] = 0;
			char *ua = strstr((char *)b, "User-Agent:");
			if (ua) { char *end = strstr(ua, "\r\n"); if (end) memmove(ua, end + 2, strlen(end + 2) + 1); }
			printf("proxy got: %s", b);
			write(c, "HTTP/1.0 200 Connection established\r\n\r\n", 39);
		}
		n = read(c, b, 4);
		if (n > 0) snprintf(server_read, sizeof(server_read), "%.*s", (int)n, b);
		write(c, "pong", 4);
		close(c);
	}
}
static void start_server(void) {
	struct sockaddr_in a = { .sin_len = sizeof(a), .sin_family = AF_INET };
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	socklen_t len = sizeof(a);
	listener = socket(AF_INET, SOCK_STREAM, 0);
	bind(listener, (void *)&a, sizeof(a));
	listen(listener, 4);
	getsockname(listener, (void *)&a, &len);
	port = ntohs(a.sin_port);
	pthread_t t;
	pthread_create(&t, NULL, serve, NULL);
}
static void state(const char *label, CFReadStreamRef in, CFWriteStreamRef out) {
	CFStreamError a = CFReadStreamGetError(in), b = CFWriteStreamGetError(out);
	printf("%s: read %ld %ld/%d write %ld %ld/%d\n", label, (long)CFReadStreamGetStatus(in), (long)a.domain, (int)a.error,
	       (long)CFWriteStreamGetStatus(out), (long)b.domain, (int)b.error);
}
static void exchange(CFReadStreamRef in, CFWriteStreamRef out) {
	UInt8 b[64];
	printf("open %d %d\n", CFReadStreamOpen(in), CFWriteStreamOpen(out));
	printf("write %ld\n", (long)CFWriteStreamWrite(out, (const UInt8 *)"ping", 4));
	state("after write", in, out);
	CFIndex n = 0, got;
	while ((got = CFReadStreamRead(in, b + n, sizeof(b) - n)) > 0) n += got;
	printf("read %ld %.*s end %ld\n", (long)n, (int)n, b, (long)got);
	printf("server read %s\n", server_read);
	server_read[0] = 0;
	state("after read", in, out);
}
static volatile int events_done;
static void read_event(CFReadStreamRef s, CFStreamEventType type, void *info) {
	UInt8 b[64];
	printf("read event %lu\n", (unsigned long)type);
	if (type == kCFStreamEventHasBytesAvailable) {
		CFIndex n = CFReadStreamRead(s, b, sizeof(b));
		printf("event read %ld\n", (long)n);
	}
	if (type == kCFStreamEventEndEncountered || type == kCFStreamEventErrorOccurred) events_done = 1;
}
static int wrote;
static void write_event(CFWriteStreamRef s, CFStreamEventType type, void *info) {
	if (type == kCFStreamEventCanAcceptBytes && !wrote) wrote = CFWriteStreamWrite(s, (const UInt8 *)"ping", 4) == 4;
	if (type == kCFStreamEventErrorOccurred) events_done = 1;
}
static void pair(CFTypeRef h, int p, CFReadStreamRef *in, CFWriteStreamRef *out) {
	CFStreamCreatePairWithSocketToCFHost_(NULL, h, p, in, out);
	CFReadStreamSetProperty(*in, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
}
static void fail_event(CFReadStreamRef s, CFStreamEventType type, void *info) {
	printf("event %lu\n", (unsigned long)type);
	if (type == kCFStreamEventErrorOccurred) {
		CFStreamError e = CFReadStreamGetError(s);
		printf("stream error %ld/%d\n", (long)e.domain, (int)e.error);
		show("error", CFReadStreamCopyError(s));
		events_done = 1;
	}
}
static void failure(CFReadStreamRef in, CFWriteStreamRef out) {
	CFStreamClientContext ctx = { 0, 0, 0, 0, 0 };
	events_done = 0;
	CFReadStreamSetClient(in, kCFStreamEventOpenCompleted | kCFStreamEventErrorOccurred, fail_event, &ctx);
	CFReadStreamScheduleWithRunLoop(in, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	printf("open %d %d\n", CFReadStreamOpen(in), CFWriteStreamOpen(out));
	spin(8, &events_done);
	printf("status %ld\n", (long)CFReadStreamGetStatus(in));
	CFReadStreamClose(in); CFWriteStreamClose(out);
}
static void stream(void) {
	L(CFStreamCreatePairWithSocketToCFHost);
	host_functions();
	CFTypeRef h = CFHostCreateWithName_(NULL, CFSTR("127.0.0.1"));
	start_server();
	CFReadStreamRef in; CFWriteStreamRef out;

	printf("== sync\n");
	pair(h, port, &in, &out);
	state("new", in, out);
	exchange(in, out);
	{
		CFNumberRef n = CFReadStreamCopyProperty(in, kCFStreamPropertySocketRemotePortNumber);
		int v = -1;
		if (n) CFNumberGetValue(n, kCFNumberIntType, &v);
		printf("remote port %s\n", v == port ? "right" : v < 0 ? "absent" : "wrong");
	}
	CFTypeRef rh = CFReadStreamCopyProperty(in, K(kCFStreamPropertySocketRemoteHost));
	show("remote host", rh ? CFHostGetNames_(rh, NULL) : NULL);
	CFDataRef native = CFReadStreamCopyProperty(in, kCFStreamPropertySocketNativeHandle);
	printf("native handle %ld\n", native ? (long)CFDataGetLength(native) : -1);
	show("unknown", CFReadStreamCopyProperty(in, CFSTR("nothing")));
	printf("set unknown %d\n", CFReadStreamSetProperty(in, CFSTR("nothing"), kCFBooleanTrue));
	CFReadStreamClose(in); CFWriteStreamClose(out);
	state("closed", in, out);

	printf("== events\n");
	pair(h, port, &in, &out);
	CFStreamClientContext ctx = { 0, 0, 0, 0, 0 };
	CFReadStreamSetClient(in, kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable | kCFStreamEventEndEncountered | kCFStreamEventErrorOccurred, read_event, &ctx);
	CFWriteStreamSetClient(out, kCFStreamEventCanAcceptBytes | kCFStreamEventErrorOccurred, write_event, &ctx);
	CFReadStreamScheduleWithRunLoop(in, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	CFWriteStreamScheduleWithRunLoop(out, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	CFReadStreamOpen(in); CFWriteStreamOpen(out);
	spin(10, &events_done);
	printf("wrote %d server read %s\n", wrote, server_read);
	server_read[0] = 0;
	CFReadStreamClose(in); CFWriteStreamClose(out);

	printf("== refused\n");
	pair(h, 1, &in, &out);
	failure(in, out);
	printf("== unknown host\n");
	pair(CFHostCreateWithName_(NULL, CFSTR("nonexistent.invalid")), 80, &in, &out);
	failure(in, out);

	printf("== CONNECT proxy\n");
	mode = 1;
	pair(CFHostCreateWithName_(NULL, CFSTR("target.example")), 443, &in, &out);
	{
		const void *k[] = { K(kCFStreamPropertyCONNECTProxyHost), K(kCFStreamPropertyCONNECTProxyPort) };
		const void *v[] = { CFSTR("127.0.0.1"), CFNumberCreate(NULL, kCFNumberIntType, &port) };
		CFDictionaryRef d = CFDictionaryCreate(NULL, k, v, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		printf("set %d\n", CFReadStreamSetProperty(in, K(kCFStreamPropertyCONNECTProxy), d));
	}
	exchange(in, out);
	CFTypeRef response = CFReadStreamCopyProperty(in, K(kCFStreamPropertyCONNECTResponse));
	printf("connect response %s\n", response ? "present" : "absent");
	CFReadStreamClose(in); CFWriteStreamClose(out);

	printf("== SOCKS proxy\n");
	mode = 2;
	pair(CFHostCreateWithName_(NULL, CFSTR("target.example")), 80, &in, &out);
	{
		const void *k[] = { kCFStreamPropertySOCKSProxyHost, kCFStreamPropertySOCKSProxyPort };
		const void *v[] = { CFSTR("127.0.0.1"), CFNumberCreate(NULL, kCFNumberIntType, &port) };
		CFDictionaryRef d = CFDictionaryCreate(NULL, k, v, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		printf("set %d\n", CFReadStreamSetProperty(in, kCFStreamPropertySOCKSProxy, d));
	}
	exchange(in, out);
	CFReadStreamClose(in); CFWriteStreamClose(out);
}
/* needs the network */
static void tls(void) {
	L(CFStreamCreatePairWithSocketToCFHost);
	host_functions();
	const char *hosts[] = { "www.apple.com", "expired.badssl.com", "wrong.host.badssl.com" };
	for (int i = 0; i < 3; i++) {
		CFReadStreamRef in; CFWriteStreamRef out;
		printf("== %s\n", hosts[i]);
		pair(CFHostCreateWithName_(NULL, CFStringCreateWithCString(NULL, hosts[i], kCFStringEncodingUTF8)), 443, &in, &out);
		printf("set %d\n", CFReadStreamSetProperty(in, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL));
		printf("open %d %d\n", CFReadStreamOpen(in), CFWriteStreamOpen(out));
		char req[256], b[64] = "";
		snprintf(req, sizeof(req), "HEAD / HTTP/1.0\r\nHost: %s\r\n\r\n", hosts[i]);
		printf("write %s\n", CFWriteStreamWrite(out, (const UInt8 *)req, strlen(req)) > 0 ? "ok" : "failed");
		CFIndex n = CFReadStreamRead(in, (UInt8 *)b, 12);
		printf("read %ld %.*s\n", (long)n, n > 0 ? 9 : 0, b);
		CFStreamError e = CFReadStreamGetError(in), f = CFWriteStreamGetError(out);
		printf("error %ld/%d %ld/%d\n", (long)e.domain, (int)e.error, (long)f.domain, (int)f.error);
		CFTypeRef certs = CFReadStreamCopyProperty(in, K(kCFStreamPropertySSLPeerCertificates));
		printf("certificates %s\n", certs && CFArrayGetCount(certs) ? "some" : "none");
		CFReadStreamClose(in); CFWriteStreamClose(out);
	}
}

/* ---- proxies */
F(CFDictionaryRef, CFNetworkCopySystemProxySettings, void);
F(CFArrayRef, CFNetworkCopyProxiesForURL, CFURLRef, CFDictionaryRef);
F(CFArrayRef, CFNetworkCopyProxiesForAutoConfigurationScript, CFStringRef, CFURLRef, CFErrorRef *);
F(CFRunLoopSourceRef, CFNetworkExecuteProxyAutoConfigurationScript, CFStringRef, CFURLRef, void *, CFStreamClientContext *);
F(CFRunLoopSourceRef, CFNetworkExecuteProxyAutoConfigurationURL, CFURLRef, CFURLRef, void *, CFStreamClientContext *);
static volatile int pac_done;
static void pac_callback(void *info, CFArrayRef list, CFErrorRef error) {
	show("result", list);
	show("error", error);
	pac_done = 1;
}
static void run_source(CFRunLoopSourceRef source) {
	if (!source) { printf("no source\n"); return; }
	pac_done = 0;
	CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
	spin(15, &pac_done);
	CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
	if (!pac_done) printf("no callback\n");
}
static CFDictionaryRef settings(const char *spec) {
	/* "Key=value Key2=#1 List=a,b" */
	CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	char *copy = strdup(spec), *save = NULL;
	for (char *t = strtok_r(copy, " ", &save); t; t = strtok_r(NULL, " ", &save)) {
		char *eq = strchr(t, '=');
		*eq++ = 0;
		CFStringRef k = CFStringCreateWithCString(NULL, t, kCFStringEncodingUTF8);
		CFTypeRef v;
		if (*eq == '#') { int n = atoi(eq + 1); v = CFNumberCreate(NULL, kCFNumberIntType, &n); }
		else if (!strcmp(t, "ExceptionsList")) v = CFStringCreateArrayBySeparatingStrings(NULL, CFStringCreateWithCString(NULL, eq, kCFStringEncodingUTF8), CFSTR(","));
		else v = CFStringCreateWithCString(NULL, eq, kCFStringEncodingUTF8);
		CFDictionarySetValue(d, k, v);
	}
	return d;
}
static const char *PAC =
	"function FindProxyForURL(url, host) {\n"
	" if (shExpMatch(host, '*.direct.example')) return 'DIRECT';\n"
	" if (host == 'socks.example') return 'SOCKS 10.0.0.1:1080';\n"
	" if (host == 'many.example') return 'PROXY a.example:8080; SOCKS b.example:1; DIRECT';\n"
	" if (host == 'noport.example') return 'PROXY a.example';\n"
	" if (host == 'junk.example') return 'JUNK';\n"
	" if (host == 'number.example') return 5;\n"
	" if (host == 'isplain.example') return isPlainHostName('www') ? 'PROXY yes:1' : 'PROXY no:1';\n"
	" if (host == 'dns.example') return 'PROXY ' + dnsResolve('localhost') + ':1';\n"
	" if (host == 'domain.example') return (dnsDomainIs(host, '.example') && localHostOrDomainIs('www', 'www.apple.com') && isResolvable('localhost') && isInNet('127.0.0.1', '127.0.0.0', '255.0.0.0') && dnsDomainLevels(host) == 1 && weekdayRange('SUN', 'SAT')) ? 'PROXY ok:1' : 'PROXY no:1';\n"
	" return 'PROXY ' + 'default.example:3128';\n"
	"}\n";
static void proxy(void) {
	L(CFNetworkCopySystemProxySettings); L(CFNetworkCopyProxiesForURL); L(CFNetworkCopyProxiesForAutoConfigurationScript);
	L(CFNetworkExecuteProxyAutoConfigurationScript); L(CFNetworkExecuteProxyAutoConfigurationURL);
	CFDictionaryRef system = CFNetworkCopySystemProxySettings_();
	show("system", system);
	const char *specs[] = {
		"", "HTTPEnable=#1 HTTPProxy=p.example HTTPPort=#8080", "HTTPEnable=#0 HTTPProxy=p.example HTTPPort=#8080",
		"HTTPEnable=#1 HTTPProxy=p.example", "HTTPSEnable=#1 HTTPSProxy=s.example HTTPSPort=#8443",
		"FTPEnable=#1 FTPProxy=f.example FTPPort=#21", "SOCKSEnable=#1 SOCKSProxy=k.example SOCKSPort=#1080",
		"HTTPEnable=#1 HTTPProxy=p.example HTTPPort=#8080 SOCKSEnable=#1 SOCKSProxy=k.example SOCKSPort=#1080",
		"HTTPEnable=#1 HTTPProxy=p.example HTTPPort=#8080 ExceptionsList=*.local,169.254/16,www.apple.com",
		"HTTPEnable=#1 HTTPProxy=p.example HTTPPort=#8080 ExcludeSimpleHostnames=#1",
		"ProxyAutoConfigEnable=#1 ProxyAutoConfigURLString=http://pac.example/p.pac",
		"ProxyAutoConfigEnable=#1 ProxyAutoConfigURLString=http://pac.example/p.pac HTTPEnable=#1 HTTPProxy=p.example HTTPPort=#8080",
		"RTSPEnable=#1 RTSPProxy=r.example RTSPPort=#554",
	};
	const char *urls[] = { "http://www.apple.com/x", "https://example.com", "ftp://example.com/f", "rtsp://example.com/m",
		"http://printer.local", "http://169.254.3.4/", "http://intranet/", "http://localhost/", "http://127.0.0.1/", "file:///tmp/x" };
	for (unsigned i = 0; i < sizeof(specs) / sizeof(*specs); i++) {
		CFDictionaryRef d = settings(specs[i]);
		for (unsigned j = 0; j < sizeof(urls) / sizeof(*urls); j++) {
			printf("== [%u] %s\n", i, urls[j]);
			show("proxies", CFNetworkCopyProxiesForURL_(url(urls[j]), d));
		}
	}
	const char *targets[] = { "http://a.direct.example/", "http://socks.example/", "http://many.example/", "http://noport.example/",
		"https://junk.example/", "http://number.example/", "http://isplain.example/", "http://dns.example/", "http://domain.example/", "http://other.example/" };
	CFStringRef script = CFStringCreateWithCString(NULL, PAC, kCFStringEncodingUTF8);
	for (unsigned j = 0; j < sizeof(targets) / sizeof(*targets); j++) {
		printf("== script %s\n", targets[j]);
		CFErrorRef error = NULL;
		show("proxies", CFNetworkCopyProxiesForAutoConfigurationScript_(script, url(targets[j]), &error));
		show("error", error);
	}
	CFStreamClientContext ctx = { 0, 0, 0, 0, 0 };
	printf("== execute script\n");
	run_source(CFNetworkExecuteProxyAutoConfigurationScript_(script, url("http://many.example/"), (void *)pac_callback, &ctx));
	printf("== syntax error\n");
	CFErrorRef error = NULL;
	show("proxies", CFNetworkCopyProxiesForAutoConfigurationScript_(CFSTR("function ("), url("http://x.example/"), &error));
	show("error", error);
	char path[128];
	snprintf(path, sizeof(path), "/tmp/cfnettest-%d.pac", (int)getpid());
	FILE *f = fopen(path, "w"); fputs(PAC, f); fclose(f);
	printf("== execute file URL\n");
	char u[160];
	snprintf(u, sizeof(u), "file://%s", path);
	run_source(CFNetworkExecuteProxyAutoConfigurationURL_(url(u), url("http://socks.example/"), (void *)pac_callback, &ctx));
	unlink(path);
	/* over http, from a server of our own */
	start_server_pac:;
	int s = socket(AF_INET, SOCK_STREAM, 0);
	struct sockaddr_in a = { .sin_len = sizeof(a), .sin_family = AF_INET };
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	socklen_t len = sizeof(a);
	bind(s, (void *)&a, sizeof(a)); listen(s, 4); getsockname(s, (void *)&a, &len);
	listener = s;
	pthread_t t;
	extern void *serve_pac(void *);
	pthread_create(&t, NULL, serve_pac, NULL);
	snprintf(u, sizeof(u), "http://127.0.0.1:%d/proxy.pac", ntohs(a.sin_port));
	printf("== execute http URL\n");
	run_source(CFNetworkExecuteProxyAutoConfigurationURL_(url(u), url("http://other.example/"), (void *)pac_callback, &ctx));
}
void *serve_pac(void *x) {
	for (;;) {
		int c = accept(listener, NULL, NULL);
		if (c < 0) return NULL;
		char b[2048];
		if (read(c, b, sizeof(b)) > 0) {
			dprintf(c, "HTTP/1.0 200 OK\r\nContent-Type: application/x-ns-proxy-autoconfig\r\nContent-Length: %zu\r\n\r\n%s", strlen(PAC), PAC);
		}
		close(c);
	}
}

/* ---- CFReadStreamCreateForHTTPRequest */
static int by_name(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
static int conns;
static volatile int quiet;	/* the server prints nothing: its lines would fall anywhere among the client's events */
/* one connection, any number of requests: the request is printed with its header lines sorted, the User-Agent left out */
static void *http_conn(void *x) {
	int c = (int)(long)x, id = ++conns, nreq = 0;
	char b[4096];
	size_t have = 0;
	for (;;) {
		char *end;
		while (!(end = strstr((b[have] = 0, b), "\r\n\r\n"))) {
			ssize_t n = read(c, b + have, sizeof(b) - 1 - have);
			if (n <= 0) { close(c); return NULL; }
			have += n;
		}
		*end = 0;
		size_t head = end + 4 - b;
		char *cl = strcasestr(b, "\r\nContent-Length:");
		size_t body = cl ? strtoul(cl + 17, NULL, 10) : 0;
		while (have < head + body) {
			ssize_t n = read(c, b + have, sizeof(b) - 1 - have);
			if (n <= 0) { close(c); return NULL; }
			have += n;
		}
		char path[128] = "", *lines[32], *save = NULL;
		int count = 0;
		sscanf(b, "%*s %127s", path);
		char *first = strtok_r(b, "\r\n", &save), *l;
		while ((l = strtok_r(NULL, "\r\n", &save)) && count < 32)
			if (strncasecmp(l, "User-Agent:", 11)) lines[count++] = l;
		qsort(lines, count, sizeof(*lines), by_name);
		if (!quiet) printf("server conn %d request %d: %s\n", id, ++nreq, first);
		for (int i = 0; i < count && !quiet; i++) printf("server   %s\n", lines[i]);
		if (body) printf("server body %.*s\n", (int)body, b + head);
		memmove(b, b + head + body, have - head - body);
		have -= head + body;
		if (!strcmp(path, "/chunked"))
			dprintf(c, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n");
		else if (!strcmp(path, "/moved"))
			dprintf(c, "HTTP/1.1 302 Found\r\nLocation: /hello\r\nContent-Length: 4\r\n\r\ngone");
		else if (!strcmp(path, "/secret") && !strcasestr(lines[0], "Authorization") && !(count > 1 && strcasestr(lines[1], "Authorization")))
			dprintf(c, "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"r\"\r\nContent-Length: 3\r\n\r\nwho");
		else if (!strcmp(path, "/close")) {
			dprintf(c, "HTTP/1.0 200 OK\r\n\r\nuntil closed");
			break;
		} else if (!strcmp(path, "/short")) {
			dprintf(c, "HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\nhalf");
			break;
		} else if (!strcmp(path, "/drop"))
			break;
		else if (!strncmp(first, "HEAD ", 5))
			dprintf(c, "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n");
		else
			dprintf(c, "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 5\r\n\r\nhello");
	}
	close(c);
	return NULL;
}
static void *http_serve(void *x) {
	for (;;) {
		int c = accept(listener, NULL, NULL);
		if (c < 0) return NULL;
		pthread_t t;
		pthread_create(&t, NULL, http_conn, (void *)(long)c);
		pthread_detach(t);
	}
}
typedef CFTypeRef (*ReqFn)(CFAllocatorRef, CFStringRef, CFURLRef, CFStringRef);
static CFTypeRef http_request(const char *method, const char *path) {
	static ReqFn make;
	if (!make) make = (ReqFn)need("CFHTTPMessageCreateRequest");
	char u[256];
	snprintf(u, sizeof(u), "http://127.0.0.1:%d%s", port, path);
	CFStringRef m = CFStringCreateWithCString(NULL, method, kCFStringEncodingUTF8);
	return make(NULL, m, url(u), CFSTR("HTTP/1.1"));
}
F(CFReadStreamRef, CFReadStreamCreateForHTTPRequest, CFAllocatorRef, CFTypeRef);
static void show_answer(CFReadStreamRef in) {
	CFTypeRef r = CFReadStreamCopyProperty(in, K(kCFStreamPropertyHTTPResponseHeader));
	if (r) {
		CFIndex (*code)(CFTypeRef) = need("CFHTTPMessageGetResponseStatusCode");
		CFTypeRef (*all)(CFTypeRef) = need("CFHTTPMessageCopyAllHeaderFields");
		printf("response %ld\n", (long)code(r));
		show("headers", all(r));
	} else
		printf("no response header\n");
	CFURLRef f = CFReadStreamCopyProperty(in, K(kCFStreamPropertyHTTPFinalURL));
	if (f) {
		CFStringRef path = CFURLCopyPath(f);
		show("final path", path);
	} else
		printf("no final URL\n");
}
/* open, read to the end without a run loop, print everything */
static void fetch(CFReadStreamRef in) {
	UInt8 b[256];
	CFIndex n = 0, got;
	int opened = CFReadStreamOpen(in);
	while ((got = CFReadStreamRead(in, b + n, sizeof(b) - n)) > 0) n += got;
	printf("open %d\n", opened);
	printf("read %ld %.*s end %ld status %ld\n", (long)n, (int)n, b, (long)got, (long)CFReadStreamGetStatus(in));
	CFStreamError e = CFReadStreamGetError(in);
	printf("stream error %ld/%d\n", (long)e.domain, (int)e.error);
	if (e.error) show("error", CFReadStreamCopyError(in));
	show_answer(in);
}
static void http_event(CFReadStreamRef s, CFStreamEventType type, void *info) {
	static int bytes_seen;
	printf("event %lu\n", (unsigned long)type == kCFStreamEventHasBytesAvailable && bytes_seen++ ? 0UL : (unsigned long)type);
	if (type == kCFStreamEventHasBytesAvailable) {
		UInt8 b[256];
		CFIndex n = CFReadStreamRead(s, b, sizeof(b));
		printf("event read %ld %.*s\n", (long)n, (int)(n > 0 ? n : 0), b);
		show_answer(s);
	}
	if (type == kCFStreamEventEndEncountered || type == kCFStreamEventErrorOccurred) events_done = 1;
}
static void cfhttp(void) {
	L(CFReadStreamCreateForHTTPRequest);
	struct sockaddr_in a = { .sin_len = sizeof(a), .sin_family = AF_INET };
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	socklen_t len = sizeof(a);
	listener = socket(AF_INET, SOCK_STREAM, 0);
	bind(listener, (void *)&a, sizeof(a));
	listen(listener, 8);
	getsockname(listener, (void *)&a, &len);
	port = ntohs(a.sin_port);
	pthread_t t;
	pthread_create(&t, NULL, http_serve, NULL);
	CFReadStreamRef in;
	void (*set)(CFTypeRef, CFStringRef, CFStringRef) = need("CFHTTPMessageSetHeaderFieldValue");
	void (*setbody)(CFTypeRef, CFDataRef) = need("CFHTTPMessageSetBody");

	printf("== get\n");
	CFTypeRef q = http_request("GET", "/hello");
	set(q, CFSTR("X-Test"), CFSTR("one"));
	in = CFReadStreamCreateForHTTPRequest_(NULL, q);
	printf("status %ld\n", (long)CFReadStreamGetStatus(in));
	show_answer(in);
	fetch(in);
	CFReadStreamClose(in);
	printf("== post\n");
	q = http_request("POST", "/hello");
	setbody(q, CFDataCreate(NULL, (const UInt8 *)"form data", 9));
	in = CFReadStreamCreateForHTTPRequest_(NULL, q);
	fetch(in);
	show("bytes written", CFReadStreamCopyProperty(in, K(kCFStreamPropertyHTTPRequestBytesWrittenCount)));
	CFReadStreamClose(in);
	const char *pages[] = { "/chunked", "/close", "/short", "/drop", "/moved", "/secret" };
	for (int i = 0; i < 6; i++) {
		printf("== %s\n", pages[i] + 1);
		in = CFReadStreamCreateForHTTPRequest_(NULL, http_request("GET", pages[i]));
		fetch(in);
		CFReadStreamClose(in);
	}
	printf("== head\n");
	in = CFReadStreamCreateForHTTPRequest_(NULL, http_request("HEAD", "/hello"));
	fetch(in);
	CFReadStreamClose(in);
	printf("== autoredirect\n");
	in = CFReadStreamCreateForHTTPRequest_(NULL, http_request("GET", "/moved"));
	CFReadStreamSetProperty(in, K(kCFStreamPropertyHTTPShouldAutoredirect), kCFBooleanTrue);
	fetch(in);
	CFReadStreamClose(in);
	printf("== password\n");
	q = http_request("GET", "/secret");
	Boolean (*add)(CFTypeRef, CFTypeRef, CFStringRef, CFStringRef, CFStringRef, Boolean) = need("CFHTTPMessageAddAuthentication");
	printf("add %d\n", add(q, NULL, CFSTR("alice"), CFSTR("secret"), CFSTR("Basic"), false));
	in = CFReadStreamCreateForHTTPRequest_(NULL, q);
	fetch(in);
	CFReadStreamClose(in);
	printf("== persistent\n");
	CFReadStreamRef two[2];
	for (int i = 0; i < 2; i++) {
		two[i] = CFReadStreamCreateForHTTPRequest_(NULL, http_request("GET", "/hello"));
		CFReadStreamSetProperty(two[i], K(kCFStreamPropertyHTTPAttemptPersistentConnection), kCFBooleanTrue);
		fetch(two[i]);
	}
	CFReadStreamClose(two[0]); CFReadStreamClose(two[1]);
	printf("== run loop\n");
	quiet = 1;
	CFStreamClientContext ctx = { 0, 0, 0, 0, 0 };
	in = CFReadStreamCreateForHTTPRequest_(NULL, http_request("GET", "/hello"));
	CFReadStreamSetClient(in, kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable | kCFStreamEventEndEncountered | kCFStreamEventErrorOccurred, http_event, &ctx);
	CFReadStreamScheduleWithRunLoop(in, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	events_done = 0;
	printf("open %d\n", CFReadStreamOpen(in));
	spin(8, &events_done);
	CFReadStreamClose(in);
	printf("== refused\n");
	close(listener);
	port = 1;
	in = CFReadStreamCreateForHTTPRequest_(NULL, http_request("GET", "/hello"));
	fetch(in);
	CFReadStreamClose(in);
}

/* On pearOS the time-out of a run loop pass can be lost (runloop_stall.c); CFNETTEST_POKE wakes the main one now and then */
static void *poke(void *loop) {
	for (;;) { usleep(200000); CFRunLoopWakeUp((CFRunLoopRef)loop); }
	return NULL;
}

int main(int argc, char **argv) {
	if (getenv("CFNETTEST_POKE")) {
		pthread_t t;
		pthread_create(&t, NULL, poke, (void *)CFRunLoopGetMain());
	}
	if (argc != 3) return 2;
	setvbuf(stdout, NULL, _IONBF, 0);
	lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
	if (!lib) { printf("%s\n", dlerror()); return 2; }
	Dl_info info;
	void *any = dlsym(lib, "CFHTTPMessageGetTypeID");
	if (any && dladdr(any, &info)) fprintf(stderr, "loaded %s\n", info.dli_fname);
	struct { const char *name; void (*run)(void); } sections[] = { { "constants", constants }, { "message", message }, { "auth", auth },
		{ "host", host }, { "service", service }, { "stream", stream }, { "tls", tls }, { "proxy", proxy }, { "cfhttp", cfhttp } };
	for (unsigned i = 0; i < 9; i++)
		if (!strcmp(argv[2], sections[i].name)) { sections[i].run(); return 0; }
	return 2;
}
