/*
 * CFURLConnection and what goes with it, over NSURLConnection.  Ours, BSD-2-Clause.  The client structure is the CFURLConnectionClient of macOS: which field is
 * which callback, and with what arguments, was recorded from macOS 26.7.2 with a client of every version (urltest section "cfconnection" compares).  Versions
 * 0 to 6 are served; 7 and later answer through blocks, which we do not do: no connection is made for them.
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#import <objc/runtime.h>

enum { RETAIN = 2, RELEASE, DESCRIPTION, WILL_SEND, RESPONSE, DATA, UNUSED, FINISHED, FAILED, WILL_CACHE, CHALLENGE,
	SENT, CREDENTIAL_STORAGE, BODY_STREAM, CAN_AUTHENTICATE, WILL_CHALLENGE, DATA_ARRAY, FIELDS };

#define OUT(x) ((CFTypeRef)CFAutorelease(CFBridgingRetain(x)))
#define CONN(c) ((__bridge NSURLConnection *)(c))
#define CHALLENGE_(c) ((__bridge NSURLAuthenticationChallenge *)(c))

@interface CFNClient : NSObject {
@public
	void *_field[FIELDS];
}
@end

@implementation CFNClient
- (instancetype)initWithClient:(const void *)client
{
	static const int length[] = { 13, 13, 13, 15, 17, 18, 19 };
	const void *const *from = client;
	CFIndex version = from ? (CFIndex)from[0] : 0;
	if (!from || version < 0 || version > 6)
		return nil;
	if ((self = [super init])) {
		memcpy(_field, from, length[version] * sizeof(void *));
		if (_field[RETAIN])
			_field[1] = (void *)((const void *(*)(const void *))_field[RETAIN])(_field[1]);
	}
	return self;
}
- (void)dealloc
{
	if (_field[RELEASE])
		((void (*)(const void *))_field[RELEASE])(_field[1]);
}
- (BOOL)respondsToSelector:(SEL)s
{
	if (sel_isEqual(s, @selector(connection:willSendRequest:redirectResponse:))) return _field[WILL_SEND] != NULL;
	if (sel_isEqual(s, @selector(connection:didReceiveResponse:))) return _field[RESPONSE] != NULL;
	if (sel_isEqual(s, @selector(connection:didReceiveData:))) return _field[DATA] != NULL || _field[DATA_ARRAY] != NULL;
	if (sel_isEqual(s, @selector(connectionDidFinishLoading:))) return _field[FINISHED] != NULL;
	if (sel_isEqual(s, @selector(connection:didFailWithError:))) return _field[FAILED] != NULL;
	if (sel_isEqual(s, @selector(connection:willCacheResponse:))) return _field[WILL_CACHE] != NULL;
	if (sel_isEqual(s, @selector(connectionShouldUseCredentialStorage:))) return _field[CREDENTIAL_STORAGE] != NULL;
	if (sel_isEqual(s, @selector(connection:didSendBodyData:totalBytesWritten:totalBytesExpectedToWrite:))) return _field[SENT] != NULL;
	if (sel_isEqual(s, @selector(connection:willSendRequestForAuthenticationChallenge:))) return _field[WILL_CHALLENGE] != NULL;
	if (sel_isEqual(s, @selector(connection:didReceiveAuthenticationChallenge:))) return _field[CHALLENGE] != NULL;
	if (sel_isEqual(s, @selector(connection:canAuthenticateAgainstProtectionSpace:))) return _field[CAN_AUTHENTICATE] != NULL;
	return [super respondsToSelector:s];
}
#define INFO _field[1]
#define C (__bridge CFTypeRef)connection
- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)q redirectResponse:(NSURLResponse *)r
{
	/* the callback gives back a request it retained, or nothing to stop there */
	return CFBridgingRelease(((CFTypeRef (*)(CFTypeRef, CFTypeRef, CFTypeRef, void *))_field[WILL_SEND])(C, (__bridge CFTypeRef)q, (__bridge CFTypeRef)r, INFO));
}
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection
{
	return ((Boolean (*)(CFTypeRef, void *))_field[CREDENTIAL_STORAGE])(C, INFO);
}
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)r
{
	((void (*)(CFTypeRef, CFTypeRef, void *))_field[RESPONSE])(C, (__bridge CFTypeRef)r, INFO);
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)d
{
	if (_field[DATA_ARRAY])
		((void (*)(CFTypeRef, CFArrayRef, void *))_field[DATA_ARRAY])(C, (__bridge CFArrayRef)@[d], INFO);
	else
		((void (*)(CFTypeRef, CFDataRef, CFIndex, void *))_field[DATA])(C, (__bridge CFDataRef)d, (CFIndex)d.length, INFO);
}
- (void)connectionDidFinishLoading:(NSURLConnection *)connection
{
	((void (*)(CFTypeRef, void *))_field[FINISHED])(C, INFO);
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)e
{
	/* the C client hears the domain of CFNetwork, with the code and the dictionary of the URL error */
	if ([e.domain isEqual:NSURLErrorDomain])
		e = [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:e.code userInfo:e.userInfo];
	((void (*)(CFTypeRef, CFErrorRef, void *))_field[FAILED])(C, (__bridge CFErrorRef)e, INFO);
}
- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)r
{
	return CFBridgingRelease(((CFTypeRef (*)(CFTypeRef, CFTypeRef, void *))_field[WILL_CACHE])(C, (__bridge CFTypeRef)r, INFO));
}
- (void)connection:(NSURLConnection *)connection didSendBodyData:(NSInteger)n totalBytesWritten:(NSInteger)total totalBytesExpectedToWrite:(NSInteger)expected
{
	((void (*)(CFTypeRef, CFIndex, CFIndex, CFIndex, void *))_field[SENT])(C, n, total, expected, INFO);
}
- (BOOL)connection:(NSURLConnection *)connection canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space
{
	return ((Boolean (*)(CFTypeRef, CFTypeRef, void *))_field[CAN_AUTHENTICATE])(C, (__bridge CFTypeRef)space, INFO);
}
- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
	((void (*)(CFTypeRef, CFTypeRef, void *))_field[WILL_CHALLENGE])(C, (__bridge CFTypeRef)ch, INFO);
}
- (void)connection:(NSURLConnection *)connection didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
	((void (*)(CFTypeRef, CFTypeRef, void *))_field[CHALLENGE])(C, (__bridge CFTypeRef)ch, INFO);
}
@end

