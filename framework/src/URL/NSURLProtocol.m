/*
 * NSURLProtocol: the classes that load URLs.  A program registers its own or names them in a session's configuration; data: and file: URLs are loaded by two of
 * ours.  HTTP is not a class that runs here: _NSURLHTTPProtocol only stands in the lists, and NSURLSession does the exchange itself.  Order and results as
 * recorded from macOS 26.7.2 (framework/test/urltest.m, section "protocol").  BSD-2-Clause.
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>

@interface NSURLProtocol () {
@public
	NSURLRequest *_request;
	NSCachedURLResponse *_cached;
	id<NSURLProtocolClient> _client;
	NSURLSessionTask *_task;
}
@end

static NSMutableArray *registered;	/* the last registered first */

@implementation NSURLProtocol

+ (BOOL)registerClass:(Class)c
{
	if (![c isSubclassOfClass:[NSURLProtocol class]])
		return NO;
	@synchronized ([NSURLProtocol class]) {
		if (!registered)
			registered = [NSMutableArray array];
		[registered removeObject:c];
		[registered insertObject:c atIndex:0];
	}
	return YES;
}
+ (void)unregisterClass:(Class)c
{
	@synchronized ([NSURLProtocol class]) { [registered removeObject:c]; }
}
+ (NSArray *)_cfnRegistered
{
	@synchronized ([NSURLProtocol class]) { return [registered copy] ?: @[]; }
}

- (instancetype)initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client
{
	if ((self = [super init])) {
		_request = [request copy];
		_cached = cached;
		_client = client;
	}
	return self;
}
- (instancetype)initWithTask:(NSURLSessionTask *)task cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client
{
	if ((self = [self initWithRequest:[task currentRequest] cachedResponse:cached client:client]))
		_task = task;
	return self;
}
- (NSURLRequest *)request { return _request; }
- (NSCachedURLResponse *)cachedResponse { return _cached; }
- (id<NSURLProtocolClient>)client { return _client; }
- (NSURLSessionTask *)task { return _task; }

+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return NO; }
+ (BOOL)canInitWithTask:(NSURLSessionTask *)task { return [self canInitWithRequest:[task currentRequest]]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
+ (BOOL)requestIsCacheEquivalent:(NSURLRequest *)a toRequest:(NSURLRequest *)b { return [a isEqual:b]; }
- (void)startLoading {}
- (void)stopLoading {}

+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request { return [request _cfnProperty:key]; }
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request { [request _cfnSetProperty:value forKey:key]; }
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request { [request _cfnSetProperty:nil forKey:key]; }

@end

/* ---- the classes of the system ---- */

@implementation _NSURLHTTPProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request
{
	NSString *s = request.URL.scheme.lowercaseString;
	return [s isEqual:@"http"] || [s isEqual:@"https"];
}
@end
/* kept for the list's sake: no single sign-on extensions */
@implementation _NSURLAppSSOProtocol
@end

static BOOL scheme(NSURLRequest *request, NSString *name)
{
	return [request.URL.scheme.lowercaseString isEqual:name];
}

/* a whole answer at once; nothing of it is kept in a cache */
static void answer(NSURLProtocol *p, NSURL *url, NSString *mime, long long length, NSString *encoding, NSData *data)
{
	NSURLResponse *r = [[NSURLResponse alloc] initWithURL:url MIMEType:mime expectedContentLength:length textEncodingName:encoding];
	[p.client URLProtocol:p didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
	if (data.length)
		[p.client URLProtocol:p didLoadData:data];
	[p.client URLProtocolDidFinishLoading:p];
}

/* a load that failed, with what CFNetwork says about it */
static void failure(NSURLProtocol *p, NSInteger code, NSInteger under, NSString *says)
{
	NSURL *url = p.request.URL;
	NSDictionary *info = @{NSURLErrorFailingURLErrorKey: url, NSURLErrorFailingURLStringErrorKey: url.absoluteString, NSLocalizedDescriptionKey: says,
		NSUnderlyingErrorKey: [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:under userInfo:nil]};
	[p.client URLProtocol:p didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info]];
}

/* FTP is gone from macOS: the scheme is taken, every load fails */
@implementation _NSURLFTPProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return scheme(request, @"ftp"); }
- (void)startLoading { failure(self, NSURLErrorUnknown, -998, @"unknown error"); }
@end

