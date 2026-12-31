/*
 * NSURLSession over HTTP/1.1: data, upload and download tasks with completion handlers or delegates.  The connection is a CFStream socket pair (TLS through
 * Security, proxies from the system), one per request; each task runs on a thread of its own.  Not here yet: HTTP/2, connection reuse, authentication
 * challenges, background sessions, streamed bodies, WebSocket tasks.  Ours, BSD-2-Clause.
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#import <Security/Security.h>
#import <Security/SecureTransport.h>
#include <zlib.h>
#include <unistd.h>

#ifndef CFN_TEST
const int64_t NSURLSessionTransferSizeUnknown = -1LL;
const float NSURLSessionTaskPriorityDefault = 0.5, NSURLSessionTaskPriorityLow = 0.25, NSURLSessionTaskPriorityHigh = 0.75;
#endif

@interface NSHTTPCookieStorage (CFNSession)
- (instancetype)_initCFNFile:(NSString *)file;
@end

/* ---- the configuration ---- */

@interface NSURLSessionConfiguration () {
@public
	NSString *_identifier;
	NSURLRequestCachePolicy _cachePolicy;
	NSTimeInterval _requestTimeout, _resourceTimeout;
	NSURLRequestNetworkServiceType _service;
	BOOL _cellular, _expensive, _constrained, _waits, _discretionary, _launchEvents, _pipelining, _setCookies;
	NSDictionary *_proxies, *_headers;
	NSHTTPCookieAcceptPolicy _cookiePolicy;
	NSHTTPCookieStorage *_cookies;
	NSURLCredentialStorage *_credentials;
	NSURLCache *_cache;
	NSInteger _perHost;
	NSArray *_protocols;
}
@end

@implementation NSURLSessionConfiguration

static NSURLSessionConfiguration *blank(Class c)
{
	NSURLSessionConfiguration *s = [[c alloc] init];
	s->_requestTimeout = 60;
	s->_resourceTimeout = 7 * 24 * 3600;
	s->_cellular = s->_expensive = s->_constrained = s->_setCookies = s->_launchEvents = YES;
	s->_perHost = 6;
	s->_cookiePolicy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
	return s;
}

+ (NSURLSessionConfiguration *)defaultSessionConfiguration
{
	NSURLSessionConfiguration *s = blank(self);
	s->_cookies = [NSHTTPCookieStorage sharedHTTPCookieStorage];
	s->_cache = [NSURLCache sharedURLCache];
	return s;
}
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration
{
	NSURLSessionConfiguration *s = blank(self);
	s->_cookies = [[NSHTTPCookieStorage alloc] _initCFNFile:nil];
	s->_cache = [[NSURLCache alloc] initWithMemoryCapacity:512000 diskCapacity:0 diskPath:nil];
	return s;
}
+ (NSURLSessionConfiguration *)backgroundSessionConfigurationWithIdentifier:(NSString *)i
{
	NSURLSessionConfiguration *s = [self defaultSessionConfiguration];
	s->_identifier = [i copy];
	return s;
}

- (id)copyWithZone:(NSZone *)z
{
	NSURLSessionConfiguration *s = [[[self class] allocWithZone:z] init];
	s->_identifier = _identifier; s->_cachePolicy = _cachePolicy; s->_requestTimeout = _requestTimeout; s->_resourceTimeout = _resourceTimeout; s->_service = _service;
	s->_cellular = _cellular; s->_expensive = _expensive; s->_constrained = _constrained; s->_waits = _waits; s->_discretionary = _discretionary; s->_launchEvents = _launchEvents;
	s->_pipelining = _pipelining; s->_setCookies = _setCookies; s->_proxies = _proxies; s->_headers = _headers; s->_cookiePolicy = _cookiePolicy; s->_cookies = _cookies;
	s->_credentials = _credentials; s->_cache = _cache; s->_perHost = _perHost; s->_protocols = _protocols;
	return s;
}

- (NSString *)identifier { return _identifier; }
- (NSURLRequestCachePolicy)requestCachePolicy { return _cachePolicy; }
- (void)setRequestCachePolicy:(NSURLRequestCachePolicy)v { _cachePolicy = v; }
- (NSTimeInterval)timeoutIntervalForRequest { return _requestTimeout; }
- (void)setTimeoutIntervalForRequest:(NSTimeInterval)v { _requestTimeout = v; }
- (NSTimeInterval)timeoutIntervalForResource { return _resourceTimeout; }
- (void)setTimeoutIntervalForResource:(NSTimeInterval)v { _resourceTimeout = v; }
- (NSURLRequestNetworkServiceType)networkServiceType { return _service; }
- (void)setNetworkServiceType:(NSURLRequestNetworkServiceType)v { _service = v; }
- (BOOL)allowsCellularAccess { return _cellular; }
- (void)setAllowsCellularAccess:(BOOL)v { _cellular = v; }
- (BOOL)allowsExpensiveNetworkAccess { return _expensive; }
- (void)setAllowsExpensiveNetworkAccess:(BOOL)v { _expensive = v; }
- (BOOL)allowsConstrainedNetworkAccess { return _constrained; }
- (void)setAllowsConstrainedNetworkAccess:(BOOL)v { _constrained = v; }
- (BOOL)waitsForConnectivity { return _waits; }
- (void)setWaitsForConnectivity:(BOOL)v { _waits = v; }
- (BOOL)isDiscretionary { return _discretionary; }
- (void)setDiscretionary:(BOOL)v { _discretionary = v; }
- (BOOL)sessionSendsLaunchEvents { return _launchEvents; }
- (void)setSessionSendsLaunchEvents:(BOOL)v { _launchEvents = v; }
- (NSDictionary *)connectionProxyDictionary { return _proxies; }
- (void)setConnectionProxyDictionary:(NSDictionary *)v { _proxies = [v copy]; }
- (BOOL)HTTPShouldUsePipelining { return _pipelining; }
- (void)setHTTPShouldUsePipelining:(BOOL)v { _pipelining = v; }
- (BOOL)HTTPShouldSetCookies { return _setCookies; }
- (void)setHTTPShouldSetCookies:(BOOL)v { _setCookies = v; }
- (NSHTTPCookieAcceptPolicy)HTTPCookieAcceptPolicy { return _cookiePolicy; }
- (void)setHTTPCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)v { _cookiePolicy = v; }
- (NSDictionary *)HTTPAdditionalHeaders { return _headers; }
- (void)setHTTPAdditionalHeaders:(NSDictionary *)v { _headers = [v copy]; }
- (NSInteger)HTTPMaximumConnectionsPerHost { return _perHost; }
- (void)setHTTPMaximumConnectionsPerHost:(NSInteger)v { _perHost = v; }
- (NSHTTPCookieStorage *)HTTPCookieStorage { return _cookies; }
- (void)setHTTPCookieStorage:(NSHTTPCookieStorage *)v { _cookies = v; }
- (NSURLCredentialStorage *)URLCredentialStorage { return _credentials; }
- (void)setURLCredentialStorage:(NSURLCredentialStorage *)v { _credentials = v; }
- (NSURLCache *)URLCache { return _cache; }
- (void)setURLCache:(NSURLCache *)v { _cache = v; }
- (NSArray *)protocolClasses { return _protocols; }
- (void)setProtocolClasses:(NSArray *)v { _protocols = [v copy]; }