/* ---- the connection */
CFTypeRef CFURLConnectionCreateWithProperties(CFAllocatorRef a, CFTypeRef request, const void *client, CFDictionaryRef properties)
{
	CFNClient *delegate = [[CFNClient alloc] initWithClient:client];
	if (!delegate || !request)
		return NULL;
	return CFBridgingRetain([[NSURLConnection alloc] initWithRequest:(__bridge NSURLRequest *)request delegate:delegate startImmediately:NO]);
}
CFTypeRef CFURLConnectionCreate(CFAllocatorRef a, CFTypeRef request, const void *client) { return CFURLConnectionCreateWithProperties(a, request, client, NULL); }
void CFURLConnectionStart(CFTypeRef c) { [CONN(c) start]; }
void CFURLConnectionCancel(CFTypeRef c) { [CONN(c) cancel]; }
void CFURLConnectionScheduleWithRunLoop(CFTypeRef c, CFRunLoopRef loop, CFStringRef mode)
{
	[CONN(c) _cfnSchedule:loop mode:mode add:YES];
}
void CFURLConnectionUnscheduleFromRunLoop(CFTypeRef c, CFRunLoopRef loop, CFStringRef mode)
{
	[CONN(c) _cfnSchedule:loop mode:mode add:NO];
}
void CFURLConnectionSetDelegateDispatchQueue(CFTypeRef c, dispatch_queue_t queue)
{
	NSOperationQueue *q = nil;
	if (queue) {
		q = [NSOperationQueue new];
		q.maxConcurrentOperationCount = 1;
		q.underlyingQueue = queue;
	}
	[CONN(c) setDelegateQueue:q];
}
CFDataRef CFURLConnectionSendSynchronousRequest(CFTypeRef request, CFTypeRef *response, CFErrorRef *error, CFTimeInterval timeout)
{
	NSURLResponse *r = nil;
	NSError *e = nil;
	NSMutableURLRequest *q = [(__bridge NSURLRequest *)request mutableCopy];
	if (timeout > 0)
		q.timeoutInterval = timeout;
	NSData *d = [NSURLConnection sendSynchronousRequest:q returningResponse:&r error:&e];
	if (response)
		*response = r ? CFBridgingRetain(r) : NULL;
	if (error)
		*error = e ? (CFErrorRef)CFBridgingRetain(e) : NULL;
	return d ? (CFDataRef)CFBridgingRetain(d) : NULL;
}

