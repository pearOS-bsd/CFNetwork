/*
 * The C interface of the URL loading objects that programs of macOS import (Foundation, WebCore, Network and others).  A CFURLRequestRef, CFURLResponseRef,
 * CFURLCacheRef, CFHTTPCookieStorageRef or CFHTTPCookieRef is the Objective-C object.  Ours, BSD-2-Clause.  Behaviour: what macOS 26.7.2 does (read with
 * Zword; compared by framework/test/urltest.m, section "cfurl").
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>

#define REQ(r) ((__bridge NSURLRequest *)(r))
#define MREQ(r) ((__bridge NSMutableURLRequest *)(r))
#define RESP(r) ((__bridge NSURLResponse *)(r))
#define JAR(s) ((__bridge NSHTTPCookieStorage *)(s))
#define CACHE(c) ((__bridge NSURLCache *)(c))
#define OUT(x) ((CFTypeRef)CFBridgingRetain(x))

/* ---- requests */
static NSMutableURLRequest *request(CFURLRef url, CFIndex policy, CFTimeInterval timeout, CFURLRef main)
{
	NSMutableURLRequest *r = [[NSMutableURLRequest alloc] initWithURL:(__bridge NSURL *)url cachePolicy:policy timeoutInterval:timeout];
	r.mainDocumentURL = (__bridge NSURL *)main;
	return r;
}
CFTypeRef CFURLRequestCreate(CFAllocatorRef a, CFURLRef url, CFIndex policy, CFTimeInterval timeout, CFURLRef main) { return OUT([request(url, policy, timeout, main) copy] ); }
CFTypeRef CFURLRequestCreateMutable(CFAllocatorRef a, CFURLRef url, CFIndex policy, CFTimeInterval timeout, CFURLRef main) { return OUT(request(url, policy, timeout, main)); }
CFTypeRef CFURLRequestCreateCopy(CFAllocatorRef a, CFTypeRef r) { return OUT([REQ(r) copy]); }
CFTypeRef CFURLRequestCreateMutableCopy(CFAllocatorRef a, CFTypeRef r) { return OUT([REQ(r) mutableCopy]); }
CFURLRef CFURLRequestGetURL(CFTypeRef r) { return (__bridge CFURLRef)REQ(r).URL; }
CFDictionaryRef CFURLRequestCopyAllHTTPHeaderFields(CFTypeRef r) { return (CFDictionaryRef)OUT(REQ(r).allHTTPHeaderFields); }
void CFURLRequestSetHTTPHeaderFieldValue(CFTypeRef r, CFStringRef name, CFStringRef value) { [MREQ(r) setValue:(__bridge NSString *)value forHTTPHeaderField:(__bridge NSString *)name]; }
void CFURLRequestAppendHTTPHeaderFieldValue(CFTypeRef r, CFStringRef name, CFStringRef value) { [MREQ(r) addValue:(__bridge NSString *)value forHTTPHeaderField:(__bridge NSString *)name]; }
void CFURLRequestSetMultipleHTTPHeaderFields(CFTypeRef r, CFDictionaryRef fields) { MREQ(r).allHTTPHeaderFields = (__bridge NSDictionary *)fields; }
void CFURLRequestSetHTTPRequestMethod(CFTypeRef r, CFStringRef method) { MREQ(r).HTTPMethod = (__bridge NSString *)method; }
void CFURLRequestSetHTTPRequestBody(CFTypeRef r, CFDataRef body) { MREQ(r).HTTPBody = (__bridge NSData *)body; }
void CFURLRequestSetHTTPRequestBodyStream(CFTypeRef r, CFReadStreamRef stream) { MREQ(r).HTTPBodyStream = (__bridge NSInputStream *)stream; }

CFHTTPMessageRef CFURLRequestCopyHTTPRequest(CFTypeRef r)
{
	NSURLRequest *q = REQ(r);
	CFHTTPMessageRef m = CFHTTPMessageCreateRequest(NULL, (__bridge CFStringRef)q.HTTPMethod, (__bridge CFURLRef)q.URL, kCFHTTPVersion1_1);
	NSDictionary *h = q.allHTTPHeaderFields;
	for (NSString *k in h)
		CFHTTPMessageSetHeaderFieldValue(m, (__bridge CFStringRef)k, (__bridge CFStringRef)h[k]);
	if (q.HTTPBody)
		CFHTTPMessageSetBody(m, (__bridge CFDataRef)q.HTTPBody);
	return m;
}

