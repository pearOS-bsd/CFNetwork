/*
 * NSURLSession over HTTP/1.1: data, upload and download tasks with completion handlers or delegates.  The connection is a CFStream socket pair (TLS through
 * Security, proxies from the system), one per request; each task runs on a thread of its own.  Not here yet: HTTP/2, connection reuse, authentication
 * challenges, background sessions, streamed bodies, WebSocket tasks.  Ours, BSD-2-Clause.
 */
#import "URLInternal.h"
#import "CFNSocket.h"
#import "CFNMetrics.h"
#include <sys/socket.h>
#import <CFNetwork/CFNetwork.h>
#import <Security/Security.h>
#import <Security/SecureTransport.h>
#import "CFNH2.h"
#import "CFNLink.h"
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
	_NSHSTSStorage *_hsts;
	_NSHTTPAlternativeServicesStorage *_alternatives;
	NSHTTPCookieStorage *_cookies;
	NSURLCredentialStorage *_credentials;
	NSURLCache *_cache;
	NSInteger _perHost;
	NSArray *_protocols;
	int _tlsLowest, _tlsHighest;	/* protocol versions, 0: the usual */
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
	s->_protocols = CFNDefaultProtocols();
	s->_cookiePolicy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
	return s;
}

+ (NSURLSessionConfiguration *)defaultSessionConfiguration
{
	NSURLSessionConfiguration *s = blank(self);
	s->_cookies = [NSHTTPCookieStorage sharedHTTPCookieStorage];
	s->_cache = [NSURLCache sharedURLCache];
	s->_hsts = [_NSHSTSStorage sharedPersistentStore];
	s->_alternatives = [_NSHTTPAlternativeServicesStorage sharedPersistentStore];
	s->_credentials = [NSURLCredentialStorage sharedCredentialStorage];
	return s;
}
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration
{
	NSURLSessionConfiguration *s = blank(self);
	s->_cookies = [[NSHTTPCookieStorage alloc] _initCFNFile:nil];
	s->_hsts = [[_NSHSTSStorage alloc] initInMemoryStore];
	s->_alternatives = [[_NSHTTPAlternativeServicesStorage alloc] initInMemoryStore];
	s->_credentials = [NSURLCredentialStorage new];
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
	s->_credentials = _credentials; s->_cache = _cache; s->_perHost = _perHost; s->_protocols = _protocols; s->_hsts = _hsts; s->_alternatives = _alternatives;
	s->_tlsLowest = _tlsLowest; s->_tlsHighest = _tlsHighest;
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
- (_NSHSTSStorage *)_hstsStorage { return _hsts; }
- (_NSHTTPAlternativeServicesStorage *)_alternativeServicesStorage { return _alternatives; }
- (void)set_alternativeServicesStorage:(_NSHTTPAlternativeServicesStorage *)v { _alternatives = v; }
- (void)set_hstsStorage:(_NSHSTSStorage *)v { _hsts = v; }
- (void)setHTTPCookieStorage:(NSHTTPCookieStorage *)v { _cookies = v; }
- (NSURLCredentialStorage *)URLCredentialStorage { return _credentials; }
- (void)setURLCredentialStorage:(NSURLCredentialStorage *)v { _credentials = v; }
- (NSURLCache *)URLCache { return _cache; }
- (void)setURLCache:(NSURLCache *)v { _cache = v; }
- (tls_protocol_version_t)TLSMinimumSupportedProtocolVersion { return _tlsLowest ? (tls_protocol_version_t)_tlsLowest : tls_protocol_version_TLSv12; }
- (void)setTLSMinimumSupportedProtocolVersion:(tls_protocol_version_t)v { _tlsLowest = v; }
- (tls_protocol_version_t)TLSMaximumSupportedProtocolVersion { return _tlsHighest ? (tls_protocol_version_t)_tlsHighest : tls_protocol_version_TLSv13; }
- (void)setTLSMaximumSupportedProtocolVersion:(tls_protocol_version_t)v { _tlsHighest = v; }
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
	BOOL _registered;	/* the classes NSURLProtocol has registered are asked first: the shared session and NSURLConnection's */
	NSString *_description;
	NSMutableArray *_known;	/* CFNKnown */
	NSMutableDictionary *_clients;	/* "host:port" -> the certificates sent to it, or NSNull: none, as answered */
	NSMutableDictionary *_peers;	/* key of a connection -> the address the server has */
	NSMutableSet *_certified;	/* "host:port" of the servers that ask for a certificate */
	NSMutableDictionary *_two;	/* "host:port" and the proxy -> CFNH2, the HTTP/2 connections */
	NSMutableDictionary *_idle;	/* server and proxy -> CFNLink, the HTTP/1.1 connections kept open */
	NSMutableDictionary *_slots;	/* server and proxy -> semaphore: how many requests are there at once */
}
@end

@interface NSURLSessionTask () {
@public
	NSMutableArray *_transactions;	/* NSURLSessionTaskTransactionMetrics, one for each request of the task */
	NSURLSessionTaskTransactionMetrics *_transaction;	/* the one being made */
	NSDate *_began;
	NSUInteger _redirects;
	BOOL _overridden;		/* a certificate the system does not trust was let through */
	BOOL _refused;			/* a bad certificate of a host that asked for TLS */
	CFNSocket *_socket;		/* a WebSocket task */
	CFNLink *_socketLink;		/* its connection once the server has switched */
	NSData *_socketRest;
	NSString *_socketKey;
	NSArray *_socketProtocols;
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
	NSString *_authorization, *_proxyAuthorization;	/* the header values to send */
	NSMutableArray *_offered, *_proxyOffered;	/* WWW-Authenticate and Proxy-Authenticate lines of the last answer */
	NSString *_proxyHost;
	NSInteger _proxyPort;
	NSString *_declined;	/* the server of this connection asked for a certificate and got none */
	int _clientAsked;	/* without a certificate, on connections that failed */
	int _twoTries;		/* HTTP/2 connections that refused the request */
	int _lost;		/* connections closed without an answer to this request */
	/* a delegate is given the body as it comes */
	BOOL _streams, _responded, _given;	/* _given: the program's own Authorization */
	NSHTTPURLResponse *_early;		/* the response the delegate already has */
	NSData *_peer;			/* where the server answered from */
	NSUInteger _taken, _shown;		/* body bytes used up, and given to the delegate */
	z_stream *_z;
	BOOL _deflated;
	/* resume data of a download */
	NSDictionary *_resume;		/* what the task was made from */
	NSData *_have;			/* the bytes of the earlier task, while the server may continue them */
	int64_t _offset;		/* how many of them the answer continues */
	NSMutableData *_partial;	/* the body of the current answer as far as it has come */
	NSHTTPURLResponse *_partialResponse;
	void (^_producer)(NSData *);
}
@end

/* the sender of the challenges a delegate is given; answers come through the completion handler */
/* CFHTTPMessagePriv */
extern void _CFHTTPMessageSetResponseURL(CFHTTPMessageRef response, CFURLRef url);
/* private, of CFNetwork: the SSLClientCertificateState of a stream */
extern const CFStringRef _kCFStreamPropertySSLClientCertificateState;

@interface CFNChallengeSender : NSObject <NSURLAuthenticationChallengeSender>
@end
@implementation CFNChallengeSender
- (void)useCredential:(NSURLCredential *)c forAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch {}
@end

/* a password that worked, sent again without being asked for to the same folder and below */
@interface CFNKnown : NSObject {
@public
	NSString *origin, *folder;
	id auth;	/* CFHTTPAuthenticationRef */
	NSURLCredential *credential;
}
@end
@implementation CFNKnown
@end

/* what one task has tried */
@interface CFNTrying : NSObject {
@public
	NSMutableSet *rejected;		/* methods the delegate refused */
	NSURLCredential *tried;		/* the one the delegate or the storage gave last */
	id auth;			/* CFHTTPAuthenticationRef of what is being sent */
	NSURLCredential *sending;
	NSInteger failures;
	BOOL fromURL, giveUp;
}
@end
@implementation CFNTrying
@end

@protocol CFNResumes
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didResumeAtOffset:(int64_t)offset expectedTotalBytes:(int64_t)total;
@end

@interface NSURLSession (CFNTasks)
- (void)_cfnDone:(NSURLSessionTask *)t;
@end

/* by way of CFHost, so that the streams are CFNetwork's own (CFStreamCreatePairWithSocketToHost is CoreFoundation's) */
static void streamsTo(NSString *host, UInt32 port, CFReadStreamRef *in, CFWriteStreamRef *out)
{
	CFHostRef h = CFHostCreateWithName(NULL, (__bridge CFStringRef)host);
	CFStreamCreatePairWithSocketToCFHost(NULL, h, (SInt32)port, in, out);
	CFRelease(h);
}

NSString *const NSURLSessionDownloadTaskResumeData = @"NSURLSessionDownloadTaskResumeData";

/* ---- resume data: a keyed archive of a dictionary, the file of what has come in the temporary directory ---- */

static NSString *const resumeURL = @"NSURLSessionDownloadURL", *const resumeBytes = @"NSURLSessionResumeBytesReceived",
	*const resumeCurrent = @"NSURLSessionResumeCurrentRequest", *const resumeOriginal = @"NSURLSessionResumeOriginalRequest",
	*const resumeAnswer = @"NSURLSessionResumeResponse", *const resumeTag = @"NSURLSessionResumeEntityTag",
	*const resumeFile = @"NSURLSessionResumeInfoTempFileName", *const resumeVersion = @"NSURLSessionResumeInfoVersion",
	*const resumeDate = @"NSURLSessionResumeServerDownloadDate",
	*const resumeRoot = @"NSKeyedArchiveRootObjectKey";	/* the text, not the value of the constant of that name */

/* the keyed archiver calls that pearOS's Foundation also has */
static NSData *archived(id object)
{
	NSMutableData *data = [NSMutableData data];
	NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initForWritingWithMutableData:data];
	[a setOutputFormat:NSPropertyListBinaryFormat_v1_0];
	[a encodeObject:object forKey:resumeRoot];
	[a finishEncoding];
	return data;
}

static id unarchived(NSData *data)
{
	if (![data isKindOfClass:[NSData class]])
		return nil;
	@try {
		NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingWithData:data];
		id object = [u decodeObjectForKey:resumeRoot];
		[u finishDecoding];
		return object;
	} @catch (NSException *e) {
		return nil;
	}
}

