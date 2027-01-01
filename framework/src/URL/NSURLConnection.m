/*
 * NSURLConnection over the NSURLSession of this framework.  All connections of the process share one session with the shared cookies, cache and credentials;
 * the delegate hears from its connection on the run loop it is scheduled in, or on its operation queue.  Order and errors as recorded from macOS 26.7.2
 * (framework/test/urltest.m, section "connection").  BSD-2-Clause.
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>

@protocol CFNCredentialQuestion
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection;
@end

typedef void (^CFNChallengeAnswer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *);

/* what the delegate's calls on challenge.sender come to */
@interface CFNConnectionSender : NSObject <NSURLAuthenticationChallengeSender> {
@public
	CFNChallengeAnswer answer;
	BOOL *cancelled;
}
@end

@implementation CFNConnectionSender
- (void)_cfnAnswer:(NSURLSessionAuthChallengeDisposition)d with:(NSURLCredential *)c
{
	CFNChallengeAnswer a;
	@synchronized (self) {
		a = answer;
		answer = nil;
	}
	if (a)
		a(d, c);
}
- (void)useCredential:(NSURLCredential *)c forAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self _cfnAnswer:NSURLSessionAuthChallengeUseCredential with:c]; }
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self _cfnAnswer:NSURLSessionAuthChallengeUseCredential with:nil]; }
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
	if (cancelled)
		*cancelled = YES;
	[self _cfnAnswer:NSURLSessionAuthChallengeCancelAuthenticationChallenge with:nil];
}
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self _cfnAnswer:NSURLSessionAuthChallengePerformDefaultHandling with:nil]; }
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)ch { [self _cfnAnswer:NSURLSessionAuthChallengeRejectProtectionSpace with:nil]; }
@end

@interface NSURLConnection () {
@public
	NSURLRequest *_original, *_current;
	id _delegate;			/* kept until the end, as documented */
	NSURLSessionDataTask *_task;
	NSOperationQueue *_queue;
	NSOperation *_last;		/* the delegate hears one thing after another, also on a wide queue */
	NSMutableArray *_loops;		/* [run loop, mode]; a CFRunLoopRef for CFURLConnection */
	CFRunLoopSourceRef _source;	/* keeps the run loop running while the connection waits */
	BOOL _started, _over, _authCancelled;
	Class _protocol;
}
@end

/* the errors of a connection name no task */
static NSError *connectionError(NSError *e, BOOL authCancelled)
{
	if (!e)
		return nil;
	NSMutableDictionary *info = [e.userInfo mutableCopy];
	[info removeObjectForKey:@"_NSURLErrorFailingURLSessionTaskErrorKey"];
	[info removeObjectForKey:@"_NSURLErrorRelatedURLSessionTaskErrorKey"];
	if (authCancelled && e.code == NSURLErrorCancelled) {
		[info removeObjectForKey:NSLocalizedDescriptionKey];
		[info removeObjectForKey:NSUnderlyingErrorKey];
		return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUserCancelledAuthentication userInfo:info];
	}
	return [NSError errorWithDomain:e.domain code:e.code userInfo:info];
}

@interface CFNConnectionRouter : NSObject <NSURLSessionDataDelegate> {
@public
	NSMutableDictionary *_connections;	/* task -> NSURLConnection, while it runs */
}
@end

static CFNConnectionRouter *router;

static NSURLSession *connectionSession(void)
{
	static NSURLSession *session;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		router = [CFNConnectionRouter new];
		router->_connections = [NSMutableDictionary dictionary];
		NSOperationQueue *q = [NSOperationQueue new];
		q.maxConcurrentOperationCount = 1;
		session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration] delegate:router delegateQueue:q];
		[session _cfnUseRegistered];
	});
	return session;
}

@interface NSURLConnection (CFNPrivate)
- (void)_cfnDeliver:(void (^)(void))block;
- (void)_cfnEnd;
@end