@end

/* ---- tasks and the session ---- */

typedef void (^DataHandler)(NSData *, NSURLResponse *, NSError *);
typedef void (^DownloadHandler)(NSURL *, NSURLResponse *, NSError *);
enum { KIND_DATA, KIND_UPLOAD, KIND_DOWNLOAD };

@interface NSURLSession () {
@public
	NSURLSessionConfiguration *_configuration;
	NSOperationQueue *_queue;
	id<NSURLSessionDelegate> _delegate;
	NSMutableArray *_tasks;
	NSUInteger _next;
	BOOL _invalid, _shared;
	NSString *_description;
}
@end

@interface NSURLSessionTask () {
@public
	NSURLSession *_session;	/* until the task is done */
	int _kind;
	NSUInteger _identifier;
	NSURLRequest *_original, *_current;
	NSURLResponse *_response;
	NSError *_error;
	NSData *_upload;
	id _handler;
	NSString *_description;
	float _priority;
	int64_t _received, _sent, _expectedReceive, _expectedSend;
	_Atomic(int) _state, _cancelled;
	BOOL _started;
	/* of the failure, for the error's user info */
	int _streamDomain, _streamError;
	id _trust;	/* SecTrustRef */
	NSString *_name;	/* "LocalDataTask <UUID>.<n>" */
}
@end

/* the sender of the challenges a delegate is given; answers come through the completion handler */
@interface CFNChallengeSender : NSObject <NSURLAuthenticationChallengeSender>
@end
@implementation CFNChallengeSender
- (void)useCredential:(NSURLCredential *)c forAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
@end

@interface NSURLSession (CFNTasks)
- (void)_cfnDone:(NSURLSessionTask *)t;
@end

@implementation NSURLSessionTask
- (NSUInteger)taskIdentifier { return _identifier; }
- (NSURLRequest *)originalRequest { return _original; }
- (NSURLRequest *)currentRequest { return _current; }
- (NSURLResponse *)response { return _response; }
- (NSError *)error { return _error; }
- (NSURLSessionTaskState)state { return _state; }
- (NSString *)taskDescription { return _description; }
- (void)setTaskDescription:(NSString *)d { _description = [d copy]; }
- (float)priority { return _priority; }
- (void)setPriority:(float)p { _priority = p; }
- (int64_t)countOfBytesReceived { return _received; }
- (int64_t)countOfBytesSent { return _sent; }
- (int64_t)countOfBytesExpectedToReceive { return _expectedReceive; }
- (int64_t)countOfBytesExpectedToSend { return _expectedSend; }
- (id)copyWithZone:(NSZone *)z { return self; }

- (void)resume
{
	@synchronized (self) {
		if (_state == NSURLSessionTaskStateCanceling || _state == NSURLSessionTaskStateCompleted)
			return;
		_state = NSURLSessionTaskStateRunning;
		if (_started)
			return;
		_started = YES;
	}
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ [self _cfnRun]; });
}
- (void)suspend
{
	@synchronized (self) {
		if (_state == NSURLSessionTaskStateRunning && !_started)
			_state = NSURLSessionTaskStateSuspended;
	}
}
- (void)cancel
{
	BOOL start = NO;
	@synchronized (self) {
		if (_state == NSURLSessionTaskStateCompleted || _cancelled)
			return;
		_cancelled = 1;
		_state = NSURLSessionTaskStateCanceling;
		if (!_started)
			_started = start = YES;
	}
	if (start)
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ [self _cfnRun]; });
}

/* on the delegate queue, waited for: the order of the callbacks is the order of the calls */
- (void)_cfnOnQueue:(void (^)(void))block
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[_session->_queue addOperationWithBlock:^{ block(); dispatch_semaphore_signal(done); }];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

- (NSError *)_cfnError:(NSInteger)code
{
	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	if (_streamError) {
		info[@"_kCFStreamErrorDomainKey"] = @(_streamDomain);
		info[@"_kCFStreamErrorCodeKey"] = @(_streamError);
	}
	NSString *task = _name;
	if (task) {
		info[@"_NSURLErrorFailingURLSessionTaskErrorKey"] = task;
		info[@"_NSURLErrorRelatedURLSessionTaskErrorKey"] = @[task];
	}
	/* a proxy that cannot be reached or that refuses the tunnel: CFNetwork's own error, without URL or text */
	if (code == CFN_HTTP_PROXY_FAILURE || code == CFN_HTTPS_PROXY_FAILURE)
		return [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:code userInfo:info];

	static NSDictionary *messages;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		messages = @{@(NSURLErrorCancelled): @"cancelled", @(NSURLErrorTimedOut): @"The request timed out.", @(NSURLErrorUnsupportedURL): @"unsupported URL",
			@(NSURLErrorCannotFindHost): @"A server with the specified hostname could not be found.", @(NSURLErrorCannotConnectToHost): @"Could not connect to the server.",
			@(NSURLErrorNetworkConnectionLost): @"The network connection was lost.", @(NSURLErrorHTTPTooManyRedirects): @"too many HTTP redirects",
			@(NSURLErrorResourceUnavailable): @"resource unavailable", @(NSURLErrorBadServerResponse): @"There was a problem communicating with the secure server.",
			@(NSURLErrorSecureConnectionFailed): @"A TLS error caused the secure connection to fail."};
	});
	NSURL *url = _current.URL;
	if (url) {
		info[NSURLErrorFailingURLErrorKey] = url;
		info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString;
	}
	if (messages[@(code)])
		info[NSLocalizedDescriptionKey] = messages[@(code)];
	if (code == NSURLErrorServerCertificateUntrusted) {
		info[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"The certificate for this server is invalid. You might be connecting to a server that is pretending to be \u201c%@\u201d which could put your confidential information at risk.", url.host];
		info[NSLocalizedRecoverySuggestionErrorKey] = @"Would you like to connect to the server anyway?";
		info[@"NSErrorClientCertificateStateKey"] = @0;
		if (_trust) {
			SecTrustRef trust = (__bridge SecTrustRef)_trust;
			NSMutableArray *chain = [NSMutableArray array];
			for (CFIndex i = 0; i < SecTrustGetCertificateCount(trust); i++)
				[chain addObject:(__bridge id)SecTrustGetCertificateAtIndex(trust, i)];
			info[NSURLErrorFailingURLPeerTrustErrorKey] = _trust;
			info[@"NSErrorPeerCertificateChainKey"] = chain;
		}
	}
	if (code != NSURLErrorCancelled) {
		NSMutableDictionary *under = [NSMutableDictionary dictionary];
		under[@"_kCFStreamErrorDomainKey"] = info[@"_kCFStreamErrorDomainKey"];
		under[@"_kCFStreamErrorCodeKey"] = info[@"_kCFStreamErrorCodeKey"];
		info[NSUnderlyingErrorKey] = [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:code userInfo:under];
	}
	return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}

