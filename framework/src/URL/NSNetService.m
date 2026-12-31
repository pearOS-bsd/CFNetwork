/*
 * NSNetService and NSNetServiceBrowser, which on macOS are classes of CFNetwork: the Objective-C face of CFNetService (dns_sd, mDNSResponder).
 * Ours, BSD-2-Clause.  Behaviour: what macOS 26.7.2 does, compared by framework/test/urltest.m (section netservice).
 */
#import <Foundation/Foundation.h>
#import <CFNetwork/CFNetwork.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

/* the run of the test builds these classes beside the system's */
#if CFN_TEST
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#endif

static NSDictionary *errorInfo(const CFStreamError *e, NSInteger code)
{
	if (!code)
		code = e && e->domain == kCFStreamErrorDomainNetServices ? e->error : -72000;
	return @{ @"NSNetServicesErrorCode": @(code), @"NSNetServicesErrorDomain": @10 };
}

@interface NSNetService () {
@public
	id _client;
	CFNetServiceRef _service;
	CFNetServiceMonitorRef _monitor;
	NSMutableArray *_places;	/* run loop, mode */
	NSData *_txt, *_monitored;
	int _doing;	/* 1 publishing, 2 resolving */
	BOOL _peer;
	NSTimer *_timer;
	NSNetServiceOptions _options;
	CFSocketRef _listener;
}
- (void)_cfnReport:(const CFStreamError *)error;
@end

static void serviceCallback(CFNetServiceRef s, CFStreamError *error, void *info)
{
	[(__bridge NSNetService *)info _cfnReport:error];
}

static void monitorCallback(CFNetServiceMonitorRef m, CFNetServiceRef s, CFNetServiceMonitorType type, CFDataRef data, CFStreamError *error, void *info)
{
	NSNetService *self = (__bridge NSNetService *)info;
	if ((error && error->error) || type != kCFNetServiceMonitorTXT)
		return;
	NSData *now = (__bridge NSData *)data ?: [NSData data];
	if ([self->_monitored isEqualToData:now])
		return;
	BOOL changed = self->_monitored != nil;
	self->_monitored = [now copy];
	/* a resolve that goes on hears of the new record too */
	if (changed && self->_doing == 2) {
		self->_txt = self->_monitored;
		if ([self->_client respondsToSelector:@selector(netServiceDidResolveAddress:)])
			[self->_client netServiceDidResolveAddress:self];
	}
	if ([self->_client respondsToSelector:@selector(netService:didUpdateTXTRecordData:)])
		[self->_client netService:self didUpdateTXTRecordData:(__bridge NSData *)data];
}

@implementation NSNetService

- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name port:(int)port
{
	if ((self = [super init])) {
		_service = CFNetServiceCreate(NULL, (__bridge CFStringRef)(domain ?: @""), (__bridge CFStringRef)(type ?: @""), (__bridge CFStringRef)(name ?: @""), port);
		if (!_service)
			return nil;
		CFNetServiceClientContext context = { 0, (__bridge void *)self, NULL, NULL, NULL };
		CFNetServiceSetClient(_service, serviceCallback, &context);
		_places = [NSMutableArray new];
		[_places addObject:@[ [NSRunLoop currentRunLoop], NSDefaultRunLoopMode ]];
		CFNetServiceScheduleWithRunLoop(_service, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	}
	return self;
}

- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name
{
	return [self initWithDomain:domain type:type name:name port:-1];
}

- (void)dealloc
{
	[self stopMonitoring];
	[_timer invalidate];
	if (_listener) {
		CFSocketInvalidate(_listener);
		CFRelease(_listener);
	}
	if (_service) {
		CFNetServiceSetClient(_service, NULL, NULL);
		if (_doing)
			CFNetServiceCancel(_service);
		CFRelease(_service);
	}
}

- (id<NSNetServiceDelegate>)delegate { return _client; }
- (void)setDelegate:(id<NSNetServiceDelegate>)delegate { _client = delegate; }
- (BOOL)includesPeerToPeer { return _peer; }
- (void)setIncludesPeerToPeer:(BOOL)flag { _peer = flag; }

- (NSString *)name { return (__bridge NSString *)CFNetServiceGetName(_service); }
- (NSString *)type { return (__bridge NSString *)CFNetServiceGetType(_service); }
- (NSString *)domain { return (__bridge NSString *)CFNetServiceGetDomain(_service); }
- (NSString *)hostName { return (__bridge NSString *)CFNetServiceGetTargetHost(_service); }
- (NSArray<NSData *> *)addresses { return (__bridge NSArray *)CFNetServiceGetAddressing(_service) ?: @[]; }
- (NSInteger)port { return CFNetServiceGetPortNumber(_service); }
- (NSString *)description
{
	return [NSString stringWithFormat:@"<NSNetService %p> %@ %@ %@", self, self.domain, self.type, self.name];
}

- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode
{
	[_places addObject:@[ loop, mode ]];
	CFNetServiceScheduleWithRunLoop(_service, [loop getCFRunLoop], (__bridge CFStringRef)mode);
	if (_monitor)
		CFNetServiceMonitorScheduleWithRunLoop(_monitor, [loop getCFRunLoop], (__bridge CFStringRef)mode);
}

- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode
{
	[_places removeObject:@[ loop, mode ]];
	CFNetServiceUnscheduleFromRunLoop(_service, [loop getCFRunLoop], (__bridge CFStringRef)mode);
	if (_monitor)
		CFNetServiceMonitorUnscheduleFromRunLoop(_monitor, [loop getCFRunLoop], (__bridge CFStringRef)mode);
}

- (void)_cfnFailed:(const CFStreamError *)error code:(NSInteger)code
{
	int was = _doing;
	_doing = 0;
	[_timer invalidate];
	_timer = nil;
	if (was == 1 && [_client respondsToSelector:@selector(netService:didNotPublish:)])
		[_client netService:self didNotPublish:errorInfo(error, code)];
	if (was == 2 && [_client respondsToSelector:@selector(netService:didNotResolve:)])
		[_client netService:self didNotResolve:errorInfo(error, code)];
}

- (void)_cfnReport:(const CFStreamError *)error
{
	if (error && error->error) {
		[self _cfnFailed:error code:0];
		return;
	}
	if (_doing == 1 && [_client respondsToSelector:@selector(netServiceDidPublish:)])
		[_client netServiceDidPublish:self];
	if (_doing == 2 && self.addresses.count) {
		_txt = (__bridge NSData *)CFNetServiceGetTXTData(_service);
		[_timer invalidate];
		_timer = nil;
		if ([_client respondsToSelector:@selector(netServiceDidResolveAddress:)])
			[_client netServiceDidResolveAddress:self];
	}
}

static void accepted(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info)
{
	NSNetService *self = (__bridge NSNetService *)info;
	CFReadStreamRef in = NULL;
	CFWriteStreamRef out = NULL;
	CFSocketNativeHandle fd = *(const CFSocketNativeHandle *)data;
	CFStreamCreatePairWithSocket(NULL, fd, &in, &out);
	if (!in || !out || ![self->_client respondsToSelector:@selector(netService:didAcceptConnectionWithInputStream:outputStream:)]) {
		if (in) CFRelease(in);
		if (out) CFRelease(out);
		close(fd);
		return;
	}
	CFReadStreamSetProperty(in, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
	CFWriteStreamSetProperty(out, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
	[self->_client netService:self didAcceptConnectionWithInputStream:CFBridgingRelease(in) outputStream:CFBridgingRelease(out)];
}

/* NSNetServiceListenForConnections: a socket of our own on the service's port (any port for 0), which is then the port that is published */
- (BOOL)_cfnListen
{
	int fd = socket(AF_INET6, SOCK_STREAM, 0), no = 0, yes = 1;
	struct sockaddr_in6 a = { .sin6_len = sizeof(a), .sin6_family = AF_INET6, .sin6_port = htons(self.port > 0 ? self.port : 0) };
	socklen_t length = sizeof(a);
	setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &no, sizeof(no));
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
	if (fd < 0 || bind(fd, (struct sockaddr *)&a, sizeof(a)) || listen(fd, 16) || getsockname(fd, (struct sockaddr *)&a, &length)) {
		if (fd >= 0) close(fd);
		return NO;
	}
	CFSocketContext context = { 0, (__bridge void *)self, NULL, NULL, NULL };
	_listener = CFSocketCreateWithNative(NULL, fd, kCFSocketAcceptCallBack, accepted, &context);
	CFRunLoopSourceRef source = CFSocketCreateRunLoopSource(NULL, _listener, 0);
	for (NSArray *place in _places)
		CFRunLoopAddSource([place[0] getCFRunLoop], source, (__bridge CFStringRef)place[1]);
	CFRelease(source);
	/* the port is part of a CFNetService from its creation: make one again with the port the system gave */
	if (self.port != ntohs(a.sin6_port)) {
		CFNetServiceRef s = CFNetServiceCreate(NULL, CFNetServiceGetDomain(_service), CFNetServiceGetType(_service), CFNetServiceGetName(_service), ntohs(a.sin6_port));
		CFNetServiceClientContext client = { 0, (__bridge void *)self, NULL, NULL, NULL };
		CFNetServiceSetClient(s, serviceCallback, &client);
		for (NSArray *place in _places)
			CFNetServiceScheduleWithRunLoop(s, [place[0] getCFRunLoop], (__bridge CFStringRef)place[1]);
		if (_txt)
			CFNetServiceSetTXTData(s, (__bridge CFDataRef)_txt);
		CFNetServiceSetClient(_service, NULL, NULL);
		CFRelease(_service);
		_service = s;
	}
	return YES;
}

- (void)publish { [self publishWithOptions:0]; }

- (void)publishWithOptions:(NSNetServiceOptions)options
{
	_doing = 1;
	if ((options & NSNetServiceListenForConnections) && !_listener && ![self _cfnListen]) {
		[self _cfnFailed:NULL code:NSNetServicesUnknownError];
		return;
	}
	CFStreamError error = { 0, 0 };
	if (!CFNetServiceRegisterWithOptions(_service, (options & NSNetServiceNoAutoRename) ? kCFNetServiceFlagNoAutoRename : 0, &error))
		[self _cfnFailed:&error code:0];
	else if ([_client respondsToSelector:@selector(netServiceWillPublish:)])
		[_client netServiceWillPublish:self];
}

- (void)resolve { [self resolveWithTimeout:0]; }

- (void)resolveWithTimeout:(NSTimeInterval)timeout
{
	if (_doing) {
		if ([_client respondsToSelector:@selector(netService:didNotResolve:)])
			[_client netService:self didNotResolve:errorInfo(NULL, NSNetServicesActivityInProgress)];
		return;
	}
	if ([_client respondsToSelector:@selector(netServiceWillResolve:)])
		[_client netServiceWillResolve:self];
	_doing = 2;
	CFStreamError error = { 0, 0 };
	if (!CFNetServiceResolveWithTimeout(_service, 0, &error)) {
		[self _cfnFailed:&error code:0];
		return;
	}
	if (timeout > 0) {
		__weak NSNetService *weak = self;
		_timer = [NSTimer timerWithTimeInterval:timeout repeats:NO block:^(NSTimer *t) {
			NSNetService *service = weak;
			if (!service || service->_doing != 2)
				return;
			CFNetServiceCancel(service->_service);
			/* a service that was resolved has stopped; one that was not has failed */
			if (service.addresses.count) {
				service->_doing = 0;
				if ([service->_client respondsToSelector:@selector(netServiceDidStop:)])
					[service->_client netServiceDidStop:service];
			} else
				[service _cfnFailed:NULL code:NSNetServicesTimeoutError];
		}];
		for (NSArray *place in _places)
			[place[0] addTimer:_timer forMode:place[1]];
	}
}

- (void)stop
{
	_doing = 0;
	[_timer invalidate];
	_timer = nil;
	CFNetServiceCancel(_service);
	if (_listener) {
		CFSocketInvalidate(_listener);
		CFRelease(_listener);
		_listener = NULL;
	}
	if ([_client respondsToSelector:@selector(netServiceDidStop:)])
		[_client netServiceDidStop:self];
}

- (NSData *)TXTRecordData { return _monitored ?: (__bridge NSData *)CFNetServiceGetTXTData(_service) ?: _txt ?: [NSData data]; }

- (BOOL)setTXTRecordData:(NSData *)data
{
	_txt = [data copy];
	return CFNetServiceSetTXTData(_service, (__bridge CFDataRef)(_txt ?: [NSData data]));
}

- (void)startMonitoring
{
	if (_monitor)
		return;
	CFNetServiceClientContext context = { 0, (__bridge void *)self, NULL, NULL, NULL };
	_monitor = CFNetServiceMonitorCreate(NULL, _service, monitorCallback, &context);
	if (!_monitor)
		return;
	for (NSArray *place in _places)
		CFNetServiceMonitorScheduleWithRunLoop(_monitor, [place[0] getCFRunLoop], (__bridge CFStringRef)place[1]);
	CFStreamError error;
	CFNetServiceMonitorStart(_monitor, kCFNetServiceMonitorTXT, &error);
}

- (void)stopMonitoring
{
	if (!_monitor)
		return;
	CFNetServiceMonitorStop(_monitor, NULL);
	CFNetServiceMonitorInvalidate(_monitor);
	CFRelease(_monitor);
	_monitor = NULL;
	_monitored = nil;
}

- (BOOL)getInputStream:(out NSInputStream **)input outputStream:(out NSOutputStream **)output
{
	NSString *host = self.hostName;
	if (!host || self.port <= 0)
		return NO;
	CFReadStreamRef in = NULL;
	CFWriteStreamRef out = NULL;
	CFStreamCreatePairWithSocketToHost(NULL, (__bridge CFStringRef)host, (UInt32)self.port, input ? &in : NULL, output ? &out : NULL);
	if (input) *input = CFBridgingRelease(in);
	if (output) *output = CFBridgingRelease(out);
	return (!input || in) && (!output || out);
}

/* a TXT record: strings of "key=value" or "key", each with its length before it */
+ (NSDictionary<NSString *, NSData *> *)dictionaryFromTXTRecordData:(NSData *)data
{
	NSDictionary *d = CFBridgingRelease(CFNetServiceCreateDictionaryWithTXTData(NULL, (__bridge CFDataRef)data));
	return d ?: @{};
}

+ (NSData *)dataFromTXTRecordDictionary:(NSDictionary<NSString *, NSData *> *)dictionary
{
	return CFBridgingRelease(CFNetServiceCreateTXTDataWithDictionary(NULL, (__bridge CFDictionaryRef)dictionary));
}

@end

@interface NSNetServiceBrowser () {
@public
	id _client;
	CFNetServiceBrowserRef _browser;
	NSMutableArray *_places;
	NSMutableArray<NSNetService *> *_found;
	BOOL _peer, _searching;
}
@end

static void browserCallback(CFNetServiceBrowserRef b, CFOptionFlags flags, CFTypeRef object, CFStreamError *error, void *info);

@implementation NSNetServiceBrowser

- (instancetype)init
{
	if ((self = [super init])) {
		_places = [NSMutableArray new];
		[_places addObject:@[ [NSRunLoop currentRunLoop], NSDefaultRunLoopMode ]];
		_found = [NSMutableArray new];
	}
	return self;
}

- (void)dealloc { [self _cfnEnd]; }
- (id<NSNetServiceBrowserDelegate>)delegate { return _client; }
- (void)setDelegate:(id<NSNetServiceBrowserDelegate>)delegate { _client = delegate; }
- (BOOL)includesPeerToPeer { return _peer; }
- (void)setIncludesPeerToPeer:(BOOL)flag { _peer = flag; }

- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode
{
	[_places addObject:@[ loop, mode ]];
	if (_browser)
		CFNetServiceBrowserScheduleWithRunLoop(_browser, [loop getCFRunLoop], (__bridge CFStringRef)mode);
}

- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode
{
	[_places removeObject:@[ loop, mode ]];
	if (_browser)
		CFNetServiceBrowserUnscheduleFromRunLoop(_browser, [loop getCFRunLoop], (__bridge CFStringRef)mode);
}

- (void)_cfnEnd
{
	if (_browser) {
		CFNetServiceBrowserStopSearch(_browser, NULL);
		CFNetServiceBrowserInvalidate(_browser);
		CFRelease(_browser);
		_browser = NULL;
	}
	[_found removeAllObjects];
	_searching = NO;
}

- (void)_cfnSearch:(Boolean (^)(CFNetServiceBrowserRef, CFStreamError *))start
{
	if (_searching) {
		if ([_client respondsToSelector:@selector(netServiceBrowser:didNotSearch:)])
			[_client netServiceBrowser:self didNotSearch:errorInfo(NULL, NSNetServicesActivityInProgress)];
		return;
	}
	[self _cfnEnd];
	if ([_client respondsToSelector:@selector(netServiceBrowserWillSearch:)])
		[_client netServiceBrowserWillSearch:self];
	CFNetServiceClientContext context = { 0, (__bridge void *)self, NULL, NULL, NULL };
	_browser = CFNetServiceBrowserCreate(NULL, browserCallback, &context);
	for (NSArray *place in _places)
		CFNetServiceBrowserScheduleWithRunLoop(_browser, [place[0] getCFRunLoop], (__bridge CFStringRef)place[1]);
	_searching = YES;
	CFStreamError error = { 0, 0 };
	if (!start(_browser, &error)) {
		[self _cfnEnd];
		if ([_client respondsToSelector:@selector(netServiceBrowser:didNotSearch:)])
			[_client netServiceBrowser:self didNotSearch:errorInfo(&error, 0)];
	}
}

- (void)searchForServicesOfType:(NSString *)type inDomain:(NSString *)domain
{
	[self _cfnSearch:^(CFNetServiceBrowserRef b, CFStreamError *e) {
		return CFNetServiceBrowserSearchForServices(b, (__bridge CFStringRef)domain, (__bridge CFStringRef)type, e);
	}];
}

- (void)searchForBrowsableDomains
{
	[self _cfnSearch:^(CFNetServiceBrowserRef b, CFStreamError *e) { return CFNetServiceBrowserSearchForDomains(b, false, e); }];
}

- (void)searchForRegistrationDomains
{
	[self _cfnSearch:^(CFNetServiceBrowserRef b, CFStreamError *e) { return CFNetServiceBrowserSearchForDomains(b, true, e); }];
}

- (void)stop
{
	[self _cfnEnd];
	/* told from the run loop, not from here */
	NSArray *place = _places.firstObject;
	CFRunLoopPerformBlock([place[0] getCFRunLoop], (__bridge CFStringRef)place[1], ^{
		if ([self->_client respondsToSelector:@selector(netServiceBrowserDidStopSearch:)])
			[self->_client netServiceBrowserDidStopSearch:self];
	});
	CFRunLoopWakeUp([place[0] getCFRunLoop]);
}

@end

static void browserCallback(CFNetServiceBrowserRef b, CFOptionFlags flags, CFTypeRef object, CFStreamError *error, void *info)
{
	NSNetServiceBrowser *self = (__bridge NSNetServiceBrowser *)info;
	BOOL more = (flags & kCFNetServiceFlagMoreComing) != 0, gone = (flags & kCFNetServiceFlagRemove) != 0;
	if (error && error->error) {
		NSDictionary *d = errorInfo(error, 0);
		[self _cfnEnd];
		if ([self->_client respondsToSelector:@selector(netServiceBrowser:didNotSearch:)])
			[self->_client netServiceBrowser:self didNotSearch:d];
		return;
	}
	if (!object)
		return;
	if (flags & kCFNetServiceFlagIsDomain) {
		NSString *domain = (__bridge NSString *)object;
		if (gone && [self->_client respondsToSelector:@selector(netServiceBrowser:didRemoveDomain:moreComing:)])
			[self->_client netServiceBrowser:self didRemoveDomain:domain moreComing:more];
		if (!gone && [self->_client respondsToSelector:@selector(netServiceBrowser:didFindDomain:moreComing:)])
			[self->_client netServiceBrowser:self didFindDomain:domain moreComing:more];
		return;
	}
	CFNetServiceRef s = (CFNetServiceRef)object;
	NSString *name = (__bridge NSString *)CFNetServiceGetName(s), *type = (__bridge NSString *)CFNetServiceGetType(s),
		*domain = (__bridge NSString *)CFNetServiceGetDomain(s);
	/* the object handed out when the service appeared is the one handed out when it goes */
	NSNetService *service = nil;
	for (NSNetService *known in self->_found)
		if ([known.name isEqualToString:name] && [known.type isEqualToString:type] && [known.domain isEqualToString:domain])
			service = known;
	if (gone) {
		if (!service)
			return;
		[self->_found removeObjectIdenticalTo:service];
		/* macOS hands out another object than the one it found */
		service = [[NSNetService alloc] initWithDomain:domain type:type name:name];
		if ([self->_client respondsToSelector:@selector(netServiceBrowser:didRemoveService:moreComing:)])
			[self->_client netServiceBrowser:self didRemoveService:service moreComing:more];
		return;
	}
	if (!service) {
		service = [[NSNetService alloc] initWithDomain:domain type:type name:name];
		if (!service)
			return;
		[self->_found addObject:service];
	}
	if ([self->_client respondsToSelector:@selector(netServiceBrowser:didFindService:moreComing:)])
		[self->_client netServiceBrowser:self didFindService:service moreComing:more];
}