/* the things NSURLRequest has no method for are kept with the request's properties */
#define PRIORITY @"_CFNPriority"
#define PROXY @"_CFNProxySettings"
#define SSLSET @"_CFNSSLProperties"
CFIndex CFURLRequestGetRequestPriority(CFTypeRef r) { id p = [REQ(r) _cfnProperty:PRIORITY]; return p ? [p integerValue] : -1; }
void CFURLRequestSetRequestPriority(CFTypeRef r, CFIndex p) { [REQ(r) _cfnSetProperty:@(p) forKey:PRIORITY]; }
CFDictionaryRef CFURLRequestGetProxySettings(CFTypeRef r) { return (__bridge CFDictionaryRef)[REQ(r) _cfnProperty:PROXY]; }
void CFURLRequestSetProxySettings(CFTypeRef r, CFDictionaryRef d) { [REQ(r) _cfnSetProperty:[(__bridge NSDictionary *)d copy] forKey:PROXY]; }
CFDictionaryRef CFURLRequestGetSSLProperties(CFTypeRef r) { return (__bridge CFDictionaryRef)[REQ(r) _cfnProperty:SSLSET]; }
void CFURLRequestSetSSLProperties(CFTypeRef r, CFDictionaryRef d) { [REQ(r) _cfnSetProperty:[(__bridge NSDictionary *)d copy] forKey:SSLSET]; }
void CFURLRequestSetHTTPCookieStorage(CFTypeRef r, CFTypeRef jar) { [REQ(r) _cfnSetProperty:(__bridge id)jar forKey:CFN_COOKIE_STORAGE]; }
CFTypeRef CFURLRequestCopyHTTPCookieStorage(CFTypeRef r) { return OUT([REQ(r) _cfnProperty:CFN_COOKIE_STORAGE] ?: [NSHTTPCookieStorage sharedHTTPCookieStorage]); }
CFTypeRef _CFURLRequestCopyProtocolPropertyForKey(CFTypeRef r, CFStringRef key) { return OUT([REQ(r) _cfnProperty:(__bridge NSString *)key]); }

/* ---- responses */
CFTypeRef CFURLResponseCreate(CFAllocatorRef a, CFURLRef url, CFStringRef mime, int64_t length, CFStringRef encoding, CFIndex policy)
{
	return OUT([[NSURLResponse alloc] initWithURL:(__bridge NSURL *)url MIMEType:(__bridge NSString *)mime expectedContentLength:(NSInteger)length textEncodingName:(__bridge NSString *)encoding]);
}
CFTypeRef CFURLResponseCreateWithHTTPResponse(CFAllocatorRef a, CFURLRef url, CFHTTPMessageRef message, CFIndex policy)
{
	NSDictionary *fields = CFBridgingRelease(CFHTTPMessageCopyAllHeaderFields(message));
	NSString *version = CFBridgingRelease(CFHTTPMessageCopyVersion(message));
	return OUT([[NSHTTPURLResponse alloc] initWithURL:(__bridge NSURL *)url statusCode:CFHTTPMessageGetResponseStatusCode(message) HTTPVersion:version headerFields:fields]);
}
CFURLRef CFURLResponseGetURL(CFTypeRef r) { return (__bridge CFURLRef)RESP(r).URL; }
CFStringRef CFURLResponseGetMIMEType(CFTypeRef r) { return (__bridge CFStringRef)RESP(r).MIMEType; }
void CFURLResponseSetMIMEType(CFTypeRef r, CFStringRef mime) { [RESP(r) _cfnSetMIMEType:(__bridge NSString *)mime]; }
CFTypeID CFURLResponseGetTypeID(void)
{
	static CFTypeID type;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSURLResponse *r = [[NSURLResponse alloc] initWithURL:[NSURL URLWithString:@"about:blank"] MIMEType:nil expectedContentLength:0 textEncodingName:nil];
		type = CFGetTypeID((__bridge CFTypeRef)r);
	});
	return type;
}