- (NSInteger)_cfnStreamCode:(CFStreamError)e connected:(BOOL)connected
{
	_streamDomain = (int)e.domain;
	_streamError = e.error;
	if (e.domain == kCFStreamErrorDomainSSL)
		return NSURLErrorSecureConnectionFailed;
	if (e.domain == kCFStreamErrorDomainNetDB || e.domain == 12 /* net services */) {
		_streamDomain = 12;	/* what NSURLSession says: kCFHostErrorUnknown */
		_streamError = 8;
		return NSURLErrorCannotFindHost;
	}
	if (e.domain == kCFStreamErrorDomainPOSIX && e.error == ETIMEDOUT)
		return NSURLErrorTimedOut;
	return connected ? NSURLErrorNetworkConnectionLost : NSURLErrorCannotConnectToHost;
}

/* 0 when the server's certificates are accepted, by the delegate or by the system; else the NSURLError */
- (NSInteger)_cfnCheck:(SecTrustRef)trust host:(NSString *)host port:(NSInteger)port
{
	SecPolicyRef policy = SecPolicyCreateSSL(true, (__bridge CFStringRef)host);
	SecTrustSetPolicies(trust, policy);
	CFRelease(policy);

	NSURLSession *session = _session;
	id delegate = session->_delegate;
	BOOL bySession = [delegate respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)];
	if (bySession || [delegate respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)]) {
		NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] initWithHost:host port:port protocol:NSURLProtectionSpaceHTTPS realm:nil authenticationMethod:NSURLAuthenticationMethodServerTrust];
		[space _cfnSetServerTrust:trust];
		NSURLAuthenticationChallenge *challenge = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:nil previousFailureCount:0
			failureResponse:nil error:nil sender:[CFNChallengeSender new]];
		__block NSURLSessionAuthChallengeDisposition disposition = NSURLSessionAuthChallengePerformDefaultHandling;
		__block NSURLCredential *credential = nil;
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		void (^answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *) = ^(NSURLSessionAuthChallengeDisposition d, NSURLCredential *c) {
			disposition = d;
			credential = c;
			dispatch_semaphore_signal(done);
		};
		[session->_queue addOperationWithBlock:^{
			if (bySession)
				[delegate URLSession:session didReceiveChallenge:challenge completionHandler:answer];
			else
				[delegate URLSession:session task:self didReceiveChallenge:challenge completionHandler:answer];
		}];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
		if (disposition == NSURLSessionAuthChallengeCancelAuthenticationChallenge)
			return NSURLErrorCancelled;
		if (disposition == NSURLSessionAuthChallengeUseCredential && credential)
			return 0;
	}
	CFErrorRef error = NULL;
	if (SecTrustEvaluateWithError(trust, &error))
		return 0;
	CFIndex why = error ? CFErrorGetCode(error) : 0;
	if (error)
		CFRelease(error);
	_streamDomain = kCFStreamErrorDomainSSL;
	_streamError = why == errSecCertificateExpired ? errSSLCertExpired : why == errSecHostNameMismatch ? errSSLHostNameMismatch : errSSLXCertChainInvalid;
	_trust = (__bridge id)trust;
	return NSURLErrorServerCertificateUntrusted;
}

/* ---- one request on one connection ---- */

typedef struct {
	CFReadStreamRef in;
	CFWriteStreamRef out;
	CFAbsoluteTime last;	/* of the last progress: the time-out is for a silence */
	NSTimeInterval timeout;
	BOOL connected;
} Connection;

/* 0, or the NSURLError; waits a little */
- (NSInteger)_cfnWait:(Connection *)c
{
	if (_cancelled)
		return NSURLErrorCancelled;
	if (c->timeout > 0 && CFAbsoluteTimeGetCurrent() - c->last > c->timeout)
		return NSURLErrorTimedOut;
	usleep(2000);
	return 0;
}

- (NSInteger)_cfnSend:(Connection *)c bytes:(const uint8_t *)p length:(size_t)n
{
	while (n) {
		CFStreamStatus s = CFWriteStreamGetStatus(c->out);
		if (s == kCFStreamStatusError)
			return [self _cfnStreamCode:CFWriteStreamGetError(c->out) connected:c->connected];
		if (s == kCFStreamStatusClosed)
			return NSURLErrorNetworkConnectionLost;
		if (!CFWriteStreamCanAcceptBytes(c->out)) {
			NSInteger e = [self _cfnWait:c];
			if (e)
				return e;
			continue;
		}
		CFIndex w = CFWriteStreamWrite(c->out, p, n);
		if (w <= 0)
			return [self _cfnStreamCode:CFWriteStreamGetError(c->out) connected:c->connected];
		c->connected = YES;
		c->last = CFAbsoluteTimeGetCurrent();
		p += w;
		n -= w;
	}
	return 0;
}