@implementation NSAboutURLProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return scheme(request, @"about"); }
- (void)startLoading { answer(self, self.request.URL, @"text/html", 0, nil, nil); }
@end

/* data:[type][;parameter...][;base64],bytes (RFC 2397) */
@implementation _NSURLDataProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return scheme(request, @"data"); }
static NSData *unescaped(NSString *s)
{
	NSData *in = [s dataUsingEncoding:NSUTF8StringEncoding];
	const uint8_t *p = in.bytes;
	NSMutableData *out = [NSMutableData dataWithCapacity:in.length];
	for (NSUInteger i = 0; i < in.length; i++) {
		uint8_t c = p[i];
		if (c == '%' && i + 2 < in.length && isxdigit(p[i + 1]) && isxdigit(p[i + 2])) {
			char hex[3] = {(char)p[i + 1], (char)p[i + 2], 0};
			c = (uint8_t)strtol(hex, NULL, 16);
			i += 2;
		}
		[out appendBytes:&c length:1];
	}
	return out;
}
static NSString *unescapedText(NSString *s)
{
	return [[[NSString alloc] initWithData:unescaped(s) encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
}
/* padded and nothing but the alphabet, white space aside; nil when it is not */
static NSData *base64(NSData *in)
{
	const uint8_t *p = in.bytes;
	NSMutableData *clean = [NSMutableData data];
	NSUInteger padding = 0;
	for (NSUInteger i = 0; i < in.length; i++) {
		if (isspace(p[i]))
			continue;
		if (p[i] == '=')
			padding++;
		else if (padding || !(isalnum(p[i]) || p[i] == '+' || p[i] == '/'))
			return nil;
		[clean appendBytes:p + i length:1];
	}
	if (clean.length % 4 || padding > 2)
		return nil;
	return [[NSData alloc] initWithBase64EncodedData:clean options:0];
}
- (void)startLoading
{
	NSString *s = self.request.URL.absoluteString;
	s = [s substringFromIndex:[s rangeOfString:@":"].location + 1];
	NSRange comma = [s rangeOfString:@","];
	NSData *data = nil;
	NSString *mime = nil, *encoding = nil;
	if (comma.location != NSNotFound && ![s hasPrefix:@"//"]) {
		NSArray *head = [[s substringToIndex:comma.location] componentsSeparatedByString:@";"];
		mime = unescapedText(head[0]).lowercaseString;
		if ([mime rangeOfString:@"/"].location == NSNotFound)
			mime = @"text/plain";
		for (NSString *part in [head subarrayWithRange:NSMakeRange(1, head.count - 1)]) {
			NSString *p = unescapedText(part);
			if ([p.lowercaseString hasPrefix:@"charset="] && p.length > 8)
				encoding = [p substringFromIndex:8];
		}
		data = unescaped([s substringFromIndex:comma.location + 1]);
		if (head.count > 1 && [unescapedText(head.lastObject).lowercaseString hasPrefix:@"base64"])
			data = base64(data);
	}
	if (!data) {
		[self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:-10 userInfo:nil]];
		return;
	}
	answer(self, self.request.URL, mime, data.length, encoding, data);
}
@end

/* the type the first bytes show */
static NSString *sniffed(NSData *data)
{
	const uint8_t *p = data.bytes;
	NSUInteger n = data.length;
	static const struct { const char *magic; int n; const char *type; } magics[] = {
		{"\x89PNG", 4, "image/png"}, {"\xff\xd8\xff", 3, "image/jpeg"}, {"GIF8", 4, "image/gif"}, {"%PDF", 4, "application/pdf"}, {"PK\x03\x04", 4, "application/zip"},
		{"\x1f\x8b", 2, "application/x-gzip"},
	};
	for (size_t i = 0; i < sizeof magics / sizeof *magics; i++)
		if (n >= (NSUInteger)magics[i].n && !memcmp(p, magics[i].magic, magics[i].n))
			return @(magics[i].type);
	NSUInteger start = 0;
	while (start < n && isspace(p[start]))
		start++;
	static const char *const marks[][2] = {{"<!DOCTYPE html", "text/html"}, {"<html", "text/html"}, {"<head", "text/html"}, {"<?xml", "text/xml"}};
	for (size_t i = 0; i < 4; i++)
		if (n - start >= strlen(marks[i][0]) && !strncasecmp((const char *)p + start, marks[i][0], strlen(marks[i][0])))
			return @(marks[i][1]);
	for (NSUInteger i = 0; i < n && i < 512; i++)
		if (p[i] < 32 && !isspace(p[i]) && p[i] != 27)
			return @"application/octet-stream";
	return @"text/plain";
}

/* the type a file name's extension says, else the one its bytes show */
static NSString *typeOfFile(NSString *path, NSData *data)
{
	static NSDictionary *types;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		types = @{@"txt": @"text/plain", @"text": @"text/plain", @"html": @"text/html", @"htm": @"text/html", @"css": @"text/css", @"js": @"text/javascript", @"md": @"text/markdown",
			@"xml": @"application/xml", @"json": @"application/json", @"pdf": @"application/pdf", @"zip": @"application/zip", @"gz": @"application/x-gzip", @"png": @"image/png",
			@"jpg": @"image/jpeg", @"jpeg": @"image/jpeg", @"gif": @"image/gif", @"tif": @"image/tiff", @"tiff": @"image/tiff", @"svg": @"image/svg+xml", @"webp": @"image/webp",
			@"heic": @"image/heic", @"mp3": @"audio/mpeg", @"m4a": @"audio/x-m4a", @"wav": @"audio/vnd.wave", @"mp4": @"video/mp4", @"mov": @"video/quicktime"};
	});
	NSString *ext = path.pathExtension.lowercaseString, *type = types[ext];
	if (!type && ext.length) {
		/* the system's table, where CoreServices is loaded */
		CFStringRef (*preferred)(CFStringRef, CFStringRef, CFStringRef) = dlsym(RTLD_DEFAULT, "UTTypeCreatePreferredIdentifierForTag");
		CFStringRef (*tag)(CFStringRef, CFStringRef) = dlsym(RTLD_DEFAULT, "UTTypeCopyPreferredTagWithClass");
		if (preferred && tag) {
			CFStringRef uti = preferred(CFSTR("public.filename-extension"), (__bridge CFStringRef)ext, NULL);
			if (uti) {
				type = CFBridgingRelease(tag(uti, CFSTR("public.mime-type")));
				CFRelease(uti);
			}
		}
	}
	return type ?: sniffed(data);
}