static NSDictionary *resumeInfo(NSData *data)
{
	NSDictionary *d = unarchived(data);
	return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static NSURLRequest *resumeRequest(NSDictionary *d, NSString *key)
{
	NSURLRequest *q = unarchived(d[key]);
	return [q isKindOfClass:[NSURLRequest class]] ? q : nil;
}

NSURLRequest *_CFN_requestFromResumeData(NSData *data)
{
	return resumeRequest(resumeInfo(data), resumeCurrent);
}

NSData *_CFN_createNewResumeDataWithExtractor(NSData *data, NSString *name)
{
	NSMutableDictionary *d = [resumeInfo(data) mutableCopy];
	if (!d)
		return nil;
	d[@"NSURLSessionResumeExtractor"] = name;
	return archived(d);
}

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

/* a task that stops with part of an answer: what a later task needs to ask for the rest, if the server gave something to tell the file by */
- (NSData *)_cfnResumeData
{
	NSHTTPURLResponse *r = _partialResponse;
	if (_kind != KIND_DOWNLOAD || !r || ![_current.HTTPMethod isEqual:@"GET"] || (r.statusCode != 200 && r.statusCode != 206)
			|| CFNHeaderValue(r.allHeaderFields, @"Content-Encoding"))
		return nil;
	NSString *tag = CFNHeaderValue(r.allHeaderFields, @"ETag"), *date = CFNHeaderValue(r.allHeaderFields, @"Last-Modified");
	NSMutableData *all = [NSMutableData data];
	if (_offset)
		[all appendData:_have];
	[all appendData:_partial ?: [NSData data]];
	if ((!tag && !date) || !all.length)
		return nil;
	NSString *name = [NSString stringWithFormat:@"CFNetworkDownload_%@.tmp", [[NSUUID.UUID.UUIDString substringToIndex:6] stringByReplacingOccurrencesOfString:@"-" withString:@"x"]];
	if (![all writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:name] atomically:NO])
		return nil;
	NSMutableDictionary *d = [@{resumeURL: _original.URL.absoluteString, resumeBytes: @((long long)all.length), resumeCurrent: archived(_current),
		resumeOriginal: archived(_original), resumeAnswer: [NSKeyedArchiver archivedDataWithRootObject:r],
		resumeFile: name, resumeVersion: @6} mutableCopy];
	d[resumeTag] = tag;
	d[resumeDate] = date;
	return archived(d);
}

/* the request of a task made from resume data asks for the rest, if the bytes are still there */
- (void)_cfnContinue:(NSMutableURLRequest *)q
{
	NSString *name = _resume[resumeFile];
	if (![name isKindOfClass:[NSString class]])
		return;
	NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name.lastPathComponent];
	_have = [NSData dataWithContentsOfFile:path];
	[NSFileManager.defaultManager removeItemAtPath:path error:NULL];
	NSString *validator = _resume[resumeTag] ?: _resume[resumeDate];
	if (!_have.length || !validator) {
		_have = nil;
		return;
	}
	[q setValue:[NSString stringWithFormat:@"bytes=%lu-", (unsigned long)_have.length] forHTTPHeaderField:@"Range"];
	[q setValue:validator forHTTPHeaderField:@"If-Range"];
}

/* the answer to it has arrived: 206 continues the bytes, anything else starts again */
- (void)_cfnResumed:(NSHTTPURLResponse *)r
{
	if (!_resume || (r.statusCode != 200 && r.statusCode != 206))
		return;
	_offset = r.statusCode == 206 ? _have.length : 0;
	if (!_offset)
		_have = nil;
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	if (!_handler && [delegate respondsToSelector:@selector(URLSession:downloadTask:didResumeAtOffset:expectedTotalBytes:)]) {
		int64_t offset = _offset, total = r.expectedContentLength < 0 ? -1 : _offset + r.expectedContentLength;
		[self _cfnOnQueue:^{ [(id<CFNResumes>)delegate URLSession:session downloadTask:(NSURLSessionDownloadTask *)self didResumeAtOffset:offset expectedTotalBytes:total]; }];
	}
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

- (void)_cfnSeePeer:(CFReadStreamRef)in key:(NSString *)key
{
	CFDataRef handle = in ? CFReadStreamCopyProperty(in, kCFStreamPropertySocketNativeHandle) : NULL;
	if (handle) {
		struct sockaddr_storage a;
		socklen_t length = sizeof(a);
		int fd = *(const CFSocketNativeHandle *)CFDataGetBytePtr(handle);
		if (!getpeername(fd, (struct sockaddr *)&a, &length))
			_peer = [NSData dataWithBytes:&a length:length];
		CFRelease(handle);
	}
	@synchronized (_session) {
		if (_peer)
			_session->_peers[key] = _peer;
	}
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

/* a question about the connection goes to the session's method, and to the task's when there is none */
- (NSURLSessionAuthChallengeDisposition)_cfnAskConnection:(NSURLProtectionSpace *)space bySession:(BOOL)bySession credential:(NSURLCredential **)credential
{
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	NSURLAuthenticationChallenge *challenge = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:nil previousFailureCount:0
		failureResponse:nil error:nil sender:[CFNChallengeSender new]];
	__block NSURLSessionAuthChallengeDisposition disposition = NSURLSessionAuthChallengePerformDefaultHandling;
	__block NSURLCredential *given = nil;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	void (^answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *) = ^(NSURLSessionAuthChallengeDisposition d, NSURLCredential *c) {
		disposition = d;
		given = c;
		dispatch_semaphore_signal(done);
	};
	[session->_queue addOperationWithBlock:^{
		if (bySession)
			[delegate URLSession:session didReceiveChallenge:challenge completionHandler:answer];
		else
			[delegate URLSession:session task:self didReceiveChallenge:challenge completionHandler:answer];
	}];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	*credential = given;
	return disposition;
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
		NSURLCredential *credential = nil;
		NSURLSessionAuthChallengeDisposition disposition = [self _cfnAskConnection:space bySession:bySession credential:&credential];
		if (disposition == NSURLSessionAuthChallengeCancelAuthenticationChallenge)
			return NSURLErrorCancelled;
		if (disposition == NSURLSessionAuthChallengeUseCredential && credential) {
			/* an answer sent over a certificate that was only let through teaches nothing about HSTS */
			_overridden = !SecTrustEvaluateWithError(trust, NULL);
			/* for a host that asked for TLS the delegate is heard but cannot let a bad certificate through (macOS tries, and asks, twice) */
			if (!_overridden || ![session->_configuration->_hsts shouldPromoteHostToHTTPS:host])
				return 0;
			NSURLCredential *again = nil;
			[self _cfnAskConnection:space bySession:bySession credential:&again];
		}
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
	_refused = [session->_configuration->_hsts shouldPromoteHostToHTTPS:host];
	return _refused ? NSURLErrorSecureConnectionFailed : NSURLErrorServerCertificateUntrusted;
}

/* the server asked for a certificate (handshake done or not): 0 to go on, CFN_AGAIN to connect again, else the NSURLError */
- (NSInteger)_cfnClient:(CFReadStreamRef)in host:(NSString *)host port:(NSInteger)port
{
	int state = 0;
	CFTypeRef number = CFReadStreamCopyProperty(in, _kCFStreamPropertySSLClientCertificateState);
	if (number) {
		CFNumberGetValue(number, kCFNumberIntType, &state);
		CFRelease(number);
	}
	NSURLSession *session = _session;
	NSString *key = [NSString stringWithFormat:@"%@:%ld", host, (long)port];
	@synchronized (session) {
		if (state != 1 /* kSSLClientCertRequested */ || session->_clients[key])
			return 0;
	}
	id delegate = session->_delegate;
	BOOL bySession = [delegate respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)];
	if (!bySession && ![delegate respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)])
		return 0;
	NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] initWithHost:host port:port protocol:NSURLProtectionSpaceHTTPS realm:nil
		authenticationMethod:NSURLAuthenticationMethodClientCertificate];
	NSURLCredential *credential = nil;
	NSURLSessionAuthChallengeDisposition disposition = [self _cfnAskConnection:space bySession:bySession credential:&credential];
	if (disposition == NSURLSessionAuthChallengeCancelAuthenticationChallenge) {
		_cancelled = 1;
		return NSURLErrorCancelled;
	}
	if (disposition == NSURLSessionAuthChallengeUseCredential && credential.identity) {
		NSMutableArray *certificates = [NSMutableArray arrayWithObject:(__bridge id)credential.identity];
		if (credential.certificates)
			[certificates addObjectsFromArray:credential.certificates];
		@synchronized (session) { session->_clients[key] = certificates; }
		return CFN_AGAIN;
	}
	_declined = key;	/* remembered once the connection has worked */
	return 0;
}

/* ---- one request on one connection ---- */