/* more bytes into data; *end when the server has closed */
- (NSInteger)_cfnReceive:(Connection *)c into:(NSMutableData *)data end:(BOOL *)end
{
	for (;;) {
		CFStreamStatus s = CFReadStreamGetStatus(c->in);
		if (s == kCFStreamStatusError)
			return [self _cfnStreamCode:CFReadStreamGetError(c->in) connected:c->connected];
		if (s == kCFStreamStatusAtEnd || s == kCFStreamStatusClosed) {
			*end = YES;
			return 0;
		}
		if (CFReadStreamHasBytesAvailable(c->in)) {
			uint8_t buf[32768];
			CFIndex r = CFReadStreamRead(c->in, buf, sizeof(buf));
			if (r < 0)
				return [self _cfnStreamCode:CFReadStreamGetError(c->in) connected:c->connected];
			if (r == 0)
				*end = YES;
			else
				[data appendBytes:buf length:r];
			c->last = CFAbsoluteTimeGetCurrent();
			return 0;
		}
		NSInteger e = [self _cfnWait:c];
		if (e)
			return e;
	}
}

static void pacDone(void *info, CFArrayRef proxies, CFErrorRef error)
{
	NSArray *__strong *result = (NSArray *__strong *)info;
	*result = proxies ? [(__bridge NSArray *)proxies copy] : @[];
}

/* the proxy to use, or nil for none */
- (NSDictionary *)_cfnProxyFor:(NSURL *)url
{
	NSDictionary *settings = _session->_configuration->_proxies;
	if (!settings)
		settings = CFBridgingRelease(CFNetworkCopySystemProxySettings());
	if (!settings)
		return nil;
	NSArray *list = CFBridgingRelease(CFNetworkCopyProxiesForURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)settings));
	NSDictionary *p = list.firstObject;
	NSString *type = p[(__bridge id)kCFProxyTypeKey];
	if ([type isEqual:(__bridge id)kCFProxyTypeAutoConfigurationURL] || [type isEqual:(__bridge id)kCFProxyTypeAutoConfigurationJavaScript]) {
		NSArray *found = nil;
		CFStreamClientContext context = { 0, &found, NULL, NULL, NULL };
		CFRunLoopSourceRef source = [type isEqual:(__bridge id)kCFProxyTypeAutoConfigurationURL]
			? CFNetworkExecuteProxyAutoConfigurationURL((__bridge CFURLRef)p[(__bridge id)kCFProxyAutoConfigurationURLKey], (__bridge CFURLRef)url, pacDone, &context)
			: CFNetworkExecuteProxyAutoConfigurationScript((__bridge CFStringRef)p[(__bridge id)kCFProxyAutoConfigurationJavaScriptKey], (__bridge CFURLRef)url, pacDone, &context);
		if (!source)
			return nil;
		CFStringRef mode = CFSTR("com.apple.CFNetwork.pac");
		CFRunLoopAddSource(CFRunLoopGetCurrent(), source, mode);
		for (CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 30; !found && !_cancelled && CFAbsoluteTimeGetCurrent() < end; )
			CFRunLoopRunInMode(mode, 0.05, true);
		CFRunLoopSourceInvalidate(source);
		p = found.firstObject;
		type = p[(__bridge id)kCFProxyTypeKey];
	}
	if ([type isEqual:(__bridge id)kCFProxyTypeHTTP] || [type isEqual:(__bridge id)kCFProxyTypeHTTPS] || [type isEqual:(__bridge id)kCFProxyTypeSOCKS])
		return p;
	return nil;
}

- (NSData *)_cfnHead:(NSURLRequest *)q body:(NSData *)body proxy:(BOOL)absolute
{
	NSURL *url = q.URL;
	NSString *scheme = url.scheme.lowercaseString, *host = url.host;
	if ([host containsString:@":"])
		host = [NSString stringWithFormat:@"[%@]", host];
	if (url.port && url.port.intValue != ([scheme isEqual:@"https"] ? 443 : 80))
		host = [NSString stringWithFormat:@"%@:%@", host, url.port];
	/* the path and query as they stand in the URL, still percent-encoded */
	NSURLComponents *parts = [NSURLComponents componentsWithURL:url.absoluteURL resolvingAgainstBaseURL:NO];
	NSString *target = parts.percentEncodedPath.length ? parts.percentEncodedPath : @"/";
	if (parts.percentEncodedQuery)
		target = [target stringByAppendingFormat:@"?%@", parts.percentEncodedQuery];
	if (absolute)
		target = [NSString stringWithFormat:@"%@://%@%@", scheme, host, target];

	NSMutableDictionary *h = [q.allHTTPHeaderFields mutableCopy] ?: [NSMutableDictionary dictionary];
	void (^ifMissing)(NSString *, NSString *) = ^(NSString *k, NSString *v) {
		if (!CFNHeaderKey(h, k))
			h[k] = v;
	};
	NSDictionary *extra = _session->_configuration->_headers;
	for (NSString *k in extra)
		ifMissing(k, [extra[k] description]);
	ifMissing(@"Host", host);
	ifMissing(@"Accept", @"*/*");
	ifMissing(@"User-Agent", [NSString stringWithFormat:@"%@ (unknown version) CFNetwork/129.20", CFNProcessName()]);
	ifMissing(@"Accept-Language", [NSLocale.preferredLanguages.firstObject lowercaseString] ?: @"en");
	ifMissing(@"Accept-Encoding", @"gzip, deflate");
	ifMissing(@"Connection", @"keep-alive");
	if (absolute)
		ifMissing(@"Proxy-Connection", @"keep-alive");
	NSString *method = q.HTTPMethod.uppercaseString;
	if (body.length)
		ifMissing(@"Content-Type", @"application/x-www-form-urlencoded");
	if (body || [method isEqual:@"POST"] || [method isEqual:@"PUT"] || [method isEqual:@"DELETE"])
		ifMissing(@"Content-Length", [NSString stringWithFormat:@"%lu", (unsigned long)body.length]);
	NSHTTPCookieStorage *jar = _session->_configuration->_cookies;
	if (q.HTTPShouldHandleCookies && _session->_configuration->_setCookies && jar) {
		NSDictionary *c = [NSHTTPCookie requestHeaderFieldsWithCookies:[jar cookiesForURL:url]];
		if (c[@"Cookie"])
			ifMissing(@"Cookie", c[@"Cookie"]);
	}
	NSMutableString *s = [NSMutableString stringWithFormat:@"%@ %@ HTTP/1.1\r\n", q.HTTPMethod, target];
	for (NSString *k in h) {
		NSString *v = h[k];
		if ([v rangeOfString:@"\n"].location == NSNotFound && [v rangeOfString:@"\r"].location == NSNotFound && [k rangeOfString:@"\n"].location == NSNotFound)
			[s appendFormat:@"%@: %@\r\n", k, v];
	}
	[s appendString:@"\r\n"];
	return [s dataUsingEncoding:NSUTF8StringEncoding];
}