/* ---- cookie storages */
CFTypeRef _CFHTTPCookieStorageGetDefault(CFAllocatorRef a) { return (__bridge CFTypeRef)[NSHTTPCookieStorage sharedHTTPCookieStorage]; }
CFIndex CFHTTPCookieStorageGetCookieAcceptPolicy(CFTypeRef s) { return JAR(s).cookieAcceptPolicy; }
void CFHTTPCookieStorageSetCookieAcceptPolicy(CFTypeRef s, int policy) { JAR(s).cookieAcceptPolicy = policy; }
CFArrayRef CFHTTPCookieStorageCopyCookies(CFTypeRef s) { return (CFArrayRef)OUT(JAR(s).cookies); }
CFArrayRef CFHTTPCookieStorageCopyCookiesForURL(CFTypeRef s, CFURLRef url, Boolean secure)
{
	/* the flag, not the scheme, says whether secure cookies are given */
	NSURLComponents *c = [NSURLComponents componentsWithURL:(__bridge NSURL *)url resolvingAgainstBaseURL:YES];
	c.scheme = secure ? @"https" : @"http";
	return (CFArrayRef)OUT([JAR(s) cookiesForURL:c.URL]);
}
/* the program's own call stores the cookie whatever the accept policy says */
void CFHTTPCookieStorageSetCookie(CFTypeRef s, CFTypeRef cookie)
{
	NSHTTPCookieStorage *jar = JAR(s);
	NSHTTPCookieAcceptPolicy policy = jar.cookieAcceptPolicy;
	jar.cookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
	[jar setCookie:(__bridge NSHTTPCookie *)cookie];
	jar.cookieAcceptPolicy = policy;
}
void CFHTTPCookieStorageDeleteCookie(CFTypeRef s, CFTypeRef cookie) { [JAR(s) deleteCookie:(__bridge NSHTTPCookie *)cookie]; }
void CFHTTPCookieStorageDeleteAllCookies(CFTypeRef s)
{
	for (NSHTTPCookie *c in JAR(s).cookies)
		[JAR(s) deleteCookie:c];
}
CFTypeRef CFHTTPCookieCreateWithProperties(CFAllocatorRef a, CFDictionaryRef properties) { return OUT([[NSHTTPCookie alloc] initWithProperties:(__bridge NSDictionary *)properties]); }

/* ---- caches */
CFTypeRef CFURLCacheCopySharedURLCache(void) { return OUT([NSURLCache _cfnSharedForCFURLCache]); }
CFIndex CFURLCacheMemoryCapacity(CFTypeRef c) { return CACHE(c).memoryCapacity; }
void CFURLCacheSetMemoryCapacity(CFTypeRef c, CFIndex n) { CACHE(c).memoryCapacity = n; }
void CFURLCacheSetDiskCapacity(CFTypeRef c, CFIndex n) { CACHE(c).diskCapacity = n; }
void CFURLCacheRemoveAllCachedResponses(CFTypeRef c) { [CACHE(c) removeAllCachedResponses]; }
CFTypeRef CFURLCacheCopyResponseForRequest(CFTypeRef c, CFTypeRef r) { return OUT([CACHE(c) cachedResponseForRequest:REQ(r)]); }
CFTypeRef CFCachedURLResponseGetWrappedResponse(CFTypeRef c) { return (__bridge CFTypeRef)((__bridge NSCachedURLResponse *)c).response; }
CFIndex CFCachedURLResponseGetStoragePolicy(CFTypeRef c) { return ((__bridge NSCachedURLResponse *)c).storagePolicy; }

/* ---- storage sessions: a cookie storage and a cache of their own under one identifier, in memory or in files named after it */
@interface CFNStorageSession : NSObject {
@public
	NSHTTPCookieStorage *_cookies;
	NSURLCache *_cache;
	_NSHSTSStorage *_hsts;
}
@end
@implementation CFNStorageSession
@end

CFTypeRef _CFURLStorageSessionCreate(CFAllocatorRef a, CFStringRef identifier, CFDictionaryRef properties)
{
	NSString *name = (__bridge NSString *)identifier ?: NSBundle.mainBundle.bundleIdentifier ?: CFNProcessName();
	CFNStorageSession *s = [CFNStorageSession new];
	NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Library/HTTPStorages/%@.binarycookies", name]];
	s->_cookies = [[NSHTTPCookieStorage alloc] _initCFNFile:file];
	s->_cache = [[NSURLCache alloc] initWithMemoryCapacity:512000 diskCapacity:20000000 diskPath:name];
	s->_hsts = [[_NSHSTSStorage alloc] initInMemoryStore];
	return OUT(s);
}
CFTypeRef _CFURLStorageSessionCopyCookieStorage(CFAllocatorRef a, CFTypeRef session) { return OUT(((__bridge CFNStorageSession *)session)->_cookies); }
CFTypeRef _CFURLStorageSessionCopyCache(CFAllocatorRef a, CFTypeRef session) { return OUT(((__bridge CFNStorageSession *)session)->_cache); }
void _CFURLStorageSessionDisableCache(CFTypeRef session)
{
	CFNStorageSession *s = (__bridge CFNStorageSession *)session;
	s->_cache.memoryCapacity = 0;
	s->_cache.diskCapacity = 0;
}
void _CFURLRequestSetStorageSession(CFTypeRef r, CFTypeRef session)
{
	CFNStorageSession *s = (__bridge CFNStorageSession *)session;
	[REQ(r) _cfnSetProperty:s ? s->_cookies : nil forKey:CFN_COOKIE_STORAGE];
}