/* ---- challenges */
void CFURLConnectionUseCredential(CFTypeRef c, CFTypeRef credential, CFTypeRef ch)
{
	[CHALLENGE_(ch).sender useCredential:(__bridge NSURLCredential *)credential forAuthenticationChallenge:CHALLENGE_(ch)];
}
void CFURLConnectionPerformDefaultHandlingForChallenge(CFTypeRef c, CFTypeRef ch) { [CHALLENGE_(ch).sender performDefaultHandlingForAuthenticationChallenge:CHALLENGE_(ch)]; }
void CFURLConnectionRejectChallenge(CFTypeRef c, CFTypeRef ch) { [CHALLENGE_(ch).sender rejectProtectionSpaceAndContinueWithChallenge:CHALLENGE_(ch)]; }
CFTypeRef CFURLAuthChallengeGetProtectionSpace(CFTypeRef ch) { return (__bridge CFTypeRef)CHALLENGE_(ch).protectionSpace; }

/* the schemes by number, as CFNetwork counts them */
static NSArray *schemes(void)
{
	return @[@"", NSURLAuthenticationMethodDefault, NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodHTMLForm,
		NSURLAuthenticationMethodNTLM, NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodClientCertificate, NSURLAuthenticationMethodServerTrust];
}
#define SPACE(s) ((__bridge NSURLProtectionSpace *)(s))
CFTypeRef CFURLProtectionSpaceCreate(CFAllocatorRef a, CFStringRef host, CFIndex port, CFIndex type, CFStringRef realm, CFIndex scheme)
{
	/* 1 http, 2 https, 3 ftp, 4 ftps, 5 http proxy, 6 https proxy, 7 ftp proxy, 8 SOCKS proxy; a proxy keeps no realm */
	NSString *method = scheme > 0 && scheme < (CFIndex)schemes().count ? schemes()[scheme] : NSURLAuthenticationMethodDefault;
	NSString *protocols[] = { @"http", @"https", @"ftp", @"ftps" };
	NSString *proxies[] = { NSURLProtectionSpaceHTTPProxy, NSURLProtectionSpaceHTTPSProxy, NSURLProtectionSpaceFTPProxy, NSURLProtectionSpaceSOCKSProxy };
	NSURLProtectionSpace *s = nil;
	if (type >= 5 && type <= 8)
		s = [[NSURLProtectionSpace alloc] initWithProxyHost:(__bridge NSString *)host port:port type:proxies[type - 5] realm:nil authenticationMethod:method];
	else
		s = [[NSURLProtectionSpace alloc] initWithHost:(__bridge NSString *)host port:port protocol:type >= 1 && type <= 4 ? protocols[type - 1] : nil
			realm:(__bridge NSString *)realm authenticationMethod:method];
	return CFBridgingRetain(s);
}
CFStringRef CFURLProtectionSpaceGetHost(CFTypeRef s) { return (__bridge CFStringRef)SPACE(s).host; }
CFIndex CFURLProtectionSpaceGetAuthenticationScheme(CFTypeRef s)
{
	NSUInteger i = [schemes() indexOfObject:SPACE(s).authenticationMethod ?: @""];
	return i == NSNotFound ? 1 : (CFIndex)i;
}
SecTrustRef CFURLProtectionSpaceGetServerTrust(CFTypeRef s) { return SPACE(s).serverTrust; }

/* ---- credentials */
CFStringRef CFURLCredentialGetUsername(CFTypeRef c) { return (__bridge CFStringRef)((__bridge NSURLCredential *)c).user; }
CFStringRef CFURLCredentialCopyPassword(CFTypeRef c)
{
	NSString *p = ((__bridge NSURLCredential *)c).password;
	return p ? (CFStringRef)CFBridgingRetain([p copy]) : NULL;
}