/* the header block "HTTP/1.1 200 OK\r\nName: value\r\n..."; several headers of one name are joined with ", " */
static NSInteger parseHead(NSString *head, NSMutableDictionary *h)
{
	NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
	NSArray *status = [lines.firstObject componentsSeparatedByString:@" "];
	if (status.count < 2 || ![status[0] hasPrefix:@"HTTP/"])
		return -1;
	for (NSUInteger i = 1; i < lines.count; i++) {
		NSString *l = lines[i];
		NSRange colon = [l rangeOfString:@":"];
		if (colon.location == NSNotFound)
			continue;
		NSString *k = [l substringToIndex:colon.location];
		NSString *v = [[l substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		NSString *old = CFNHeaderKey(h, k);
		if (old)
			h[old] = [NSString stringWithFormat:@"%@, %@", h[old], v];
		else
			h[k] = v;
	}
	return [status[1] integerValue];
}

/* gzip and deflate (with or without the zlib header) */
static NSData *inflateBody(NSData *in, BOOL raw)
{
	z_stream z = {0};
	if (inflateInit2(&z, raw ? -15 : 15 + 32) != Z_OK)
		return nil;
	NSMutableData *out = [NSMutableData data];
	uint8_t buf[32768];
	z.next_in = (Bytef *)in.bytes;
	z.avail_in = (uInt)in.length;
	int r;
	do {
		z.next_out = buf;
		z.avail_out = sizeof(buf);
		r = inflate(&z, Z_NO_FLUSH);
		if (r != Z_OK && r != Z_STREAM_END)
			break;
		[out appendBytes:buf length:sizeof(buf) - z.avail_out];
	} while (r != Z_STREAM_END && (z.avail_in || !z.avail_out));
	inflateEnd(&z);
	return r == Z_STREAM_END ? out : nil;
}

/*
 * Sends q and reads the answer.  Returns 0 and fills response and body (decoded), or the NSURLError.  wire: the bytes of the body as they came.
 */
- (NSInteger)_cfnExchange:(NSURLRequest *)q body:(NSData *)body response:(NSHTTPURLResponse **)response data:(NSData **)result wire:(NSUInteger *)wire
{
	NSURL *url = q.URL;
	NSString *scheme = url.scheme.lowercaseString;
	BOOL tls = [scheme isEqual:@"https"];
	UInt32 port = url.port ? url.port.unsignedIntValue : tls ? 443 : 80;
	NSDictionary *proxy = [self _cfnProxyFor:url];
	BOOL socks = [proxy[(__bridge id)kCFProxyTypeKey] isEqual:(__bridge id)kCFProxyTypeSOCKS];
	BOOL absolute = proxy && !socks && !tls;
	NSString *proxyHost = proxy[(__bridge id)kCFProxyHostNameKey];
	NSNumber *proxyPort = proxy[(__bridge id)kCFProxyPortNumberKey];
	/* what a failure to get through an HTTP proxy is called */
	NSInteger proxyFailure = !proxy || socks ? 0 : tls ? CFN_HTTPS_PROXY_FAILURE : CFN_HTTP_PROXY_FAILURE;
	int proxyStream = tls ? -2096 : -2094;	/* kCFStreamErrorHTTPSProxy..., under domain 4 */
	NSString *host = url.host;
	_streamDomain = _streamError = 0;
	_trust = nil;
	Connection c = { .timeout = q.timeoutInterval, .last = CFAbsoluteTimeGetCurrent() };
	/* a request without a time-out of its own takes the session's */
	if (c.timeout == 60)
		c.timeout = _session->_configuration->_requestTimeout;
	if (absolute)
		CFStreamCreatePairWithSocketToHost(NULL, (__bridge CFStringRef)proxyHost, proxyPort.unsignedIntValue, &c.in, &c.out);
	else
		CFStreamCreatePairWithSocketToHost(NULL, (__bridge CFStringRef)host, port, &c.in, &c.out);
	if (!c.in || !c.out)
		return NSURLErrorCannotConnectToHost;
	CFReadStreamSetProperty(c.in, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
	if (socks) {
		NSDictionary *d = @{(__bridge id)kCFStreamPropertySOCKSProxyHost: proxyHost, (__bridge id)kCFStreamPropertySOCKSProxyPort: proxyPort};
		CFReadStreamSetProperty(c.in, kCFStreamPropertySOCKSProxy, (__bridge CFTypeRef)d);
	}
	if (tls) {
		if (proxy && !socks) {
			/* macOS 26.7.2 sends no User-Agent with CONNECT: an empty value takes it out */
			NSDictionary *d = @{(__bridge id)kCFStreamPropertyCONNECTProxyHost: proxyHost, (__bridge id)kCFStreamPropertyCONNECTProxyPort: proxyPort,
				(__bridge id)kCFStreamPropertyCONNECTAdditionalHeaders: @{@"Host": host, @"User-Agent": @""}};
			CFReadStreamSetProperty(c.in, kCFStreamPropertyCONNECTProxy, (__bridge CFTypeRef)d);
		}
		/* the certificates are checked here, after the handshake and before anything is sent: a delegate has a word */
		NSDictionary *ssl = @{(__bridge id)kCFStreamSSLPeerName: host, (__bridge id)kCFStreamSSLValidatesCertificateChain: @NO};
		CFReadStreamSetProperty(c.in, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)ssl);
	}
	NSInteger error = 0;
	if (!CFReadStreamOpen(c.in) || !CFWriteStreamOpen(c.out)) {
		error = [self _cfnStreamCode:CFReadStreamGetError(c.in) connected:NO];
		goto out;
	}
	if (tls) {
		while (!CFWriteStreamCanAcceptBytes(c.out)) {
			CFStreamStatus s = CFWriteStreamGetStatus(c.out);
			if (s == kCFStreamStatusError || s == kCFStreamStatusClosed || s == kCFStreamStatusAtEnd) {
				error = [self _cfnStreamCode:CFWriteStreamGetError(c.out) connected:NO];
				goto out;
			}
			if ((error = [self _cfnWait:&c]))
				goto out;
		}
		CFTypeRef trust = CFReadStreamCopyProperty(c.in, kCFStreamPropertySSLPeerTrust);
		if (!trust) {
			error = NSURLErrorSecureConnectionFailed;
			goto out;
		}
		error = [self _cfnCheck:(SecTrustRef)trust host:host port:port];
		CFRelease(trust);
		if (error)
			goto out;
		c.last = CFAbsoluteTimeGetCurrent();
	}
	{
		NSData *head = [self _cfnHead:q body:body proxy:absolute];
		if ((error = [self _cfnSend:&c bytes:head.bytes length:head.length]))
			goto out;
		if (body.length && (error = [self _cfnSend:&c bytes:body.bytes length:body.length]))
			goto out;
		_sent = body.length;

		NSMutableData *in = [NSMutableData data];
		BOOL end = NO;
		NSMutableDictionary *headers;
		NSInteger status;
		NSData *mark = [NSData dataWithBytes:"\r\n\r\n" length:4];
		for (;;) {
			NSRange r = [in rangeOfData:mark options:0 range:NSMakeRange(0, in.length)];
			if (r.location == NSNotFound) {
				if (end || in.length > 1 << 20) {
					error = in.length ? NSURLErrorBadServerResponse : NSURLErrorNetworkConnectionLost;
					goto out;
				}
				if ((error = [self _cfnReceive:&c into:in end:&end]))
					goto out;
				continue;
			}
			headers = [NSMutableDictionary dictionary];
			status = parseHead([[NSString alloc] initWithData:[in subdataWithRange:NSMakeRange(0, r.location)] encoding:NSISOLatin1StringEncoding], headers);
			[in replaceBytesInRange:NSMakeRange(0, NSMaxRange(r)) withBytes:NULL length:0];
			if (status < 0) {
				error = NSURLErrorBadServerResponse;
				goto out;
			}
			if (status >= 200)	/* 100 Continue and the like are not the answer */
				break;
		}

		NSMutableData *raw = [NSMutableData data];
		BOOL none = [q.HTTPMethod.uppercaseString isEqual:@"HEAD"] || status == 204 || status == 304;
		NSString *length = CFNHeaderValue(headers, @"Content-Length");
		if (none) {
		} else if ([CFNHeaderValue(headers, @"Transfer-Encoding").lowercaseString containsString:@"chunked"]) {
			for (;;) {
				NSRange nl = [in rangeOfData:[NSData dataWithBytes:"\r\n" length:2] options:0 range:NSMakeRange(0, in.length)];
				unsigned long long n = 0;
				if (nl.location != NSNotFound) {
					NSString *s = [[NSString alloc] initWithData:[in subdataWithRange:NSMakeRange(0, nl.location)] encoding:NSISOLatin1StringEncoding];
					NSScanner *sc = [NSScanner scannerWithString:s];
					if (![sc scanHexLongLong:&n] || n > 1u << 30) {
						error = NSURLErrorBadServerResponse;
						goto out;
					}
					if (n == 0)
						break;
					if (in.length >= NSMaxRange(nl) + n + 2) {
						[raw appendData:[in subdataWithRange:NSMakeRange(NSMaxRange(nl), n)]];
						[in replaceBytesInRange:NSMakeRange(0, NSMaxRange(nl) + n + 2) withBytes:NULL length:0];
						continue;
					}
				}
				if (end) {
					error = NSURLErrorNetworkConnectionLost;
					goto out;
				}
				if ((error = [self _cfnReceive:&c into:in end:&end]))
					goto out;
			}
		} else {
			unsigned long long want = length ? strtoull(length.UTF8String, NULL, 10) : ULLONG_MAX;
			while (in.length < want && !end) {
				if ((error = [self _cfnReceive:&c into:in end:&end]))
					goto out;
				_received = MIN(in.length, want);
			}
			if (length && in.length < want) {
				error = NSURLErrorNetworkConnectionLost;
				goto out;
			}
			[raw appendData:length ? [in subdataWithRange:NSMakeRange(0, (NSUInteger)want)] : in];
		}

		*wire = raw.length;
		NSData *decoded = raw;
		NSString *coding = CFNHeaderValue(headers, @"Content-Encoding").lowercaseString;
		if (raw.length && ([coding isEqual:@"gzip"] || [coding isEqual:@"x-gzip"] || [coding isEqual:@"deflate"])) {
			decoded = inflateBody(raw, NO);
			if (!decoded && [coding isEqual:@"deflate"])
				decoded = inflateBody(raw, YES);
			if (!decoded) {
				error = NSURLErrorCannotDecodeContentData;
				goto out;
			}
		}
		*result = decoded;
		*response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
		if (decoded != raw)	/* the length a program sees is that of the data it gets */
			[*response _cfnSetExpectedContentLength:decoded.length];
	}
out:
	/* nothing came back through the proxy */
	if (proxyFailure && error && !c.connected && (error == NSURLErrorCannotConnectToHost || error == NSURLErrorSecureConnectionFailed || error == NSURLErrorNetworkConnectionLost)) {
		error = proxyFailure;
		_streamDomain = 4;
		_streamError = proxyStream;
	}
	CFReadStreamClose(c.in);
	CFWriteStreamClose(c.out);
	CFRelease(c.in);
	CFRelease(c.out);
	return error;
}

/* ---- the cache ---- */

static BOOL fresh(NSCachedURLResponse *c)
{
	if (![c.response isKindOfClass:[NSHTTPURLResponse class]])
		return YES;
	NSDictionary *h = ((NSHTTPURLResponse *)c.response).allHeaderFields;
	NSString *control = CFNHeaderValue(h, @"Cache-Control").lowercaseString;
	if ([control containsString:@"no-cache"] || [control containsString:@"must-revalidate"])
		return NO;
	NSRange r = [control rangeOfString:@"max-age="];
	NSDateFormatter *f = [NSDateFormatter new];
	f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	f.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
	NSDate *date = CFNHeaderValue(h, @"Date") ? [f dateFromString:CFNHeaderValue(h, @"Date")] : nil;
	if (r.location != NSNotFound) {
		double age = date ? -date.timeIntervalSinceNow : 0;
		return age < [control substringFromIndex:NSMaxRange(r)].doubleValue;
	}
	NSString *expires = CFNHeaderValue(h, @"Expires");
	return expires && [f dateFromString:expires].timeIntervalSinceNow > 0;
}

static BOOL storable(NSHTTPURLResponse *r)
{
	NSDictionary *h = r.allHeaderFields;
	if (r.statusCode != 200 && r.statusCode != 203 && r.statusCode != 300 && r.statusCode != 301 && r.statusCode != 410)
		return NO;
	if ([CFNHeaderValue(h, @"Cache-Control").lowercaseString containsString:@"no-store"])
		return NO;
	return CFNHeaderValue(h, @"Cache-Control") || CFNHeaderValue(h, @"Expires") || CFNHeaderValue(h, @"Last-Modified") || CFNHeaderValue(h, @"ETag");
}

/* ---- the life of a task ---- */

- (void)_cfnRun
{
	NSURLSession *session = _session;
	NSURLSessionConfiguration *config = session->_configuration;
	id delegate = session->_delegate;
	NSMutableURLRequest *q = [_current mutableCopy];
	NSData *body = _upload ?: q.HTTPBody;
	NSHTTPURLResponse *response = nil;
	NSData *data = nil;
	NSInteger code = 0;
	NSUInteger wire = 0;
	BOOL fromCache = NO;
	NSString *scheme = q.URL.scheme.lowercaseString;

	if (_cancelled)
		code = NSURLErrorCancelled;
	else if (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])
		code = NSURLErrorUnsupportedURL;
	else if (!q.URL.host.length)
		code = NSURLErrorCannotFindHost;

	NSURLRequestCachePolicy policy = q.cachePolicy ?: config->_cachePolicy;
	BOOL get = [q.HTTPMethod isEqual:@"GET"];
	if (!code && get && policy != NSURLRequestReloadIgnoringLocalCacheData && policy != NSURLRequestReloadIgnoringLocalAndRemoteCacheData) {
		NSCachedURLResponse *hit = [config->_cache cachedResponseForRequest:q];
		if (hit && (policy == NSURLRequestReturnCacheDataElseLoad || policy == NSURLRequestReturnCacheDataDontLoad || fresh(hit))) {
			response = (NSHTTPURLResponse *)hit.response;
			data = hit.data;
			fromCache = YES;
		}
	}
	if (!code && !fromCache && policy == NSURLRequestReturnCacheDataDontLoad)
		code = NSURLErrorResourceUnavailable;

	for (int hops = 0; !code && !fromCache; hops++) {
		response = nil;
		code = [self _cfnExchange:q body:body response:&response data:&data wire:&wire];
		if (code)
			break;
		NSHTTPCookieStorage *jar = config->_cookies;
		if (q.HTTPShouldHandleCookies && config->_setCookies && jar)
			[jar setCookies:[NSHTTPCookie cookiesWithResponseHeaderFields:response.allHeaderFields forURL:q.URL] forURL:q.URL mainDocumentURL:q.mainDocumentURL ?: q.URL];
		NSInteger s = response.statusCode;
		NSString *location = CFNHeaderValue(response.allHeaderFields, @"Location");
		if (!(location && (s == 301 || s == 302 || s == 303 || s == 307 || s == 308)))
			break;
		if (hops >= 20) {
			code = NSURLErrorHTTPTooManyRedirects;
			break;
		}
		NSURL *next = [[NSURL URLWithString:location relativeToURL:q.URL] absoluteURL];
		if (!next) {
			code = NSURLErrorBadServerResponse;
			break;
		}
		NSMutableURLRequest *n = [q mutableCopy];
		n.URL = next;
		NSString *m = q.HTTPMethod;
		if ((s == 303 && ![m isEqual:@"HEAD"]) || ((s == 301 || s == 302) && [m isEqual:@"POST"])) {
			n.HTTPMethod = @"GET";
			n.HTTPBody = nil;
			[n setValue:nil forHTTPHeaderField:@"Content-Type"];
			[n setValue:nil forHTTPHeaderField:@"Content-Length"];
			body = nil;
		}
		if ([delegate respondsToSelector:@selector(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)] && !_handler) {
			__block NSURLRequest *chosen = nil;
			dispatch_semaphore_t done = dispatch_semaphore_create(0);
			NSHTTPURLResponse *redirect = response;
			[session->_queue addOperationWithBlock:^{
				[delegate URLSession:session task:self willPerformHTTPRedirection:redirect newRequest:n completionHandler:^(NSURLRequest *r) {
					chosen = r;
					dispatch_semaphore_signal(done);
				}];
			}];
			dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
			if (!chosen)
				break;	/* the redirect response is the answer */
			q = [chosen mutableCopy];
		} else
			q = n;
		@synchronized (self) { _current = [q copy]; }
	}
	if (!code && _cancelled)
		code = NSURLErrorCancelled;

	if (!code) {
		_response = response;
		_expectedReceive = response.expectedContentLength;
		_received = fromCache ? data.length : wire;
		if (!fromCache && get && _kind != KIND_DOWNLOAD && storable(response)) {
			NSCachedURLResponse *c = [[NSCachedURLResponse alloc] initWithResponse:response data:data];
			[config->_cache storeCachedResponse:c forRequest:q];
		}
	}

	NSURL *file = nil;
	if (!code && _kind == KIND_DOWNLOAD) {
		NSString *name = [NSString stringWithFormat:@"CFNetworkDownload_%@.tmp", [[NSUUID.UUID.UUIDString substringToIndex:6] stringByReplacingOccurrencesOfString:@"-" withString:@"x"]];
		file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
		if (![data writeToURL:file atomically:NO])
			code = NSURLErrorCannotCreateFile;
	}

	/* delegate callbacks, in Apple's order; a task with a completion handler has none */
	if (!code && !_handler) {
		if (_kind != KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveResponse:completionHandler:)]) {
			__block NSURLSessionResponseDisposition what = NSURLSessionResponseAllow;
			dispatch_semaphore_t done = dispatch_semaphore_create(0);
			[session->_queue addOperationWithBlock:^{
				[delegate URLSession:session dataTask:(NSURLSessionDataTask *)self didReceiveResponse:response completionHandler:^(NSURLSessionResponseDisposition d) {
					what = d;
					dispatch_semaphore_signal(done);
				}];
			}];
			dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
			if (what == NSURLSessionResponseCancel) {
				code = NSURLErrorCancelled;
				_cancelled = 1;
				_received = 0;
			}
		}
		if (!code && _kind != KIND_DOWNLOAD && data.length && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveData:)])
			[self _cfnOnQueue:^{ [delegate URLSession:session dataTask:(NSURLSessionDataTask *)self didReceiveData:data]; }];
		if (!code && _kind == KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:downloadTask:didFinishDownloadingToURL:)])
			[self _cfnOnQueue:^{ [delegate URLSession:session downloadTask:(NSURLSessionDownloadTask *)self didFinishDownloadingToURL:file]; }];
	}

	NSError *error = code ? [self _cfnError:code] : nil;
	id handler = _handler;
	[self _cfnOnQueue:^{
		self->_error = error;
		self->_state = NSURLSessionTaskStateCompleted;
		if (handler) {
			if (self->_kind == KIND_DOWNLOAD)
				((DownloadHandler)handler)(error ? nil : file, error ? nil : response, error);
			else
				((DataHandler)handler)(error ? nil : data ?: [NSData data], error && !self->_response ? nil : response, error);
		} else if ([delegate respondsToSelector:@selector(URLSession:task:didCompleteWithError:)])
			[delegate URLSession:session task:self didCompleteWithError:error];
	}];
	if (file)
		[NSFileManager.defaultManager removeItemAtURL:file error:NULL];
	_handler = nil;
	_session = nil;
	[session _cfnDone:self];
}