typedef struct {
	__strong CFNLink *link;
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
		CFStreamStatus s = [c->link status];
		if (s == kCFStreamStatusError)
			return [self _cfnStreamCode:[c->link error] connected:c->connected];
		if (s == kCFStreamStatusClosed)
			return NSURLErrorNetworkConnectionLost;
		if (![c->link canWrite]) {
			NSInteger e = [self _cfnWait:c];
			if (e)
				return e;
			continue;
		}
		CFIndex w = [c->link write:p length:n];
		if (w <= 0)
			return [self _cfnStreamCode:[c->link error] connected:c->connected];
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
		CFStreamStatus s = [c->link status];
		if (s == kCFStreamStatusError)
			return [self _cfnStreamCode:[c->link error] connected:c->connected];
		if (s == kCFStreamStatusAtEnd || s == kCFStreamStatusClosed) {
			*end = YES;
			return 0;
		}
		if ([c->link hasBytes]) {
			uint8_t buf[32768];
			CFIndex r = [c->link read:buf length:sizeof(buf)];
			if (r < 0)
				return [self _cfnStreamCode:[c->link error] connected:c->connected];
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

NSString *CFNUserAgentString(void) { return [NSString stringWithFormat:@"%@ (unknown version) CFNetwork/129.20", CFNProcessName()]; }
/* only the first preferred language: "ll-RR,ll;q=0.9" (with its script in the second place), a region filled in where the preference names none */
NSString *CFNAcceptLanguage(void)
{
	NSArray *parts = [(NSString *)(NSLocale.preferredLanguages.firstObject ?: @"en") componentsSeparatedByString:@"-"];
	NSString *language = parts[0], *script = nil, *region = nil;
	for (NSUInteger i = 1; i < parts.count; i++)
		if ([parts[i] length] == 4)
			script = parts[i];
		else
			region = parts[i];
	if (!region)
		region = @{@"en": @"US", @"ja": @"JP", @"ko": @"KR", @"cs": @"CZ", @"da": @"DK", @"el": @"GR", @"sv": @"SE", @"uk": @"UA", @"he": @"IL", @"ar": @"SA",
			@"vi": @"VN", @"nb": @"NO", @"pt": @"BR", @"ca": @"ES", @"hi": @"IN", @"zh": [script isEqual:@"Hant"] ? @"TW" : @"CN"}[language] ?: language.uppercaseString;
	return [NSString stringWithFormat:@"%@-%@,%@;q=0.9", language, region, script ? [NSString stringWithFormat:@"%@-%@", language, script] : language];
}

/* the proxy to use, or nil for none */
- (NSDictionary *)_cfnProxyFor:(NSURL *)url
{
	NSDictionary *settings = _session->_configuration->_proxies ?: CFNOverrideProxySettings();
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
	ifMissing(@"User-Agent", CFNUserAgentString());
	if (_socket) {
		_socketKey = CFNSocketKey();
		ifMissing(@"Upgrade", @"websocket");
		ifMissing(@"Connection", @"Upgrade");
		ifMissing(@"Sec-WebSocket-Key", _socketKey);
		ifMissing(@"Sec-WebSocket-Version", @"13");
		ifMissing(@"Sec-WebSocket-Extensions", @"permessage-deflate");
		if (_socketProtocols.count)
			ifMissing(@"Sec-WebSocket-Protocol", [_socketProtocols componentsJoinedByString:@", "]);
	}
	ifMissing(@"Accept-Language", CFNAcceptLanguage());
	ifMissing(@"Accept-Encoding", @"gzip, deflate");
	ifMissing(@"Connection", @"keep-alive");
	if (absolute)
		ifMissing(@"Proxy-Connection", @"keep-alive");
	if (_authorization)
		ifMissing(@"Authorization", _authorization);
	NSString *method = q.HTTPMethod.uppercaseString;
	if (body.length)
		ifMissing(@"Content-Type", @"application/x-www-form-urlencoded");
	if (body || [method isEqual:@"POST"] || [method isEqual:@"PUT"] || [method isEqual:@"DELETE"])
		ifMissing(@"Content-Length", [NSString stringWithFormat:@"%lu", (unsigned long)body.length]);
	NSHTTPCookieStorage *jar = [q _cfnProperty:CFN_COOKIE_STORAGE] ?: _session->_configuration->_cookies;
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
static NSInteger parseHead(NSString *head, NSMutableDictionary *h, NSMutableArray *www, NSMutableArray *proxy)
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
		if ([k caseInsensitiveCompare:@"WWW-Authenticate"] == NSOrderedSame)
			[www addObject:v];
		else if ([k caseInsensitiveCompare:@"Proxy-Authenticate"] == NSOrderedSame)
			[proxy addObject:v];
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

/* ---- the body as it comes ---- */

/* the headers of an answer: when it is the last of the load, a delegate hears of it now and of its body piece by piece */
- (NSInteger)_cfnHeaders:(NSInteger)status headers:(NSDictionary *)headers request:(NSURLRequest *)q body:(NSData *)body
{
	BOOL moved = (status == 301 || status == 302 || status == 303 || status == 307 || status == 308) && CFNHeaderValue(headers, @"Location");
	if (!_streams || _responded || moved || (status == 401 && !_given))
		return 0;
	NSURLSession *session = _session;
	NSURLSessionConfiguration *config = session->_configuration;
	id delegate = session->_delegate;
	_early = [[NSHTTPURLResponse alloc] initWithURL:q.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
	NSString *coding = CFNHeaderValue(headers, @"Content-Encoding").lowercaseString;
	if ([coding isEqual:@"gzip"] || [coding isEqual:@"x-gzip"] || [coding isEqual:@"deflate"]) {
		_z = calloc(1, sizeof(*_z));
		inflateInit2(_z, 15 + 32);
		_deflated = [coding isEqual:@"deflate"];
		[_early _cfnSetExpectedContentLength:-1];
	}
	_responded = YES;
	_sent = body.length;
	if (body.length && [delegate respondsToSelector:@selector(URLSession:task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)]) {
		int64_t all = body.length;
		[session->_queue addOperationWithBlock:^{ [delegate URLSession:session task:self didSendBodyData:all totalBytesSent:all totalBytesExpectedToSend:all]; }];
	}
	if (q.HTTPShouldHandleCookies && config->_setCookies && config->_cookies)
		[config->_cookies setCookies:[NSHTTPCookie cookiesWithResponseHeaderFields:headers forURL:q.URL] forURL:q.URL mainDocumentURL:q.mainDocumentURL ?: q.URL];
	_response = _early;
	CFNSetPeerAddress(_early, _peer);
	_expectedReceive = _early.expectedContentLength;
	if (_resume) {
		[self _cfnResumed:_early];
		_shown = _received = _offset;
		if (_expectedReceive >= 0)
			_expectedReceive += _offset;
	}
	if (_kind != KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveResponse:completionHandler:)]) {
		__block NSURLSessionResponseDisposition what = NSURLSessionResponseAllow;
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		NSHTTPURLResponse *early = _early;
		[session->_queue addOperationWithBlock:^{
			[delegate URLSession:session dataTask:(NSURLSessionDataTask *)self didReceiveResponse:early completionHandler:^(NSURLSessionResponseDisposition d) {
				what = d;
				dispatch_semaphore_signal(done);
			}];
		}];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
		if (what == NSURLSessionResponseCancel) {
			_cancelled = 1;
			return NSURLErrorCancelled;
		}
	}
	return 0;
}

/* raw: the body as far as it has come, as it was sent */
- (NSInteger)_cfnPiece:(NSData *)raw length:(NSUInteger)length
{
	if (!_responded || length <= _taken)
		return 0;
	NSData *piece = [raw subdataWithRange:NSMakeRange(_taken, length - _taken)];
	BOOL first = !_taken;
	_taken = length;
	if (_z) {
		NSMutableData *out = [NSMutableData data];
		uint8_t buf[32768];
		_z->next_in = (Bytef *)piece.bytes;
		_z->avail_in = (uInt)piece.length;
		int r;
		do {
			_z->next_out = buf;
			_z->avail_out = sizeof(buf);
			r = inflate(_z, Z_NO_FLUSH);
			if (r == Z_DATA_ERROR && first && _deflated) {	/* deflate without the zlib header */
				inflateEnd(_z);
				inflateInit2(_z, -15);
				_deflated = NO;
				_z->next_in = (Bytef *)piece.bytes;
				_z->avail_in = (uInt)piece.length;
				continue;
			}
			if (r != Z_OK && r != Z_STREAM_END)
				break;
			[out appendBytes:buf length:sizeof(buf) - _z->avail_out];
		} while (r != Z_STREAM_END && (_z->avail_in || !_z->avail_out));
		if (r != Z_OK && r != Z_STREAM_END && r != Z_BUF_ERROR)
			return NSURLErrorCannotDecodeContentData;
		piece = out;
	}
	if (!piece.length)
		return 0;
	_shown += piece.length;
	_received = _shown;
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	if (_kind != KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveData:)])
		[self _cfnOnQueue:^{ [delegate URLSession:session dataTask:(NSURLSessionDataTask *)self didReceiveData:piece]; }];
	else if (_kind == KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:)]) {
		int64_t n = piece.length, all = _shown, expected = _expectedReceive;
		[self _cfnOnQueue:^{ [delegate URLSession:session downloadTask:(NSURLSessionDownloadTask *)self didWriteData:n totalBytesWritten:all totalBytesExpectedToWrite:expected]; }];
	}
	return _cancelled ? NSURLErrorCancelled : 0;
}

/* the answer of either protocol: undoes the coding and makes the response */
- (NSInteger)_cfnAnswer:(NSURL *)url status:(NSInteger)status headers:(NSDictionary *)headers body:(NSData *)raw
	response:(NSHTTPURLResponse **)response data:(NSData **)result wire:(NSUInteger *)wire
{
	*wire = raw.length;
	NSData *decoded = raw;
	NSString *coding = CFNHeaderValue(headers, @"Content-Encoding").lowercaseString;
	if (raw.length && ([coding isEqual:@"gzip"] || [coding isEqual:@"x-gzip"] || [coding isEqual:@"deflate"])) {
		decoded = inflateBody(raw, NO);
		if (!decoded && [coding isEqual:@"deflate"])
			decoded = inflateBody(raw, YES);
		if (!decoded) {
			return NSURLErrorCannotDecodeContentData;
		}
	}
	*result = decoded;
	*response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
	if (decoded != raw)	/* the length a program sees is that of the data it gets */
		[*response _cfnSetExpectedContentLength:decoded.length];
	return 0;
}