/* a file, whole; the method, the headers and the host of the URL say nothing */
@implementation _NSURLFileProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return scheme(request, @"file"); }
- (void)startLoading
{
	NSURL *url = self.request.URL;
	NSString *path = url.path;
	struct stat st;
	int fd = -1, e = 0;
	if (!path.length || stat(path.fileSystemRepresentation, &st))
		e = path.length ? errno : ENOENT;
	else if (S_ISDIR(st.st_mode))
		e = EISDIR;
	else if ((fd = open(path.fileSystemRepresentation, O_RDONLY)) < 0)
		e = errno;
	if (e == EISDIR)
		failure(self, NSURLErrorFileIsDirectory, NSURLErrorFileIsDirectory, @"file is directory");
	else if (e == EACCES || e == EPERM)
		failure(self, NSURLErrorNoPermissionsToReadFile, NSURLErrorNoPermissionsToReadFile, @"You do not have permission to access the requested resource.");
	else if (e)
		failure(self, NSURLErrorFileDoesNotExist, NSURLErrorFileDoesNotExist, @"The requested URL was not found on this server.");
	if (e)
		return;
	NSData *data = [[[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES] readDataToEndOfFile];
	if ([url.host.lowercaseString isEqual:@"localhost"])
		url = [NSURL URLWithString:[url.absoluteString stringByReplacingOccurrencesOfString:url.host withString:@"" options:0 range:NSMakeRange(0, 7 + url.host.length)]] ?: url;
	answer(self, url, typeOfFile(path, data), data.length ?: -1, nil, data);
}
@end

NSArray *CFNDefaultProtocols(void)
{
	return @[[_NSURLAppSSOProtocol class], [_NSURLHTTPProtocol class], [_NSURLDataProtocol class], [_NSURLFTPProtocol class], [_NSURLFileProtocol class],
		[NSAboutURLProtocol class]];
}

Class CFNRegisteredClassFor(NSURLRequest *request)
{
	for (Class c in [[NSURLProtocol _cfnRegistered] arrayByAddingObjectsFromArray:CFNDefaultProtocols()])
		if ([c canInitWithRequest:request])
			return c;
	return Nil;
}

/* ---- one load ---- */

/* the thread the classes are started and stopped on: it runs a run loop, so that a class can wait there */
static CFRunLoopRef loaderRunLoop;
static dispatch_semaphore_t loaderReady;
static void nothing(void *info) {}
static void *loader(void *unused)
{
	pthread_setname_np("com.apple.CFNetwork.CustomProtocols");
	@autoreleasepool {
		/* keeps the run loop running while it has nothing to do */
		CFRunLoopSourceContext context = { .perform = nothing };
		CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &context);
		CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
		loaderRunLoop = CFRunLoopGetCurrent();
		dispatch_semaphore_signal(loaderReady);
		CFRunLoopRun();
	}
	return NULL;
}
static CFRunLoopRef loaderLoop(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		loaderReady = dispatch_semaphore_create(0);
		pthread_t thread;
		pthread_create(&thread, NULL, loader, NULL);
		pthread_detach(thread);
		dispatch_semaphore_wait(loaderReady, DISPATCH_TIME_FOREVER);
	});
	return loaderRunLoop;
}