@end

@implementation NSURLSessionDataTask
@end
@implementation NSURLSessionUploadTask
@end
@implementation NSURLSessionDownloadTask
@end

@implementation NSURLSession

static NSURLSession *sharedSession;

+ (NSURLSession *)sharedSession
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sharedSession = [[NSURLSession alloc] _initCFN:[NSURLSessionConfiguration defaultSessionConfiguration] delegate:nil queue:nil];
		sharedSession->_shared = YES;
	});
	return sharedSession;
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c { return [self sessionWithConfiguration:c delegate:nil delegateQueue:nil]; }
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c delegate:(id<NSURLSessionDelegate>)d delegateQueue:(NSOperationQueue *)q
{
	return [[self alloc] _initCFN:c delegate:d queue:q];
}
- (instancetype)_initCFN:(NSURLSessionConfiguration *)c delegate:(id)d queue:(NSOperationQueue *)q
{
	if ((self = [super init])) {
		_configuration = [c copy];
		_delegate = d;
		if (!q) {
			q = [NSOperationQueue new];
			q.maxConcurrentOperationCount = 1;
			q.name = @"NSURLSession delegate queue";
		}
		_queue = q;
		_tasks = [NSMutableArray array];
	}
	return self;
}

- (NSOperationQueue *)delegateQueue { return _queue; }
- (id<NSURLSessionDelegate>)delegate { return _delegate; }
- (NSURLSessionConfiguration *)configuration { return [_configuration copy]; }
- (NSString *)sessionDescription { return _description; }
- (void)setSessionDescription:(NSString *)s { _description = [s copy]; }