/* the request of -_cfnHead: as HTTP/2 headers */
static NSArray *twoHeaders(NSData *head, NSURL *url)
{
	NSArray *lines = [[[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\r\n"];
	NSArray *first = [lines.firstObject componentsSeparatedByString:@" "];
	NSString *authority = url.host;
	NSMutableArray *rest = [NSMutableArray array];
	for (NSUInteger i = 1; i < lines.count; i++) {
		NSRange colon = [lines[i] rangeOfString:@": "];
		if (colon.location == NSNotFound)
			continue;
		NSString *name = [[lines[i] substringToIndex:colon.location] lowercaseString], *value = [lines[i] substringFromIndex:NSMaxRange(colon)];
		if ([name isEqual:@"host"])
			authority = value;
		else if (![@[@"connection", @"keep-alive", @"proxy-connection", @"transfer-encoding", @"upgrade"] containsObject:name])
			[rest addObject:@[name, value]];
	}
	NSMutableArray *all = [NSMutableArray arrayWithObjects:@[@":method", first[0]], @[@":scheme", @"https"], @[@":path", first[1]], @[@":authority", authority], nil];
	[all addObjectsFromArray:rest];
	[all addObject:@[@"priority", @"u=3, i"]];
	return all;
}

/* one request on an HTTP/2 connection; CFN_AGAIN to send it on a new one */
- (NSDictionary *)_cfnTwoFields:(CFNH2Stream *)stream
{
	/* the names as CFHTTPMessage spells them, values of one name joined */
	NSMutableDictionary *joined = [NSMutableDictionary dictionary];
	for (NSArray *h in stream->headers) {
		if ([h[0] isEqual:@"www-authenticate"])
			if (![_offered containsObject:h[1]])
				[_offered addObject:h[1]];
		NSString *old = joined[h[0]];
		joined[h[0]] = old ? [NSString stringWithFormat:@"%@, %@", old, h[1]] : h[1];
	}
	CFHTTPMessageRef message = CFHTTPMessageCreateResponse(NULL, 200, NULL, kCFHTTPVersion1_1);
	for (NSString *name in joined)
		CFHTTPMessageSetHeaderFieldValue(message, (__bridge CFStringRef)name, (__bridge CFStringRef)joined[name]);
	NSDictionary *headers = CFBridgingRelease(CFHTTPMessageCopyAllHeaderFields(message));
	CFRelease(message);
	return headers;
}

- (NSInteger)_cfnTwo:(CFNH2 *)connection reused:(BOOL)reused request:(NSURLRequest *)q body:(NSData *)body
	response:(NSHTTPURLResponse **)response data:(NSData **)result wire:(NSUInteger *)wire
{
	CFNH2Stream *stream = [connection open:twoHeaders([self _cfnHead:q body:body proxy:NO], q.URL) body:body];
	if (!stream)
		return ++_twoTries < 9 ? CFN_AGAIN : NSURLErrorNetworkConnectionLost;
	Connection c = { .timeout = q.timeoutInterval, .last = CFAbsoluteTimeGetCurrent() };
	NSUInteger sent = 0, got = 0;
	BOOL alive = YES;
	while (!stream->done && alive) {
		alive = [connection work];
		if (stream->answered) {
			NSInteger e = _responded ? 0 : [self _cfnHeaders:stream->status headers:[self _cfnTwoFields:stream] request:q body:body];
			if (!e && (e = [self _cfnPiece:stream->body length:stream->body.length]) == 0)
				c.last = got != stream->body.length ? CFAbsoluteTimeGetCurrent() : c.last;
			if (e) {
				if (!stream->done)
					[connection cancel:stream];
				return e;
			}
		}
		if (stream->sent != sent || stream->body.length != got || (stream->answered && !got))
			c.last = CFAbsoluteTimeGetCurrent();
		_sent = sent = stream->sent;
		_received = got = stream->body.length;
		NSInteger e = stream->done || !alive ? 0 : [self _cfnWait:&c];
		if (e) {
			[connection cancel:stream];
			return e;
		}
	}
	if (!stream->answered || !stream->done || stream->code) {
		BOOL refused = [connection refused:stream];
		/* not taken up, or the connection had gone while it was not used: once more on another one */
		if ((refused && ++_twoTries < 9) || (!refused && reused && !stream->done && !stream->status && ++_twoTries < 2))
			return CFN_AGAIN;
		_streamDomain = refused ? 4 : kCFStreamErrorDomainPOSIX;
		_streamError = refused ? -4 : ENOTCONN;
		return NSURLErrorNetworkConnectionLost;
	}
	NSDictionary *headers = [self _cfnTwoFields:stream];
	NSInteger e = _responded ? 0 : [self _cfnHeaders:stream->status headers:headers request:q body:body];
	if (e || (e = [self _cfnPiece:stream->body length:stream->body.length]))
		return e;
	return [self _cfnAnswer:q.URL status:stream->status headers:headers body:stream->body response:response data:result wire:wire];
}

/*
 * Sends q and reads the answer.  Returns 0 and fills response and body (decoded), or the NSURLError.  wire: the bytes of the body as they came.
 */
- (NSInteger)_cfnExchange:(NSURLRequest *)q body:(NSData *)body response:(NSHTTPURLResponse **)response data:(NSData **)result wire:(NSUInteger *)wire
{
	NSURL *url = q.URL;
	NSString *scheme = url.scheme.lowercaseString;
	BOOL tls = [scheme isEqual:@"https"] || [scheme isEqual:@"wss"];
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
	_declined = nil;
	_offered = [NSMutableArray array];
	_proxyOffered = [NSMutableArray array];
	_proxyHost = proxyHost;
	_proxyPort = proxyPort.integerValue;
	/* a connection that speaks HTTP/2 serves all the requests to its server */
	NSString *pool = !tls || !CFNH2Available() || _socket ? nil : [NSString stringWithFormat:@"%@:%u %@:%@", host.lowercaseString, (unsigned)port, proxyHost, proxyPort];
	if (pool) {
		CFNH2 *open;
		@synchronized (_session) { open = _session->_two[pool]; }
		if (open.usable)
		{
			_transaction->_reused = YES;
			_transaction->_protocol = @"h2";
			_transaction->_requestStart = _transaction->_requestEnd = [NSDate date];
			return [self _cfnTwo:open reused:YES request:q body:body response:response data:result wire:wire];
		}
	}
	Connection c = { .timeout = q.timeoutInterval, .last = CFAbsoluteTimeGetCurrent() };
	NSString *key = [NSString stringWithFormat:@"%@://%@:%u %@:%@", scheme, host.lowercaseString, (unsigned)port, proxyHost, proxyPort];
	dispatch_semaphore_t slot = [self _cfnSlot:key];
	if (!slot)
		return NSURLErrorCancelled;
	BOOL reused = NO, keep = NO, nothing = YES;	/* nothing: no byte of an answer yet */
	NSInteger error = 0;
	c.last = CFAbsoluteTimeGetCurrent();
	/* a request without a time-out of its own takes the session's */
	if (c.timeout == 60)
		c.timeout = _session->_configuration->_requestTimeout;
	CFReadStreamRef in = NULL;
	CFWriteStreamRef out = NULL;
	NSString *server = [NSString stringWithFormat:@"%@:%ld", host, (long)port];
	BOOL own = NO;
	NSURLSessionTaskTransactionMetrics *tm = _transaction;
	tm->_proxy = proxy != nil;
	c.link = [self _cfnTake:key];
	if (c.link) {
		c.connected = reused = YES;
		tm->_reused = YES;
		@synchronized (_session) {
			_peer = _session->_peers[key];
		}
		goto send;
	}
	if (absolute)
		streamsTo(proxyHost, proxyPort.unsignedIntValue, &in, &out);
	else
		streamsTo(host, port, &in, &out);
	if (!in || !out) {
		dispatch_semaphore_signal(slot);
		return NSURLErrorCannotConnectToHost;
	}
	c.link = [[CFNLink alloc] initWithRead:in write:out];
	/* TLS 1.3 is libssl's; a server that wants a certificate is spoken to by the streams */
	if (tls && CFNTLSAvailable()) {
		NSURLSession *session = _session;
		@synchronized (session) { own = !session->_clients[server] && ![session->_certified containsObject:server]; }
	}
	CFReadStreamSetProperty(in, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
	if (socks) {
		NSDictionary *d = @{(__bridge id)kCFStreamPropertySOCKSProxyHost: proxyHost, (__bridge id)kCFStreamPropertySOCKSProxyPort: proxyPort};
		CFReadStreamSetProperty(in, kCFStreamPropertySOCKSProxy, (__bridge CFTypeRef)d);
	}
	if (tls) {
		if (proxy && !socks) {
			/* macOS 26.7.2 sends no User-Agent with CONNECT: an empty value takes it out */
			NSMutableDictionary *extra = [@{@"Host": host, @"User-Agent": @""} mutableCopy];
			if (_proxyAuthorization)
				extra[@"Proxy-Authorization"] = _proxyAuthorization;
			NSDictionary *d = @{(__bridge id)kCFStreamPropertyCONNECTProxyHost: proxyHost, (__bridge id)kCFStreamPropertyCONNECTProxyPort: proxyPort,
				(__bridge id)kCFStreamPropertyCONNECTAdditionalHeaders: extra};
			CFReadStreamSetProperty(in, kCFStreamPropertyCONNECTProxy, (__bridge CFTypeRef)d);
		}
	}
	if (tls && own) {
		if (![c.link startTLS:host h2:!_socket && CFNH2Available() lowest:_session->_configuration->_tlsLowest highest:_session->_configuration->_tlsHighest]) {
			error = NSURLErrorSecureConnectionFailed;
			goto out;
		}
	} else if (tls) {
		/* the certificates are checked here, after the handshake and before anything is sent: a delegate has a word */
		NSMutableDictionary *ssl = [@{(__bridge id)kCFStreamSSLPeerName: host, (__bridge id)kCFStreamSSLValidatesCertificateChain: @NO} mutableCopy];
		NSURLSession *session = _session;
		@synchronized (session) {
			id certificates = session->_clients[[NSString stringWithFormat:@"%@:%ld", host, (long)port]];
			if ([certificates isKindOfClass:[NSArray class]])
				ssl[(__bridge id)kCFStreamSSLCertificates] = certificates;
		}
		CFReadStreamSetProperty(in, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)ssl);
		SSLContextRef context = !_socket && CFNH2Available() ? (SSLContextRef)CFReadStreamCopyProperty(in, kCFStreamPropertySSLContext) : NULL;
		if (context) {
			SSLSetALPNProtocols(context, (__bridge CFArrayRef)@[@"h2", @"http/1.1"]);
			CFRelease(context);
		}
	}
	tm->_lookup = tm->_connect = [NSDate date];
	if (!CFReadStreamOpen(in) || !CFWriteStreamOpen(out)) {
		error = [self _cfnStreamCode:CFReadStreamGetError(in) connected:NO];
		goto out;
	}
	if (tls) {
		while (![c.link canWrite]) {
			CFStreamStatus s = [c.link status];
			if (!tm->_secure && CFWriteStreamGetStatus(c.link->out) == kCFStreamStatusOpen)
				tm->_secure = [NSDate date];	/* the socket is connected: the handshake is on */
			if (c.link.wantsCertificate) {
				NSURLSession *session = _session;
				@synchronized (session) { [session->_certified addObject:server]; }
				error = CFN_AGAIN;
				goto out;
			}
			if (s == kCFStreamStatusError || s == kCFStreamStatusClosed || s == kCFStreamStatusAtEnd) {
				error = [self _cfnStreamCode:[c.link error] connected:NO];
				NSInteger client = own ? 0 : [self _cfnClient:in host:host port:port];
				if (client)
					error = client;
				goto out;
			}
			if ((error = [self _cfnWait:&c]))
				goto out;
		}
		tm->_secure = tm->_secure ?: [NSDate date];
		tm->_secured = tm->_connected = [NSDate date];
		[self _cfnSeePeer:in key:key];
		CFTypeRef trust = own ? [c.link copyTrust:host] : CFReadStreamCopyProperty(in, kCFStreamPropertySSLPeerTrust);
		if (!trust) {
			error = NSURLErrorSecureConnectionFailed;
			goto out;
		}
		error = [self _cfnCheck:(SecTrustRef)trust host:host port:port];
		CFRelease(trust);
		if (error || (!own && (error = [self _cfnClient:in host:host port:port])))
			goto out;
		c.last = CFAbsoluteTimeGetCurrent();
		BOOL two = own && [c.link speaksH2];
		SSLContextRef context = !own && CFNH2Available() ? (SSLContextRef)CFReadStreamCopyProperty(in, kCFStreamPropertySSLContext) : NULL;
		if (context) {
			CFArrayRef chosen = NULL;
			if (!SSLCopyALPNProtocols(context, &chosen) && chosen) {
				two = [(__bridge NSArray *)chosen containsObject:@"h2"];
				CFRelease(chosen);
			}
			CFRelease(context);
		}
		if (two) {
			CFNH2 *open = [[CFNH2 alloc] initWithLink:c.link];
			if (!open) {
				error = NSURLErrorSecureConnectionFailed;
				goto out;
			}
			c.link = nil;	/* the HTTP/2 connection has it now */
			c.connected = YES;
			@synchronized (_session) { _session->_two[pool] = open; }
			nothing = NO;	/* HTTP/2 has its own rules for sending again */
			tm->_protocol = @"h2";
			tm->_requestStart = tm->_requestEnd = [NSDate date];
			[tm _cfnSocket:in];
			error = [self _cfnTwo:open reused:NO request:q body:body response:response data:result wire:wire];
			goto out;
		}
	}
send:
	{
		NSData *head = [self _cfnHead:q body:body proxy:absolute];
		if (!tm->_connected && !reused) {
			while (CFWriteStreamGetStatus(c.link->out) == kCFStreamStatusOpening && !(error = [self _cfnWait:&c]))
				;
			if (error)
				goto out;
			if (CFWriteStreamGetStatus(c.link->out) != kCFStreamStatusError)
				tm->_connected = [NSDate date];
		}
		tm->_requestStart = [NSDate date];
		if ((error = [self _cfnSend:&c bytes:head.bytes length:head.length]))
			goto out;
		if (body.length && (error = [self _cfnSend:&c bytes:body.bytes length:body.length]))
			goto out;
		_sent = body.length;
		[self _cfnSeePeer:c.link->in key:key];	/* the request is out: the socket is connected */
		tm->_requestEnd = [NSDate date];
		tm->_protocol = @"http/1.1";
		tm->_requestHeader = head.length;
		tm->_requestBody = tm->_requestRaw = body.length;
		[tm _cfnSocket:c.link->in];
		uint16_t version, cipher;
		if (tls && [c.link tlsVersion:&version cipher:&cipher]) {
			tm->_tlsVersion = @(version);
			tm->_tlsCipher = @(cipher);
		}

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
				if (in.length)
					nothing = NO, tm->_responseStart = tm->_responseStart ?: [NSDate date];
				continue;
			}
			nothing = NO;
			tm->_responseStart = tm->_responseStart ?: [NSDate date];
			tm->_responseHeader += NSMaxRange(r);
			BOOL old = in.length >= 8 && !memcmp(in.bytes, "HTTP/1.0", 8);
			headers = [NSMutableDictionary dictionary];
			[_offered removeAllObjects];
			status = parseHead([[NSString alloc] initWithData:[in subdataWithRange:NSMakeRange(0, r.location)] encoding:NSISOLatin1StringEncoding], headers, _offered, _proxyOffered);
			[in replaceBytesInRange:NSMakeRange(0, NSMaxRange(r)) withBytes:NULL length:0];
			if (status < 0) {
				error = NSURLErrorBadServerResponse;
				goto out;
			}
			/* the server switches to the WebSocket protocol: the connection is the task's own from here */
			if (status == 101 && _socket) {
				if (![CFNHeaderValue(headers, @"Sec-WebSocket-Accept") isEqual:CFNSocketAccept(_socketKey)]) {
					error = NSURLErrorBadServerResponse;
					goto out;
				}
				*response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:101 HTTPVersion:@"HTTP/1.1" headerFields:headers];
				*result = [NSData data];
				_socketLink = c.link;
				_socketRest = [in copy];
				c.link = nil;
				goto out;
			}
			if (status >= 200) {	/* 100 Continue and the like are not the answer */
				NSString *connection = CFNHeaderValue(headers, @"Connection").lowercaseString;
				keep = old ? [connection containsString:@"keep-alive"] : ![connection containsString:@"close"];
				/* a 204 that names a length may still send that many bytes: they would be read as the next answer */
				if (status == 204 && CFNHeaderValue(headers, @"Content-Length").longLongValue > 0)
					keep = NO;
				break;
			}
		}

		/* a coded body of a known length is waited for whole: the delegate is told the length of what it will get */
		if (!(CFNHeaderValue(headers, @"Content-Encoding") && CFNHeaderValue(headers, @"Content-Length"))
				&& (error = [self _cfnHeaders:status headers:headers request:q body:body]))
			goto out;
		NSMutableData *raw = [NSMutableData data];
		BOOL none = [q.HTTPMethod.uppercaseString isEqual:@"HEAD"] || status == 204 || status == 304;
		NSString *length = CFNHeaderValue(headers, @"Content-Length");
		if (_kind == KIND_DOWNLOAD) {	/* kept for resume data, should the answer stop here */
			_partialResponse = _early ?: [[NSHTTPURLResponse alloc] initWithURL:q.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
			_partial = [CFNHeaderValue(headers, @"Transfer-Encoding").lowercaseString containsString:@"chunked"] ? raw : in;
		}
		if (none) {
			keep = keep && !in.length;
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
					if (n == 0) {
						/* the trailer ends with an empty line */
						[in replaceBytesInRange:NSMakeRange(0, nl.location) withBytes:NULL length:0];
						NSRange last;
						while ((last = [in rangeOfData:mark options:0 range:NSMakeRange(0, in.length)]).location == NSNotFound && !end)
							if ((error = [self _cfnReceive:&c into:in end:&end]))
								goto out;
						keep = keep && last.location != NSNotFound && NSMaxRange(last) == in.length;
						break;
					}
					if (in.length >= NSMaxRange(nl) + n + 2) {
						[raw appendData:[in subdataWithRange:NSMakeRange(NSMaxRange(nl), n)]];
						[in replaceBytesInRange:NSMakeRange(0, NSMaxRange(nl) + n + 2) withBytes:NULL length:0];
						if ((error = [self _cfnPiece:raw length:raw.length]))
							goto out;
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
			if ((error = [self _cfnPiece:in length:(NSUInteger)MIN(in.length, want)]))
				goto out;
			while (in.length < want && !end) {
				if ((error = [self _cfnReceive:&c into:in end:&end]))
					goto out;
				_received = MIN(in.length, want);
				if (in.length < want && !end && [c.link hasBytes] && [c.link status] != kCFStreamStatusAtEnd)
					continue;	/* what is there already is given at once */
				if ((error = [self _cfnPiece:in length:(NSUInteger)MIN(in.length, want)]))
					goto out;
				c.last = CFAbsoluteTimeGetCurrent();
			}
			if (length && in.length < want) {
				error = NSURLErrorNetworkConnectionLost;
				goto out;
			}
			keep = keep && length && in.length == want;
			[raw appendData:length ? [in subdataWithRange:NSMakeRange(0, (NSUInteger)want)] : in];
		}

		error = [self _cfnAnswer:url status:status headers:headers body:raw response:response data:result wire:wire];
	}
out:
	if (error && !c.connected && !reused)	/* no connection: only the start is told */
		_transaction->_lookup = _transaction->_connect = _transaction->_secure = _transaction->_connected = _transaction->_requestStart = _transaction->_requestEnd = nil;
	/* closed without an answer: a request that may be repeated is, on another connection, twice at most; one that may not is, only if it was never taken */
	if (nothing && !_cancelled && (reused || c.connected) && (error == NSURLErrorNetworkConnectionLost || (reused && error == NSURLErrorCannotConnectToHost))
			&& ([q.HTTPMethod isEqual:@"GET"] || [q.HTTPMethod isEqual:@"HEAD"]) && ++_lost < 3)
		error = CFN_AGAIN;
	/* a tunnel the proxy wants a password for */
	if (tls && error && proxy && !socks && !c.connected) {
		CFHTTPMessageRef answer = (CFHTTPMessageRef)CFReadStreamCopyProperty(c.link->in, kCFStreamPropertyCONNECTResponse);
		if (answer) {
			if (CFHTTPMessageIsHeaderComplete(answer) && CFHTTPMessageGetResponseStatusCode(answer) == 407) {
				NSString *offer = CFBridgingRelease(CFHTTPMessageCopyHeaderFieldValue(answer, CFSTR("Proxy-Authenticate")));
				if (offer)
					[_proxyOffered addObject:offer];
				proxyStream = -2102;
			}
			CFRelease(answer);
		}
	}
	/* nothing came back through the proxy */
	if (proxyFailure && !_refused && error && !c.connected && (error == NSURLErrorCannotConnectToHost || error == NSURLErrorSecureConnectionFailed || error == NSURLErrorNetworkConnectionLost)) {
		error = proxyFailure;
		_streamDomain = 4;
		_streamError = proxyStream;
	}
	/* a server that wanted the certificate it did not get: macOS 26.7.2 tries once more, asking again */
	if (_declined && error && error != NSURLErrorCancelled && !_responded) {
		if (++_clientAsked < 2)
			error = CFN_AGAIN;
		else {
			error = NSURLErrorSecureConnectionFailed;
			_streamDomain = kCFStreamErrorDomainSSL;
			_streamError = errSSLPeerHandshakeFail;
		}
	} else if (_declined && !error) {
		NSURLSession *session = _session;
		@synchronized (session) { session->_clients[_declined] = [NSNull null]; }
	}
	if (c.link && keep && !error)
		[self _cfnKeep:c.link for:key];
	c.link = nil;
	dispatch_semaphore_signal(slot);
	return error;
}

/* ---- passwords ---- */

/* the realm of an answer is the last one any of its challenges names */
static NSString *realmOf(NSArray *challenges)
{
	NSString *all = [challenges componentsJoinedByString:@", "];
	NSRange r = [all rangeOfString:@"realm=\"" options:NSBackwardsSearch | NSCaseInsensitiveSearch];
	if (r.location == NSNotFound)
		return nil;
	NSString *rest = [all substringFromIndex:NSMaxRange(r)];
	NSRange end = [rest rangeOfString:@"\""];
	return end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
}

/* the challenge of a scheme: "Digest ..." up to the next one */
static NSString *challengeOf(NSArray *challenges, NSString *scheme)
{
	for (NSString *c in challenges) {
		NSRange r = [c rangeOfString:[scheme stringByAppendingString:@" "] options:NSCaseInsensitiveSearch];
		if (r.location != NSNotFound)
			return [c substringFromIndex:r.location];
	}
	return nil;
}

static id authenticationFrom(NSURL *url, NSString *challenge)
{
	CFHTTPMessageRef m = CFHTTPMessageCreateResponse(NULL, 401, NULL, kCFHTTPVersion1_1);
	CFHTTPMessageSetHeaderFieldValue(m, CFSTR("WWW-Authenticate"), (__bridge CFStringRef)challenge);
	_CFHTTPMessageSetResponseURL(m, (__bridge CFURLRef)url);
	id a = CFBridgingRelease(CFHTTPAuthenticationCreateFromResponse(NULL, m));
	CFRelease(m);
	return a;
}

/* the Authorization header for q */
static NSString *headerFor(NSURLRequest *q, id auth, NSURLCredential *credential)
{
	CFHTTPMessageRef m = CFHTTPMessageCreateRequest(NULL, (__bridge CFStringRef)q.HTTPMethod, (__bridge CFURLRef)q.URL.absoluteURL, kCFHTTPVersion1_1);
	CFStreamError e;
	NSString *value = nil;
	if (CFHTTPMessageApplyCredentials(m, (__bridge CFHTTPAuthenticationRef)auth, (__bridge CFStringRef)credential.user, (__bridge CFStringRef)(credential.password ?: @""), &e))
		value = CFBridgingRelease(CFHTTPMessageCopyHeaderFieldValue(m, CFSTR("Authorization")));
	CFRelease(m);
	return value;
}

static NSString *originOf(NSURL *url)
{
	return [NSString stringWithFormat:@"%@://%@:%@", url.scheme.lowercaseString, url.host.lowercaseString, url.port ?: ([url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame ? @443 : @80)];
}

static NSString *folderOf(NSURL *url)
{
	NSString *path = [NSURLComponents componentsWithURL:url.absoluteURL resolvingAgainstBaseURL:NO].percentEncodedPath;
	NSRange r = [path rangeOfString:@"/" options:NSBackwardsSearch];
	return r.location == NSNotFound ? @"/" : [path substringToIndex:NSMaxRange(r)];
}

/* the header to send before being asked: of the deepest folder that holds the URL */
- (NSString *)_cfnKnownFor:(NSURLRequest *)q
{
	NSURLSession *session = _session;
	CFNKnown *best = nil;
	@synchronized (session) {
		for (CFNKnown *k in session->_known)
			if ([k->origin isEqual:originOf(q.URL)] && [folderOf(q.URL) hasPrefix:k->folder] && (!best || k->folder.length > best->folder.length))
				best = k;
	}
	return best ? headerFor(q, best->auth, best->credential) : nil;
}

- (void)_cfnKnow:(CFNTrying *)t url:(NSURL *)url
{
	if (!t->sending || t->sending.persistence == NSURLCredentialPersistenceNone)
		return;
	CFNKnown *k = [CFNKnown new];
	k->origin = originOf(url);
	k->folder = folderOf(url);
	k->auth = t->auth;
	k->credential = t->sending;
	NSURLSession *session = _session;
	@synchronized (session) {
		for (NSUInteger i = session->_known.count; i--; ) {
			CFNKnown *o = session->_known[i];
			if ([o->origin isEqual:k->origin] && [o->folder isEqual:k->folder])
				[session->_known removeObjectAtIndex:i];
		}
		[session->_known addObject:k];
	}
}

/* asks the delegate's task method; NO when it has none */
- (BOOL)_cfnAsk:(NSURLProtectionSpace *)space proposed:(NSURLCredential *)proposed failures:(NSInteger)failures response:(NSURLResponse *)response
	answer:(NSURLSessionAuthChallengeDisposition *)disposition credential:(NSURLCredential **)credential
{
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	if (![delegate respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)])
		return NO;
	NSURLAuthenticationChallenge *challenge = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:proposed previousFailureCount:failures
		failureResponse:response error:nil sender:[CFNChallengeSender new]];
	__block NSURLSessionAuthChallengeDisposition d = NSURLSessionAuthChallengePerformDefaultHandling;
	__block NSURLCredential *c = nil;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[session->_queue addOperationWithBlock:^{
		[delegate URLSession:session task:self didReceiveChallenge:challenge completionHandler:^(NSURLSessionAuthChallengeDisposition what, NSURLCredential *with) {
			d = what;
			c = with;
			dispatch_semaphore_signal(done);
		}];
	}];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	*disposition = d;
	*credential = c;
	return YES;
}

/* a 401 answer: YES to send q again (with _authorization, or without when giving up); NO to take the answer; *code to fail */
- (BOOL)_cfnChallenge:(CFNTrying *)t request:(NSURLRequest *)q response:(NSHTTPURLResponse *)response code:(NSInteger *)code
{
	if (t->giveUp)
		return NO;
	if (t->sending)
		t->failures++;
	t->sending = nil;
	_authorization = nil;
	NSURL *url = q.URL;
	NSURLCredentialStorage *storage = [_current _cfnProperty:CFN_NO_CREDENTIAL_STORAGE] ? nil : _session->_configuration->_credentials;
	BOOL https = [url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
	for (;;) {
		NSString *method = nil, *challenge = nil;
		BOOL offered = NO;
		for (NSString *scheme in @[@"Digest", @"Basic"]) {
			NSString *c = challengeOf(_offered, scheme);
			NSString *m = [scheme isEqual:@"Basic"] ? NSURLAuthenticationMethodHTTPBasic : NSURLAuthenticationMethodHTTPDigest;
			if (!c)
				continue;
			offered = YES;
			if (![t->rejected containsObject:m]) {
				challenge = c;
				method = m;
				break;
			}
		}
		if (!offered)
			return NO;
		id auth = challenge ? authenticationFrom(url, challenge) : nil;
		if (!auth)
			break;
		NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] initWithHost:url.host port:url.port ? url.port.integerValue : https ? 443 : 80
			protocol:https ? NSURLProtectionSpaceHTTPS : NSURLProtectionSpaceHTTP realm:realmOf(_offered) authenticationMethod:method];
		NSURLCredential *use = nil;
		if (!t->fromURL && url.user && url.password) {
			t->fromURL = YES;
			use = [NSURLCredential credentialWithUser:url.user.stringByRemovingPercentEncoding password:url.password.stringByRemovingPercentEncoding
				persistence:NSURLCredentialPersistenceForSession];
			[storage setDefaultCredential:use forProtectionSpace:space];
		} else {
			NSURLCredential *proposed = t->tried ?: t->fromURL ? nil : [storage defaultCredentialForProtectionSpace:space];
			NSURLSessionAuthChallengeDisposition d = NSURLSessionAuthChallengePerformDefaultHandling;
			NSURLCredential *given = nil;
			BOOL asked = [self _cfnAsk:space proposed:proposed failures:t->failures response:response answer:&d credential:&given];
			if (asked && d == NSURLSessionAuthChallengeCancelAuthenticationChallenge) {
				*code = NSURLErrorCancelled;
				_cancelled = 1;
				return NO;
			}
			if (asked && d == NSURLSessionAuthChallengeRejectProtectionSpace) {
				[t->rejected addObject:method];
				continue;
			}
			if (asked && d == NSURLSessionAuthChallengeUseCredential && given.user) {
				use = given;
				if (use != proposed)
					[storage setDefaultCredential:use forProtectionSpace:space];
			} else if ((!asked || d == NSURLSessionAuthChallengePerformDefaultHandling) && proposed && !t->failures)
				use = proposed;
			if (use)
				t->tried = use;
		}
		if (!use)
			break;
		t->auth = auth;
		t->sending = use;
		_authorization = headerFor(q, auth, use);
		return _authorization != nil;
	}
	/* no password: macOS asks once more without one and takes that answer */
	t->giveUp = YES;
	return YES;
}