/* no session: the process's own store */
static _NSHSTSStorage *hstsOf(CFTypeRef session)
{
	return session ? ((__bridge CFNStorageSession *)session)->_hsts : [_NSHSTSStorage sharedPersistentStore];
}
Boolean _CFNetworkIsKnownHSTSHostWithSession(CFURLRef url, CFTypeRef session)
{
	NSString *host = ((__bridge NSURL *)url).host;
	return host && [hstsOf(session) shouldPromoteHostToHTTPS:host];
}
void _CFNetworkResetHSTS(CFURLRef url, CFTypeRef session)
{
	NSString *host = ((__bridge NSURL *)url).host;
	if (host)
		[hstsOf(session) resetHSTSForHost:host];
}

/* ---- what WebKit asks for (urltest section "webkit") */

/* ten limits of the HTTP connection cache by number, with the values macOS 26.7.2 starts with; the fifth cannot be set, and setting the seventh or ninth to
 * another value than it starts with sets the one after it too.  Kept for the program that set them: the loader's own limit is the session
 * configuration's HTTPMaximumConnectionsPerHost. */
static uint32_t connectionLimits[10] = { 6, 4, 2, 4, 0, 1, 30, 13, 120, 15 };
void _CFNetworkHTTPConnectionCacheSetLimit(int which, CFIndex limit)
{
	if (which < 0 || which >= 10 || which == 4)
		return;
	connectionLimits[which] = (uint32_t)limit;
	if ((which == 6 && limit != 30) || (which == 8 && limit != 120))
		connectionLimits[which + 1] = (uint32_t)limit;
}
CFIndex _CFNetworkHTTPConnectionCacheGetLimit(int which) { return which >= 0 && which < 10 ? connectionLimits[which] : 0; }

CFStringRef _CFURLCacheCopyCacheDirectory(CFTypeRef cache)
{
	NSString *d = cache ? [CACHE(cache) _cfnDirectory] : nil;
	return d ? (CFStringRef)CFBridgingRetain([d copy]) : NULL;
}
void _CFURLCachePurgeMemoryCache(CFTypeRef cache) { [CACHE(cache) _cfnPurgeMemory]; }

CFDataRef CFHTTPCookieStorageCreateIdentifyingData(CFAllocatorRef a, CFTypeRef storage)
{
	return storage ? (CFDataRef)CFBridgingRetain([JAR(storage) _cfnIdentifyingData]) : NULL;
}
CFTypeRef CFHTTPCookieStorageCreateFromIdentifyingData(CFAllocatorRef a, CFDataRef data)
{
	NSHTTPCookieStorage *s = [NSHTTPCookieStorage _cfnFromIdentifyingData:(__bridge NSData *)data];
	return s ? OUT(s) : NULL;
}

void CFURLConnectionInvalidateConnectionCache(void) { [NSURLConnection _cfnCloseConnections]; }

/* the App Transport Security dictionary of the program, as one process hands it to another */
static NSData *ats;
CFDataRef _CFNetworkCopyATSContext(void)
{
	@synchronized ([NSData class]) {
		if (!ats) {
			/* a program without a bundle identifier is let load anything, and says why */
			NSDictionary *d = NSBundle.mainBundle.infoDictionary[@"NSAppTransportSecurity"] ?:
				NSBundle.mainBundle.bundleIdentifier ? @{} : @{@"NSAllowsArbitraryLoads": @YES, @"_ATSHasAppleBundleException": @YES};
			ats = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
		}
		return (CFDataRef)CFBridgingRetain(ats);
	}
}
/* only the first context counts */
Boolean _CFNetworkSetATSContext(CFDataRef context)
{
	@synchronized ([NSData class]) {
		if (ats)
			return false;
		ats = [(__bridge NSData *)context copy];
		return true;
	}
}

static NSDictionary *proxyOverride;
NSDictionary *CFNOverrideProxySettings(void) { @synchronized ([NSData class]) { return proxyOverride; } }
void _CFNetworkSetOverrideSystemProxySettings(CFDictionaryRef settings)
{
	@synchronized ([NSData class]) { proxyOverride = [(__bridge NSDictionary *)settings copy]; }
}

CFDictionaryRef _CFNetworkCopyHSTSPolicies(CFTypeRef session)
{
	return (CFDictionaryRef)CFBridgingRetain([(session ? ((__bridge CFNStorageSession *)session)->_hsts : [_NSHSTSStorage sharedPersistentStore]) _cfnPolicies]);
}

CFStringRef _CFNetworkCopyDefaultUserAgentString(void) { return (CFStringRef)CFBridgingRetain(CFNUserAgentString()); }
CFStringRef _CFNetworkCopyPreferredLanguageCode(void) { return (CFStringRef)CFBridgingRetain(CFNAcceptLanguage()); }

void _CFURLConnectionSetFrameworkStubs(const CFNKeychainCalls *calls)
{
	if (calls && !calls->version)
		CFNKeychain = *calls;
}