- (NSURLSessionTask *)_cfnTask:(Class)cls kind:(int)kind request:(NSURLRequest *)q upload:(NSData *)upload handler:(id)h
{
	NSURLSessionTask *t = [[cls alloc] init];
	t->_session = self;
	t->_kind = kind;
	t->_original = [q copy];
	t->_current = [q copy];
	t->_upload = [upload copy];
	t->_handler = [h copy];
	t->_priority = 0.5;
	t->_state = NSURLSessionTaskStateSuspended;
	@synchronized (self) {
		if (_invalid)
			[NSException raise:NSGenericException format:@"Task created in a session that has been invalidated"];
		t->_identifier = ++_next;
		t->_name = [NSString stringWithFormat:@"%@ <%@>.<%lu>", kind == KIND_UPLOAD ? @"LocalUploadTask" : kind == KIND_DOWNLOAD ? @"LocalDownloadTask" : @"LocalDataTask",
			NSUUID.UUID.UUIDString, (unsigned long)t->_identifier];
		[_tasks addObject:t];
	}
	return t;
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)q { return [self dataTaskWithRequest:q completionHandler:nil]; }
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u { return [self dataTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:nil]; }
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u completionHandler:(DataHandler)h { return [self dataTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:h]; }
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)q completionHandler:(DataHandler)h
{
	return (id)[self _cfnTask:[NSURLSessionDataTask class] kind:KIND_DATA request:q upload:nil handler:h];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)q fromData:(NSData *)d { return [self uploadTaskWithRequest:q fromData:d completionHandler:nil]; }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)q fromData:(NSData *)d completionHandler:(DataHandler)h
{
	return (id)[self _cfnTask:[NSURLSessionUploadTask class] kind:KIND_UPLOAD request:q upload:d ?: [NSData data] handler:h];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)q fromFile:(NSURL *)f { return [self uploadTaskWithRequest:q fromData:[NSData dataWithContentsOfURL:f]]; }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)q fromFile:(NSURL *)f completionHandler:(DataHandler)h
{
	return [self uploadTaskWithRequest:q fromData:[NSData dataWithContentsOfURL:f] completionHandler:h];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)q { return [self downloadTaskWithRequest:q completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u { return [self downloadTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u completionHandler:(DownloadHandler)h { return [self downloadTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:h]; }
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)q completionHandler:(DownloadHandler)h
{
	return (id)[self _cfnTask:[NSURLSessionDownloadTask class] kind:KIND_DOWNLOAD request:q upload:nil handler:h];
}

- (void)_cfnDone:(NSURLSessionTask *)t
{
	BOOL last;
	@synchronized (self) {
		[_tasks removeObject:t];
		last = _invalid && !_tasks.count;
	}
	if (last)
		[self _cfnInvalid];
}
- (void)_cfnInvalid
{
	id delegate = _delegate;
	if (!delegate)
		return;
	[_queue addOperationWithBlock:^{
		if ([delegate respondsToSelector:@selector(URLSession:didBecomeInvalidWithError:)])
			[delegate URLSession:self didBecomeInvalidWithError:nil];
		self->_delegate = nil;
	}];
}
- (void)finishTasksAndInvalidate
{
	BOOL now;
	@synchronized (self) {
		if (_shared || _invalid)
			return;
		_invalid = YES;
		now = !_tasks.count;
	}
	if (now)
		[self _cfnInvalid];
}
- (void)invalidateAndCancel
{
	NSArray *tasks;
	@synchronized (self) { tasks = [_tasks copy]; }
	for (NSURLSessionTask *t in tasks)
		[t cancel];
	[self finishTasksAndInvalidate];
}
- (void)getAllTasksWithCompletionHandler:(void (^)(NSArray *))h
{
	NSArray *tasks;
	@synchronized (self) { tasks = [_tasks copy]; }
	[_queue addOperationWithBlock:^{ h(tasks); }];
}
- (void)flushWithCompletionHandler:(void (^)(void))h { [_queue addOperationWithBlock:h]; }
- (void)resetWithCompletionHandler:(void (^)(void))h
{
	[_configuration->_cache removeAllCachedResponses];
	[_configuration->_cookies removeCookiesSinceDate:[NSDate distantPast]];
	[_queue addOperationWithBlock:h];
}

@end