/* a proxy that wants a password for the tunnel: YES to try again with _proxyAuthorization */
- (BOOL)_cfnProxyChallenge:(CFNTrying *)t code:(NSInteger *)code
{
	if (!challengeOf(_proxyOffered, @"Basic"))
		return NO;
	NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] initWithProxyHost:_proxyHost port:_proxyPort type:NSURLProtectionSpaceHTTPSProxy realm:nil
		authenticationMethod:NSURLAuthenticationMethodHTTPBasic];
	NSURLCredential *proposed = t->tried ?: [([_current _cfnProperty:CFN_NO_CREDENTIAL_STORAGE] ? nil : _session->_configuration->_credentials) defaultCredentialForProtectionSpace:space];
	NSURLSessionAuthChallengeDisposition d = NSURLSessionAuthChallengePerformDefaultHandling;
	NSURLCredential *given = nil, *use = nil;
	NSHTTPURLResponse *answer = [[NSHTTPURLResponse alloc] initWithURL:_current.URL statusCode:407 HTTPVersion:@"HTTP/1.1" headerFields:@{}];
	BOOL asked = [self _cfnAsk:space proposed:proposed failures:t->failures response:answer answer:&d credential:&given];
	if (asked && d == NSURLSessionAuthChallengeCancelAuthenticationChallenge) {
		*code = NSURLErrorCancelled;
		_cancelled = 1;
		return NO;
	}
	if (asked && d == NSURLSessionAuthChallengeUseCredential && given.user)
		use = given;
	else if ((!asked || d == NSURLSessionAuthChallengePerformDefaultHandling) && proposed && !t->failures)
		use = proposed;
	if (!use)
		return NO;
	t->tried = use;
	t->failures++;
	NSData *pair = [[NSString stringWithFormat:@"%@:%@", use.user, use.password ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
	_proxyAuthorization = [@"Basic " stringByAppendingString:[pair base64EncodedStringWithOptions:0]];
	return YES;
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

/* ---- connections kept open ---- */

/* one of the session's requests to a server, at most HTTPMaximumConnectionsPerHost at once */
- (dispatch_semaphore_t)_cfnSlot:(NSString *)key
{
	NSURLSession *session = _session;
	dispatch_semaphore_t slot;
	@synchronized (session) {
		slot = session->_slots[key];
		if (!slot)
			session->_slots[key] = slot = dispatch_semaphore_create(MAX(session->_configuration->_perHost, 1));
	}
	while (dispatch_semaphore_wait(slot, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 50)))
		if (_cancelled)
			return nil;
	return slot;
}

/* the connection used last that the server has not closed meanwhile: bytes or an end to read say it has */
- (CFNLink *)_cfnTake:(NSString *)key
{
	NSURLSession *session = _session;
	for (;;) {
		CFNLink *link;
		@synchronized (session) {
			NSMutableArray *a = session->_idle[key];
			link = a.lastObject;
			if (link)
				[a removeLastObject];
		}
		if (!link || (CFAbsoluteTimeGetCurrent() - link->since < 60 && [link status] == kCFStreamStatusOpen && ![link hasBytes]))
			return link;
	}
}

- (void)_cfnKeep:(CFNLink *)link for:(NSString *)key
{
	link->since = CFAbsoluteTimeGetCurrent();
	NSURLSession *session = _session;
	@synchronized (session) {
		NSMutableArray *a = session->_idle[key];
		if (!a)
			session->_idle[key] = a = [NSMutableArray array];
		[a addObject:link];
	}
}

/* ---- protocol classes ---- */

/* the class that loads the request; _NSURLHTTPProtocol: the exchange below.  HTTP needs not be in the list. */
/* the transaction of a look into the cache */
- (void)_cfnLookedUp:(NSURLRequest *)q answer:(NSURLResponse *)response
{
	NSURLSessionTaskTransactionMetrics *t = [self _cfnBegin:q];
	t->_fetchType = NSURLSessionTaskMetricsResourceFetchTypeLocalCache;
	t->_response = response;
	t->_requestStart = t->_requestEnd = t->_responseStart = t->_responseEnd = [NSDate date];
}

- (NSURLSessionTaskTransactionMetrics *)_cfnBegin:(NSURLRequest *)q
{
	NSURLSessionTaskTransactionMetrics *t = [NSURLSessionTaskTransactionMetrics new];
	t->_request = [q copy];
	t->_fetch = [NSDate date];
	t->_fetchType = NSURLSessionTaskMetricsResourceFetchTypeNetworkLoad;
	[_transactions addObject:t];
	_transaction = t;
	return t;
}

/* on the delegate queue, before the task's completion */
- (void)_cfnMeasured:(id)delegate session:(NSURLSession *)session
{
	if ([delegate respondsToSelector:@selector(URLSession:task:didFinishCollectingMetrics:)])
		[delegate URLSession:session task:self didFinishCollectingMetrics:CFNTaskMetrics(_transactions, _began, _redirects)];
}

/* the opening handshake is over: talk until the connection ends, then complete the task */
- (void)_cfnSocket:(NSHTTPURLResponse *)response code:(NSInteger)code
{
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	NSError *error = nil;
	if (!code && (!_socketLink || _cancelled))
		code = _cancelled ? NSURLErrorCancelled : NSURLErrorBadServerResponse;
	_response = response;
	if (code)
		error = [self _cfnError:code];
	else {
		CFNSetPeerAddress(response, _peer);
		NSString *protocol = CFNHeaderValue(response.allHeaderFields, @"Sec-WebSocket-Protocol");
		if ([delegate respondsToSelector:@selector(URLSession:webSocketTask:didOpenWithProtocol:)])
			[self _cfnOnQueue:^{ [delegate URLSession:session webSocketTask:(NSURLSessionWebSocketTask *)self didOpenWithProtocol:protocol]; }];
		NSURLSessionTask *task = self;
		error = [_socket run:_socketLink rest:_socketRest extensions:CFNHeaderValue(response.allHeaderFields, @"Sec-WebSocket-Extensions")
			cancelled:^BOOL { return task->_cancelled != 0; }];
		if (error && [error.domain isEqual:NSURLErrorDomain])
			error = [self _cfnError:error.code];
		_socketLink = nil;
		_socketRest = nil;
	}
	/* a closed connection has told its waiting handlers already */
	if (error)
		[_socket end:error];
	[self _cfnOnQueue:^{
		self->_error = error;
		self->_state = NSURLSessionTaskStateCompleted;
		[self _cfnMeasured:delegate session:session];
		if ([delegate respondsToSelector:@selector(URLSession:task:didCompleteWithError:)])
			[delegate URLSession:session task:self didCompleteWithError:error];
	}];
	_handler = nil;
	_session = nil;
	[session _cfnDone:self];
}

- (Class)_cfnProtocolFor:(NSURLRequest *)q
{
	NSArray *classes = _session->_configuration->_protocols ?: @[];
	if (_session->_registered)
		classes = [[NSURLProtocol _cfnRegistered] arrayByAddingObjectsFromArray:classes];
	for (Class c in classes)
		if ([c canInitWithTask:self])
			return c;
	/* what the system loads itself needs not be in the list */
	for (Class c in CFNDefaultProtocols())
		if ([c canInitWithRequest:q])
			return c;
	return nil;
}

/* a challenge a protocol class makes: the delegate answers, the class's sender hears it */
- (void)_cfnProtocolChallenge:(NSURLAuthenticationChallenge *)challenge
{
	NSURLSession *session = _session;
	id delegate = session->_delegate;
	id<NSURLAuthenticationChallengeSender> sender = challenge.sender;
	BOOL byTask = [delegate respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)];
	if (!byTask && ![delegate respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)]) {
		[sender performDefaultHandlingForAuthenticationChallenge:challenge];
		return;
	}
	void (^answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *) = ^(NSURLSessionAuthChallengeDisposition d, NSURLCredential *c) {
		if (d == NSURLSessionAuthChallengeUseCredential && c)
			[sender useCredential:c forAuthenticationChallenge:challenge];
		else if (d == NSURLSessionAuthChallengeUseCredential)
			[sender continueWithoutCredentialForAuthenticationChallenge:challenge];
		else if (d == NSURLSessionAuthChallengeCancelAuthenticationChallenge)
			[sender cancelAuthenticationChallenge:challenge];
		else if (d == NSURLSessionAuthChallengeRejectProtectionSpace)
			[sender rejectProtectionSpaceAndContinueWithChallenge:challenge];
		else
			[sender performDefaultHandlingForAuthenticationChallenge:challenge];
	};
	[session->_queue addOperationWithBlock:^{
		if (byTask)
			[delegate URLSession:session task:self didReceiveChallenge:challenge completionHandler:answer];
		else
			[delegate URLSession:session didReceiveChallenge:challenge completionHandler:answer];
	}];
}