static void onLoader(void (^block)(void))
{
	CFRunLoopRef loop = loaderLoop();
	CFRunLoopPerformBlock(loop, kCFRunLoopDefaultMode, block);
	CFRunLoopWakeUp(loop);
}

@implementation CFNProtocolLoad

- (instancetype)init
{
	if ((self = [super init])) {
		_data = [NSMutableData data];
		_policy = NSURLCacheStorageNotAllowed;
		_done = dispatch_semaphore_create(0);
	}
	return self;
}
- (void)start:(Class)cls task:(NSURLSessionTask *)task request:(NSURLRequest *)request
{
	onLoader(^{
		self->_protocol = [cls instancesRespondToSelector:@selector(initWithTask:cachedResponse:client:)] && task
			? [[cls alloc] initWithTask:task cachedResponse:nil client:self] : [[cls alloc] initWithRequest:request cachedResponse:nil client:self];
		/* the class is given the request as it made it */
		self->_protocol->_request = [request copy];
		[self->_protocol startLoading];
	});
}
- (void)stop
{
	onLoader(^{
		[self->_protocol stopLoading];
		self->_protocol = nil;
	});
}
- (void)_cfnEnd
{
	@synchronized (self) {
		if (_over)
			return;
		_over = YES;
	}
	dispatch_semaphore_signal(_done);
}

- (void)URLProtocol:(NSURLProtocol *)p wasRedirectedToRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response
{
	if (_over)
		return;
	_redirect = [request copy];
	_response = response;
	[self _cfnEnd];
}
- (void)URLProtocol:(NSURLProtocol *)p cachedResponseIsValid:(NSCachedURLResponse *)cached
{
	if (_over)
		return;
	_response = cached.response;
	[_data setData:cached.data];
}
- (void)URLProtocol:(NSURLProtocol *)p didReceiveResponse:(NSURLResponse *)response cacheStoragePolicy:(NSURLCacheStoragePolicy)policy
{
	if (_over)
		return;
	_response = response;
	_policy = policy;
}
- (void)URLProtocol:(NSURLProtocol *)p didLoadData:(NSData *)data
{
	if (!_over)
		[_data appendData:data];
}
- (void)URLProtocolDidFinishLoading:(NSURLProtocol *)p { [self _cfnEnd]; }
- (void)URLProtocol:(NSURLProtocol *)p didFailWithError:(NSError *)error
{
	if (_over)
		return;
	_error = error ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnknown userInfo:nil];
	[self _cfnEnd];
}
- (void)URLProtocol:(NSURLProtocol *)p didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
	if (_ask)
		_ask(challenge);
	else
		[challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
}
- (void)URLProtocol:(NSURLProtocol *)p didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {}

@end