@implementation CFNConnectionRouter
- (NSURLConnection *)_cfnOf:(NSURLSessionTask *)t
{
	@synchronized (self) { return _connections[[NSValue valueWithNonretainedObject:t]]; }
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))h
{
	NSURLConnection *c = [self _cfnOf:t];
	if (!c) {
		h(q);
		return;
	}
	[c _cfnDeliver:^{
		h([c->_delegate respondsToSelector:@selector(connection:willSendRequest:redirectResponse:)] ? [c->_delegate connection:c willSendRequest:q redirectResponse:r] : q);
	}];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)ch completionHandler:(CFNChallengeAnswer)h
{
	NSURLConnection *c = [self _cfnOf:t];
	if (!c) {	/* a load without a delegate */
		h(NSURLSessionAuthChallengePerformDefaultHandling, nil);
		return;
	}
	[c _cfnDeliver:^{
		id d = c->_delegate;
		BOOL modern = [d respondsToSelector:@selector(connection:willSendRequestForAuthenticationChallenge:)];
		BOOL legacy = [d respondsToSelector:@selector(connection:didReceiveAuthenticationChallenge:)]
			&& (![d respondsToSelector:@selector(connection:canAuthenticateAgainstProtectionSpace:)] || modern
				|| [d connection:c canAuthenticateAgainstProtectionSpace:ch.protectionSpace]);
		if (!modern && !legacy) {
			h(NSURLSessionAuthChallengePerformDefaultHandling, nil);
			return;
		}
		CFNConnectionSender *sender = [CFNConnectionSender new];
		sender->answer = [h copy];
		sender->cancelled = &c->_authCancelled;
		NSURLAuthenticationChallenge *mine = [[NSURLAuthenticationChallenge alloc] initWithAuthenticationChallenge:ch sender:sender];
		if (modern)
			[d connection:c willSendRequestForAuthenticationChallenge:mine];
		else
			[d connection:c didReceiveAuthenticationChallenge:mine];
	}];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didSendBodyData:(int64_t)n totalBytesSent:(int64_t)total totalBytesExpectedToSend:(int64_t)expected
{
	NSURLConnection *c = [self _cfnOf:t];
	[c _cfnDeliver:^{
		if ([c->_delegate respondsToSelector:@selector(connection:didSendBodyData:totalBytesWritten:totalBytesExpectedToWrite:)])
			[c->_delegate connection:c didSendBodyData:(NSInteger)n totalBytesWritten:(NSInteger)total totalBytesExpectedToWrite:(NSInteger)expected];
	}];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	NSURLConnection *c = [self _cfnOf:t];
	[c _cfnDeliver:^{
		if ([c->_delegate respondsToSelector:@selector(connection:didReceiveResponse:)])
			[c->_delegate connection:c didReceiveResponse:r];
	}];
	h(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)data
{
	NSURLConnection *c = [self _cfnOf:t];
	[c _cfnDeliver:^{
		if ([c->_delegate respondsToSelector:@selector(connection:didReceiveData:)])
			[c->_delegate connection:c didReceiveData:data];
	}];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t willCacheResponse:(NSCachedURLResponse *)r completionHandler:(void (^)(NSCachedURLResponse *))h
{
	NSURLConnection *c = [self _cfnOf:t];
	if (!c) {
		h(r);
		return;
	}
	[c _cfnDeliver:^{
		h([c->_delegate respondsToSelector:@selector(connection:willCacheResponse:)] ? [c->_delegate connection:c willCacheResponse:r] : r);
	}];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	NSURLConnection *c = [self _cfnOf:t];
	@synchronized (self) { [_connections removeObjectForKey:[NSValue valueWithNonretainedObject:t]]; }
	[c _cfnDeliver:^{
		id d = c->_delegate;
		if (e) {
			if ([d respondsToSelector:@selector(connection:didFailWithError:)])
				[d connection:c didFailWithError:connectionError(e, c->_authCancelled)];
		} else if ([d respondsToSelector:@selector(connectionDidFinishLoading:)])
			[d connectionDidFinishLoading:c];
		[c _cfnEnd];
	}];
}
@end

@implementation NSURLConnection
+ (void)_cfnCloseConnections { [connectionSession() _cfnCloseIdle]; }
+ (BOOL)canHandleRequest:(NSURLRequest *)request
{
	return CFNRegisteredClassFor(request) != Nil;
}
+ (NSURLConnection *)connectionWithRequest:(NSURLRequest *)request delegate:(id)delegate
{
	return [[self alloc] initWithRequest:request delegate:delegate];
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate startImmediately:(BOOL)start
{
	if ((self = [super init])) {
		_original = [request copy];
		_current = _original;
		_delegate = delegate;
		_loops = [NSMutableArray array];
		_protocol = CFNRegisteredClassFor(request);
		if (start)
			[self start];
	}
	return self;
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate
{
	return [self initWithRequest:request delegate:delegate startImmediately:YES];
}
- (NSURLRequest *)originalRequest { return _original; }
- (NSURLRequest *)currentRequest { return _current; }

- (void)_cfnSchedule:(CFRunLoopRef)loop mode:(CFStringRef)mode add:(BOOL)add
{
	@synchronized (self) {
		NSArray *pair = @[(__bridge id)loop, (__bridge NSString *)mode];
		if (add)
			[_loops addObject:pair];
		else
			[_loops removeObject:pair];
		if (_source)
			(add ? CFRunLoopAddSource : CFRunLoopRemoveSource)(loop, _source, mode);
	}
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { [self _cfnSchedule:loop.getCFRunLoop mode:(__bridge CFStringRef)mode add:YES]; }
- (void)unscheduleFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { [self _cfnSchedule:loop.getCFRunLoop mode:(__bridge CFStringRef)mode add:NO]; }
- (void)setDelegateQueue:(NSOperationQueue *)queue
{
	@synchronized (self) { _queue = queue; }
}

- (void)_cfnDeliver:(void (^)(void))block
{
	void (^live)(void) = ^{
		if (!self->_over)
			block();
	};
	@synchronized (self) {
		if (_queue) {
			NSOperation *op = [NSBlockOperation blockOperationWithBlock:live];
			if (_last && !_last.isFinished)
				[op addDependency:_last];
			_last = op;
			[_queue addOperation:op];
			return;
		}
		for (NSArray *l in _loops) {
			CFRunLoopRef loop = (__bridge CFRunLoopRef)l[0];
			CFRunLoopPerformBlock(loop, (__bridge CFStringRef)l[1], live);
			CFRunLoopWakeUp(loop);
			break;	/* once: the block is not to run twice */
		}
	}
}
static void nothing(void *info) {}
- (void)start
{
	@synchronized (self) {
		if (_started || _over)
			return;
		_started = YES;
		if (!_queue) {
			if (!_loops.count)
				[_loops addObject:@[(__bridge id)CFRunLoopGetCurrent(), NSDefaultRunLoopMode]];
			CFRunLoopSourceContext context = { .perform = nothing };
			_source = CFRunLoopSourceCreate(NULL, 0, &context);
			for (NSArray *l in _loops)
				CFRunLoopAddSource((__bridge CFRunLoopRef)l[0], _source, (__bridge CFStringRef)l[1]);
		}
	}
	[self _cfnDeliver:^{
		NSURLRequest *q = self->_original;
		/* a protocol class makes the request canonical before the delegate sees it */
		if (self->_protocol && self->_protocol != [_NSURLHTTPProtocol class]) {
			NSMutableURLRequest *m = [[self->_protocol canonicalRequestForRequest:q] mutableCopy];
			[NSURLProtocol setProperty:@YES forKey:CFN_CANONICAL inRequest:m];
			q = m;
		}
		if ([self->_delegate respondsToSelector:@selector(connection:willSendRequest:redirectResponse:)])
			q = [self->_delegate connection:self willSendRequest:q redirectResponse:nil];
		if (!q || self->_over)
			return;
		if ([self->_delegate respondsToSelector:@selector(connectionShouldUseCredentialStorage:)] && ![(id<CFNCredentialQuestion>)self->_delegate connectionShouldUseCredentialStorage:self]) {
			NSMutableURLRequest *m = [q mutableCopy];
			[m _cfnSetProperty:@YES forKey:CFN_NO_CREDENTIAL_STORAGE];
			q = m;
		}
		if (self->_over)
			return;
		self->_current = [q copy];
		NSURLSession *session = connectionSession();
		NSURLSessionDataTask *task = [session dataTaskWithRequest:q];
		self->_task = task;
		@synchronized (router) { router->_connections[[NSValue valueWithNonretainedObject:task]] = self; }
		[task resume];
	}];
}
- (void)_cfnEnd
{
	@synchronized (self) {
		_over = YES;
		_delegate = nil;
		if (_source) {
			CFRunLoopSourceInvalidate(_source);
			CFRelease(_source);
			_source = NULL;
		}
	}
}
- (void)cancel
{
	NSURLSessionTask *task = _task;
	[self _cfnEnd];
	if (task) {
		@synchronized (router) { [router->_connections removeObjectForKey:[NSValue valueWithNonretainedObject:task]]; }
		[task cancel];
	}
}

/* a whole load; an answer that asks for a password nobody has is an error, the data still there */
static void load(NSURLRequest *request, void (^done)(NSURLResponse *, NSData *, NSError *))
{
	[[connectionSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		if (!error && [response respondsToSelector:@selector(statusCode)] && ((NSHTTPURLResponse *)response).statusCode == 401) {
			NSDictionary *info = @{NSURLErrorFailingURLErrorKey: request.URL, NSURLErrorFailingURLStringErrorKey: request.URL.absoluteString,
				NSUnderlyingErrorKey: [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:NSURLErrorUserCancelledAuthentication userInfo:nil]};
			done(nil, data, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUserCancelledAuthentication userInfo:info]);
		} else
			done(response, data, connectionError(error, NO));
	}] resume];
}
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request returningResponse:(NSURLResponse **)response error:(NSError **)error
{
	__block NSURLResponse *r = nil;
	__block NSData *data = nil;
	__block NSError *failed = nil;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	load(request, ^(NSURLResponse *a, NSData *b, NSError *c) {
		r = a;
		data = b;
		failed = c;
		dispatch_semaphore_signal(done);
	});
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	if (response)
		*response = r;
	if (error)
		*error = failed;
	return data;
}
+ (void)sendAsynchronousRequest:(NSURLRequest *)request queue:(NSOperationQueue *)queue completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler
{
	load(request, ^(NSURLResponse *r, NSData *data, NSError *e) {
		[queue addOperationWithBlock:^{ handler(r, data, e); }];
	});
}
@end