/* one load by a class of its own, waited for; the request timeout is the longest the class may be silent */
- (CFNProtocolLoad *)_cfnLoad:(Class)cls request:(NSURLRequest *)q code:(NSInteger *)code
{
	CFNProtocolLoad *load = [CFNProtocolLoad new];
	NSURLSessionTask *task = self;
	load->_ask = ^(NSURLAuthenticationChallenge *c) { [task _cfnProtocolChallenge:c]; };
	NSMutableURLRequest *r = [q mutableCopy];
	NSDictionary *added = _session->_configuration->_headers;
	for (NSString *name in added)
		if (![r valueForHTTPHeaderField:name])
			[r setValue:added[name] forHTTPHeaderField:name];
	[load start:cls task:self request:r];
	NSTimeInterval limit = q.timeoutInterval, quiet = 0;
	NSUInteger had = 0;
	while (dispatch_semaphore_wait(load->_done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20))) {
		quiet = load->_data.length == had ? quiet + 0.05 : 0;
		had = load->_data.length;
		if (_cancelled || quiet > limit) {
			*code = _cancelled ? NSURLErrorCancelled : NSURLErrorTimedOut;
			load->_over = YES;
			break;
		}
	}
	load->_ask = nil;
	[load stop];
	return load;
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
	Class protocol = Nil;	/* Nil: HTTP, done here */
	NSError *failed = nil;	/* the error a protocol class gave */
	BOOL offerIt = NO;

	if (_cancelled)
		code = NSURLErrorCancelled;
	else if (_socket)
		;	/* ws and wss are spoken here */
	else if (!(protocol = [self _cfnProtocolFor:q]))
		code = NSURLErrorUnsupportedURL;
	else if (protocol == [_NSURLHTTPProtocol class]) {
		protocol = Nil;
		if (!q.URL.host.length)
			code = NSURLErrorCannotFindHost;
	} else {
		if (![NSURLProtocol propertyForKey:CFN_CANONICAL inRequest:q])
			q = [[protocol canonicalRequestForRequest:q] mutableCopy];
		body = _upload ?: q.HTTPBody;
	}

	NSURLRequestCachePolicy policy = q.cachePolicy ?: config->_cachePolicy;
	BOOL get = [q.HTTPMethod isEqual:@"GET"];
	if (!code && !protocol && !_socket && get && policy != NSURLRequestReloadIgnoringLocalCacheData && policy != NSURLRequestReloadIgnoringLocalAndRemoteCacheData) {
		NSCachedURLResponse *hit = [config->_cache cachedResponseForRequest:q];
		if (hit && (policy == NSURLRequestReturnCacheDataElseLoad || policy == NSURLRequestReturnCacheDataDontLoad || fresh(hit))) {
			response = (NSHTTPURLResponse *)hit.response;
			data = hit.data;
			fromCache = YES;
		}
	}
	if (!code && !fromCache && policy == NSURLRequestReturnCacheDataDontLoad)
		code = NSURLErrorResourceUnavailable;

	_streams = !_handler && delegate != nil;
	if (_resume && !code)
		[self _cfnContinue:q];
	CFNTrying *trying = [CFNTrying new], *proxyTrying = [CFNTrying new];
	trying->rejected = [NSMutableSet set];
	_transactions = [NSMutableArray array];
	_began = [NSDate date];
	/* an answer from the cache is a transaction of its own; so is one that was there and not used */
	if (fromCache || (!code && !protocol && !_socket && get && [config->_cache cachedResponseForRequest:q])) {
		[self _cfnLookedUp:q answer:fromCache ? response : [config->_cache cachedResponseForRequest:q].response];
	}
	NSString *givenAuthorization = [q valueForHTTPHeaderField:@"Authorization"];
	_given = givenAuthorization != nil;
	BOOL fresh_ = YES;	/* q has not been sent yet */
	for (int hops = 0; !code && !fromCache; ) {
		response = nil;
		NSURLRequest *moved = nil;	/* where a protocol class sends the load */
		NSInteger s = 0;
		if (protocol) {
			CFNProtocolLoad *load = [self _cfnLoad:protocol request:q code:&code];
			if (!code && load->_error)
				failed = load->_error, code = load->_error.code ?: NSURLErrorUnknown;
			if (code)
				break;
			response = (NSHTTPURLResponse *)load->_response;
			data = [load->_data copy];
			wire = data.length;
			offerIt = load->_policy != NSURLCacheStorageNotAllowed;
			moved = load->_redirect;
			if (!moved)
				break;
			s = [response respondsToSelector:@selector(statusCode)] ? response.statusCode : 302;
		} else {
		if (fresh_ && !givenAuthorization)
			_authorization = [self _cfnKnownFor:q];
		if (fresh_)
			_lost = 0;
		fresh_ = NO;
		/* a host that asked for TLS is spoken to over TLS, without a word to the delegate */
		if ([q.URL.scheme caseInsensitiveCompare:@"http"] == NSOrderedSame && [config->_hsts shouldPromoteHostToHTTPS:q.URL.host]) {
			NSURLComponents *parts = [NSURLComponents componentsWithURL:q.URL resolvingAgainstBaseURL:YES];
			parts.scheme = @"https";
			if (parts.port.intValue == 80)
				parts.port = @443;
			q.URL = parts.URL;
			@synchronized (self) { _current = [q copy]; }
		}
		[self _cfnBegin:q];
		code = [self _cfnExchange:q body:body response:&response data:&data wire:&wire];
		_transaction->_response = response;
		if (response) {
			_transaction->_responseEnd = [NSDate date];
			_transaction->_responseBody = wire;
			_transaction->_responseDecoded = data.length;
		}
		if (code == CFN_AGAIN) {
			code = 0;
			_streamError = 0;
			continue;
		}
		if (code == CFN_HTTPS_PROXY_FAILURE && _streamError == -2102) {
			NSInteger other = 0;
			if ([self _cfnProxyChallenge:proxyTrying code:&other]) {
				code = 0;
				continue;
			}
			if (other) {
				code = other;
				_streamError = 0;
			}
		}
		if (code)
			break;
		if (_responded) {
			[self _cfnKnow:trying url:q.URL];
			break;
		}
		if (body.length && [delegate respondsToSelector:@selector(URLSession:task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)]) {
			int64_t all = body.length;
			[session->_queue addOperationWithBlock:^{ [delegate URLSession:session task:self didSendBodyData:all totalBytesSent:all totalBytesExpectedToSend:all]; }];
		}
		NSString *strict = CFNHeaderValue(response.allHeaderFields, @"Strict-Transport-Security");
		if (strict && [q.URL.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame && !_overridden)
			[config->_hsts handleSTSHeader:strict forURL:q.URL];
		NSHTTPCookieStorage *jar = [q _cfnProperty:CFN_COOKIE_STORAGE] ?: config->_cookies;
		if (q.HTTPShouldHandleCookies && config->_setCookies && jar)
			[jar setCookies:[NSHTTPCookie cookiesWithResponseHeaderFields:response.allHeaderFields forURL:q.URL] forURL:q.URL mainDocumentURL:q.mainDocumentURL ?: q.URL];
		s = response.statusCode;
		if (s == 401 && !givenAuthorization) {
			if ([self _cfnChallenge:trying request:q response:response code:&code])
				continue;
			if (code)
				break;
		} else
			[self _cfnKnow:trying url:q.URL];
		}
		NSString *location = protocol ? nil : CFNHeaderValue(response.allHeaderFields, @"Location");
		if (!moved && !(location && (s == 301 || s == 302 || s == 303 || s == 307 || s == 308)))
			break;
		_redirects++;
		if (hops++ >= 20) {
			code = NSURLErrorHTTPTooManyRedirects;
			break;
		}
		NSURL *next = moved ? moved.URL : [[NSURL URLWithString:location relativeToURL:q.URL] absoluteURL];
		if (!next) {
			code = NSURLErrorBadServerResponse;
			break;
		}
		NSMutableURLRequest *n = [(moved ?: q) mutableCopy];
		n.URL = next;
		NSString *m = q.HTTPMethod;
		if (!moved && ((s == 303 && ![m isEqual:@"HEAD"]) || ((s == 301 || s == 302) && [m isEqual:@"POST"]))) {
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
		/* the request a redirect leads to is not made canonical again */
		protocol = [self _cfnProtocolFor:q];
		if (!protocol) {
			code = NSURLErrorUnsupportedURL;
			break;
		}
		if (protocol == [_NSURLHTTPProtocol class])
			protocol = Nil;
		trying = [CFNTrying new];
		trying->rejected = [NSMutableSet set];
		_authorization = nil;
		fresh_ = YES;
		if (!protocol && [q.HTTPMethod isEqual:@"GET"] && [config->_cache cachedResponseForRequest:q])
			[self _cfnLookedUp:q answer:[config->_cache cachedResponseForRequest:q].response];
	}
	if (_socket) {
		[self _cfnSocket:response code:code];
		return;
	}
	if (!code && _cancelled)
		code = NSURLErrorCancelled;
	if (_z) {
		inflateEnd(_z);
		free(_z);
		_z = NULL;
	}
	if (_responded && !code)
		response = _early;
	/* the rest joins what was there */
	if (!code && _resume) {
		if (!_responded)
			[self _cfnResumed:response];
		if (_offset) {
			NSMutableData *all = [_have mutableCopy];
			[all appendData:data ?: [NSData data]];
			data = all;
			wire = all.length;
		}
	}

	NSCachedURLResponse *offer = nil;
	if (!code) {
		_response = response;
		CFNSetPeerAddress(response, _peer);
		_expectedReceive = response.expectedContentLength;
		_received = fromCache || _streams ? data.length : wire;
		BOOL kept = protocol ? offerIt : response.statusCode == 200 || storable(response);
		if (!fromCache && get && _kind != KIND_DOWNLOAD && kept) {
			NSCachedURLResponse *c = [[NSCachedURLResponse alloc] initWithResponse:response data:data];
			if (!_handler && [delegate respondsToSelector:@selector(URLSession:dataTask:willCacheResponse:completionHandler:)])
				offer = c;	/* the delegate has a word, after it has had the data: also about an answer that will not be kept */
			else if (!protocol && storable(response))
				[config->_cache storeCachedResponse:c forRequest:q];
		}
		/* an answer that says nothing about keeping it is kept in memory all the same, also a POST's and a 404: macOS does */
		NSString *control = CFNHeaderValue([response respondsToSelector:@selector(allHeaderFields)] ? response.allHeaderFields : nil, @"Cache-Control");
		if (!fromCache && !protocol && _kind != KIND_DOWNLOAD && (response.statusCode == 200 || response.statusCode == 404) && !storable(response) && data.length <= config->_cache.memoryCapacity / 20
				&& ![control.lowercaseString containsString:@"no-store"])
			[config->_cache storeCachedResponse:[[NSCachedURLResponse alloc] initWithResponse:response data:data ?: [NSData data] userInfo:nil
				storagePolicy:NSURLCacheStorageAllowedInMemoryOnly] forRequest:q];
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
		if (!_responded && _kind != KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveResponse:completionHandler:)]) {
			__block NSURLSessionResponseDisposition what = NSURLSessionResponseAllow;
			/* a body that was waited for is counted once the delegate has let it through */
			int64_t all = _received;
			if (_streams)
				_received = 0;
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
			if (!code)
				_received = all;
		}
		if (!code && !_responded && _kind != KIND_DOWNLOAD && data.length && [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveData:)])
			[self _cfnOnQueue:^{ [delegate URLSession:session dataTask:(NSURLSessionDataTask *)self didReceiveData:data]; }];
		if (!code && offer) {
			__block NSCachedURLResponse *kept = nil;
			dispatch_semaphore_t done = dispatch_semaphore_create(0);
			[session->_queue addOperationWithBlock:^{
				[delegate URLSession:session dataTask:(NSURLSessionDataTask *)self willCacheResponse:offer completionHandler:^(NSCachedURLResponse *c) {
					kept = c;
					dispatch_semaphore_signal(done);
				}];
			}];
			dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
			if (kept && [response respondsToSelector:@selector(statusCode)] && storable(response))
				[config->_cache storeCachedResponse:kept forRequest:q];
		}
		if (!code && !_responded && _kind == KIND_DOWNLOAD && data.length && [delegate respondsToSelector:@selector(URLSession:downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:)]) {
			int64_t n = data.length, expected = response.expectedContentLength;
			[self _cfnOnQueue:^{ [delegate URLSession:session downloadTask:(NSURLSessionDownloadTask *)self didWriteData:n totalBytesWritten:n totalBytesExpectedToWrite:expected]; }];
		}
		if (!code && _kind == KIND_DOWNLOAD && [delegate respondsToSelector:@selector(URLSession:downloadTask:didFinishDownloadingToURL:)])
			[self _cfnOnQueue:^{ [delegate URLSession:session downloadTask:(NSURLSessionDownloadTask *)self didFinishDownloadingToURL:file]; }];
	}

	NSError *error = code ? [self _cfnError:code] : nil;
	if (failed) {	/* the class's error, with the task's two keys */
		NSMutableDictionary *info = [failed.userInfo mutableCopy] ?: [NSMutableDictionary dictionary];
		info[@"_NSURLErrorFailingURLSessionTaskErrorKey"] = _name;
		info[@"_NSURLErrorRelatedURLSessionTaskErrorKey"] = @[_name];
		error = [NSError errorWithDomain:failed.domain code:failed.code userInfo:info];
	}
	void (^producer)(NSData *) = _producer;
	NSData *resume = code && (producer || !_cancelled) ? [self _cfnResumeData] : nil;
	if (resume) {
		NSMutableDictionary *info = [error.userInfo mutableCopy];
		info[NSURLSessionDownloadTaskResumeData] = resume;
		error = [NSError errorWithDomain:error.domain code:error.code userInfo:info];
	}
	_partial = nil;
	_producer = nil;
	if (producer)
		[_session->_queue addOperationWithBlock:^{ producer(resume); }];
	id handler = _handler;
	[self _cfnOnQueue:^{
		self->_error = error;
		self->_state = NSURLSessionTaskStateCompleted;
		[self _cfnMeasured:delegate session:session];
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

@implementation NSURLSessionWebSocketMessage {
	NSURLSessionWebSocketMessageType _type;
	NSData *_data;
	NSString *_string;
}
- (instancetype)initWithData:(NSData *)data
{
	if ((self = [super init])) {
		_type = NSURLSessionWebSocketMessageTypeData;
		_data = [data copy];
	}
	return self;
}
- (instancetype)initWithString:(NSString *)string
{
	if ((self = [super init])) {
		_type = NSURLSessionWebSocketMessageTypeString;
		_string = [string copy];
	}
	return self;
}
- (NSURLSessionWebSocketMessageType)type { return _type; }
- (NSData *)data { return _data; }
- (NSString *)string { return _string; }
@end

@implementation NSURLSessionWebSocketTask
- (void)sendMessage:(NSURLSessionWebSocketMessage *)m completionHandler:(void (^)(NSError *))h
{
	[_socket send:m.type == NSURLSessionWebSocketMessageTypeString ? (id)m.string : (id)m.data handler:h];
}
- (void)receiveMessageWithCompletionHandler:(void (^)(NSURLSessionWebSocketMessage *, NSError *))h
{
	[_socket receive:^(id value, NSError *error) {
		NSURLSessionWebSocketMessage *m = !value ? nil : [value isKindOfClass:[NSString class]] ? [[NSURLSessionWebSocketMessage alloc] initWithString:value]
			: [[NSURLSessionWebSocketMessage alloc] initWithData:value];
		h(m, error);
	}];
}
- (void)sendPingWithPongReceiveHandler:(void (^)(NSError *))h { [_socket ping:h]; }
- (void)cancelWithCloseCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason
{
	BOOL started;
	@synchronized (self) { started = _started; }
	[_socket closeWithCode:code reason:reason];
	if (!started)
		[self cancel];
}
- (NSURLSessionWebSocketCloseCode)closeCode { return _socket.closeCode; }
- (NSData *)closeReason { return _socket.closeReason; }
- (NSInteger)maximumMessageSize { return _socket.maximumMessageSize; }
- (void)setMaximumMessageSize:(NSInteger)n { _socket.maximumMessageSize = n; }
@end
@implementation NSURLSessionUploadTask
@end
@implementation NSURLSessionDownloadTask
- (void)cancelByProducingResumeData:(void (^)(NSData *))h
{
	BOOL late;
	@synchronized (self) {
		late = _state == NSURLSessionTaskStateCompleted || _cancelled;
		if (!late)
			_producer = [h copy];
	}
	if (late)
		h(nil);
	else
		[self cancel];
}
@end

@implementation NSURLSession

static NSURLSession *sharedSession;

+ (NSURLSession *)sharedSession
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sharedSession = [[NSURLSession alloc] _initCFN:[NSURLSessionConfiguration defaultSessionConfiguration] delegate:nil queue:nil];
		sharedSession->_shared = YES;
		sharedSession->_registered = YES;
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
		_known = [NSMutableArray array];
		_clients = [NSMutableDictionary dictionary];
		_peers = [NSMutableDictionary dictionary];
		_certified = [NSMutableSet set];
		_two = [NSMutableDictionary dictionary];
		_idle = [NSMutableDictionary dictionary];
		_slots = [NSMutableDictionary dictionary];
	}
	return self;
}

