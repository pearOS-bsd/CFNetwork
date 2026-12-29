/*
 * pearOS: fetching a PAC file over http(s).  Apple's release used CFHTTPStream, which this framework does not have yet (today's CoreFoundation lacks
 * what it needs): a GET over our own socket streams, on a thread, into a bound stream pair.  Included by ProxySupport.c.  BSD-2-Clause.
 */
#include <dispatch/dispatch.h>

static CFMutableDictionaryRef _PACResponses;	/* stream -> CFHTTPMessage of its response */
static CFSpinLock_t _PACResponsesLock = 0;

static void _PACSetResponse(CFReadStreamRef stream, CFHTTPMessageRef msg) {
	__CFSpinLock(&_PACResponsesLock);
	if (!_PACResponses)
		_PACResponses = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(_PACResponses, stream, msg);
	__CFSpinUnlock(&_PACResponsesLock);
}

static CFHTTPMessageRef _PACCopyResponse(CFReadStreamRef stream) {
	__CFSpinLock(&_PACResponsesLock);
	CFHTTPMessageRef msg = _PACResponses ? (CFHTTPMessageRef)CFDictionaryGetValue(_PACResponses, stream) : NULL;
	if (msg) {
		CFRetain(msg);
		CFDictionaryRemoveValue(_PACResponses, stream);
	}
	__CFSpinUnlock(&_PACResponsesLock);
	return msg;
}

/* a blocking write on a stream whose connection fails never returns: wait for the open on the run loop first */
static Boolean _PACWaitOpen(CFWriteStreamRef out) {
	CFStreamStatus status;
	CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 60;
	CFWriteStreamScheduleWithRunLoop(out, CFRunLoopGetCurrent(), CFSTR("_PACFetchMode"));
	while ((status = CFWriteStreamGetStatus(out)) == kCFStreamStatusOpening && CFAbsoluteTimeGetCurrent() < end)
		CFRunLoopRunInMode(CFSTR("_PACFetchMode"), 0.05, TRUE);
	CFWriteStreamUnscheduleFromRunLoop(out, CFRunLoopGetCurrent(), CFSTR("_PACFetchMode"));
	return status != kCFStreamStatusOpening && status != kCFStreamStatusError;
}

static CFHTTPMessageRef _PACGet(CFAllocatorRef alloc, CFURLRef url) {
	CFStringRef scheme = CFURLCopyScheme(url), host = CFURLCopyHostName(url);
	Boolean tls = scheme && CFStringCompare(scheme, CFSTR("https"), kCFCompareCaseInsensitive) == kCFCompareEqualTo;
	SInt32 port = CFURLGetPortNumber(url);
	CFReadStreamRef in = NULL;
	CFWriteStreamRef out = NULL;
	CFHTTPMessageRef response = NULL;
	if (scheme) CFRelease(scheme);
	if (!host) return NULL;
	CFStreamCreatePairWithSocketToHost(alloc, host, port > 0 ? port : (tls ? 443 : 80), &in, &out);
	if (tls) {
		CFReadStreamSetProperty(in, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
		CFWriteStreamSetProperty(out, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
	}
	CFHTTPMessageRef request = CFHTTPMessageCreateRequest(alloc, CFSTR("GET"), url, kCFHTTPVersion1_0);
	CFStringRef hostHeader = port > 0 ? CFStringCreateWithFormat(alloc, NULL, CFSTR("%@:%d"), host, (int)port) : CFRetain(host);
	CFHTTPMessageSetHeaderFieldValue(request, CFSTR("Host"), hostHeader);
	CFDataRef bytes = CFHTTPMessageCopySerializedMessage(request);
	if (in && out && bytes && CFReadStreamOpen(in) && CFWriteStreamOpen(out) && _PACWaitOpen(out)) {
		CFIndex sent = 0, total = CFDataGetLength(bytes), n = 0;
		while (sent < total && (n = CFWriteStreamWrite(out, CFDataGetBytePtr(bytes) + sent, total - sent)) > 0)
			sent += n;
		if (sent == total) {
			UInt8 buf[4096];
			response = CFHTTPMessageCreateEmpty(alloc, FALSE);
			while ((n = CFReadStreamRead(in, buf, sizeof(buf))) > 0)
				if (!CFHTTPMessageAppendBytes(response, buf, n)) break;
			if (n < 0 || !CFHTTPMessageIsHeaderComplete(response)) {
				CFRelease(response);
				response = NULL;
			}
		}
	}
	if (in) { CFReadStreamClose(in); CFRelease(in); }
	if (out) { CFWriteStreamClose(out); CFRelease(out); }
	if (bytes) CFRelease(bytes);
	CFRelease(hostHeader);
	CFRelease(request);
	CFRelease(host);
	return response;
}

static CFReadStreamRef _PACStreamForHTTP(CFAllocatorRef alloc, CFURLRef pac) {
	CFReadStreamRef in = NULL;
	CFWriteStreamRef out = NULL;
	CFStreamCreateBoundPair(alloc, &in, &out, 16384);
	if (!in || !out) return NULL;
	CFRetain(in);
	CFRetain(pac);
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		CFURLRef url = CFURLCopyAbsoluteURL(pac);
		CFHTTPMessageRef response = NULL;
		for (int hop = 0; url && hop < 8; hop++) {
			response = _PACGet(alloc, url);
			UInt32 code = response ? CFHTTPMessageGetResponseStatusCode(response) : 0;
			CFStringRef where = (code >= 301 && code <= 308) ? CFHTTPMessageCopyHeaderFieldValue(response, CFSTR("Location")) : NULL;
			if (!where) break;
			CFURLRef next = CFURLCreateWithString(alloc, where, url);
			CFRelease(where);
			CFRelease(response);
			response = NULL;
			CFRelease(url);
			url = next;
		}
		if (url) CFRelease(url);
		if (CFWriteStreamOpen(out)) {
			if (response) {
				_PACSetResponse(in, response);
				CFDataRef body = CFHTTPMessageCopyBody(response);
				CFIndex sent = 0, total = body ? CFDataGetLength(body) : 0, n;
				while (sent < total && (n = CFWriteStreamWrite(out, CFDataGetBytePtr(body) + sent, total - sent)) > 0)
					sent += n;
				if (body) CFRelease(body);
			}
			CFWriteStreamClose(out);
		}
		if (response) CFRelease(response);
		CFRelease(out);
		CFRelease(in);
		CFRelease(pac);
	});
	return in;
}