- (void)_cfnUseRegistered { _registered = YES; }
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

- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)d { return [self downloadTaskWithResumeData:d completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)d completionHandler:(DownloadHandler)h
{
	NSDictionary *info = resumeInfo(d);
	NSURLRequest *current = resumeRequest(info, resumeCurrent), *original = resumeRequest(info, resumeOriginal);
	NSURLSessionTask *t = [self _cfnTask:[NSURLSessionDownloadTask class] kind:KIND_DOWNLOAD request:current ?: original upload:nil handler:h];
	if (original)
		t->_original = original;
	t->_resume = info;
	return (id)t;
}

- (NSURLSessionWebSocketTask *)webSocketTaskWithRequest:(NSURLRequest *)q protocols:(NSArray *)protocols
{
	NSURLSessionWebSocketTask *t = (id)[self _cfnTask:[NSURLSessionWebSocketTask class] kind:KIND_DATA request:q upload:nil handler:nil];
	NSURLSessionTask *task = t;
	NSOperationQueue *queue = _queue;
	id delegate = _delegate;
	NSURLSession *session = self;
	task->_socketProtocols = [protocols copy];
	task->_name = [task->_name stringByReplacingOccurrencesOfString:@"LocalDataTask" withString:@"LocalWebSocketTask"];
	task->_socket = [CFNSocket new];
	task->_socket.deliver = ^(void (^block)(void)) { [queue addOperationWithBlock:block]; };
	if ([delegate respondsToSelector:@selector(URLSession:webSocketTask:didCloseWithCode:reason:)]) {
		__weak NSURLSessionWebSocketTask *weak = t;
		task->_socket.closed = ^(NSInteger code, NSData *reason) { [delegate URLSession:session webSocketTask:weak didCloseWithCode:code reason:reason]; };
	}
	return t;
}
- (NSURLSessionWebSocketTask *)webSocketTaskWithRequest:(NSURLRequest *)q { return [self webSocketTaskWithRequest:q protocols:nil]; }
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)u { return [self webSocketTaskWithRequest:[NSURLRequest requestWithURL:u] protocols:nil]; }
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)u protocols:(NSArray *)p { return [self webSocketTaskWithRequest:[NSURLRequest requestWithURL:u] protocols:p]; }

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
	@synchronized (self) { [_idle removeAllObjects]; }
	id delegate = _delegate;
	if (!delegate)
		return;
	[_queue addOperationWithBlock:^{
		@synchronized (self) {
			[self->_two removeAllObjects];
			[self->_idle removeAllObjects];
		}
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
/* connections kept for a next request are dropped; the HTTP/2 ones take no new requests */
- (void)_cfnCloseIdle
{
	@synchronized (self) {
		[_idle removeAllObjects];
		[_two removeAllObjects];
	}
}
- (void)resetWithCompletionHandler:(void (^)(void))h
{
	[_configuration->_cache removeAllCachedResponses];
	[_configuration->_cookies removeCookiesSinceDate:[NSDate distantPast]];
	[_queue addOperationWithBlock:h];
}

@end
