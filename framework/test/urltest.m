/* The URL loading classes, the system's or ours: urltest system|ours PORT SECTION.  Ours are the classes of framework/src/URL built into this program under
 * the names PEAR... (test/run-url.sh), so that both can live in one process.  The output of the two runs must be equal. */
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <netinet/in.h>
#include <sys/stat.h>
#include <unistd.h>

static BOOL ours;
static NSString *base;

static Class C(NSString *name)
{
	Class c = NSClassFromString(ours ? [@"PEAR" stringByAppendingString:[name substringFromIndex:2]] : name);
	if (!c) { printf("no class %s\n", name.UTF8String); exit(1); }
	return c;
}

static void P(NSString *f, ...)
{
	va_list a;
	va_start(a, f);
	NSString *s = [[NSString alloc] initWithFormat:f arguments:a];
	va_end(a);
	printf("%s\n", s.UTF8String);
}

static NSString *dictLine(NSDictionary *d)
{
	NSMutableArray *a = [NSMutableArray array];
	for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)])
		[a addObject:[NSString stringWithFormat:@"%@=%@", k, d[k]]];
	return [a componentsJoinedByString:@" | "];
}

static NSURL *U(NSString *s) { return [NSURL URLWithString:[s hasPrefix:@"/"] ? [base stringByAppendingString:s] : s]; }

static void request(void)
{
	NSURLRequest *r = [C(@"NSURLRequest") requestWithURL:U(@"http://example.com/a?b=1")];
	P(@"url %@", r.URL);
	P(@"method %@ timeout %g policy %lu", r.HTTPMethod, r.timeoutInterval, (unsigned long)r.cachePolicy);
	P(@"cookies %d pipelining %d cellular %d main %@ service %lu", r.HTTPShouldHandleCookies, r.HTTPShouldUsePipelining, r.allowsCellularAccess, r.mainDocumentURL, (unsigned long)r.networkServiceType);
	P(@"headers %@ body %@ stream %@", r.allHTTPHeaderFields, r.HTTPBody, r.HTTPBodyStream);
	NSMutableURLRequest *m = [r mutableCopy];
	P(@"mutable %d equal %d", [m isKindOfClass:C(@"NSMutableURLRequest")], [m isEqual:r]);
	[m setValue:@"1" forHTTPHeaderField:@"X-Test"];
	[m setValue:@"text/plain" forHTTPHeaderField:@"content-type"];
	[m addValue:@"2" forHTTPHeaderField:@"x-test"];
	P(@"headers %@", dictLine(m.allHTTPHeaderFields));
	P(@"get %@ %@", [m valueForHTTPHeaderField:@"x-TEST"], [m valueForHTTPHeaderField:@"Content-Type"]);
	[m setValue:nil forHTTPHeaderField:@"X-TEST"];
	P(@"headers %@", dictLine(m.allHTTPHeaderFields));
	m.HTTPMethod = @"POST";
	m.HTTPBody = [@"abc" dataUsingEncoding:NSUTF8StringEncoding];
	m.timeoutInterval = 5;
	m.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
	P(@"equal %d original %@ headers %@", [m isEqual:r], r.HTTPMethod, r.allHTTPHeaderFields);
	NSURLRequest *c = [m copy];
	P(@"copy %@ %g %lu %lu mutable %d", c.HTTPMethod, c.timeoutInterval, (unsigned long)c.cachePolicy, (unsigned long)c.HTTPBody.length, [c respondsToSelector:@selector(setHTTPMethod:)] && [c isKindOfClass:C(@"NSMutableURLRequest")]);
	NSURLRequest *t = [C(@"NSURLRequest") requestWithURL:U(@"http://example.com/") cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:9];
	P(@"%g %lu", t.timeoutInterval, (unsigned long)t.cachePolicy);
}

static void responseLine(NSURLResponse *r)
{
	P(@"mime %@ length %lld encoding %@ file %@", r.MIMEType, r.expectedContentLength, r.textEncodingName, r.suggestedFilename);
}

static void response(void)
{
	NSArray *cases = @[
		@[@"http://example.com/dir/page", @{@"Content-Type": @"text/html; charset=UTF-8", @"Content-Length": @"12"}],
		@[@"http://example.com/dir/", @{@"content-type": @"TEXT/Plain;charset=\"iso-8859-1\""}],
		@[@"http://example.com/a.tar.gz", @{@"Content-Disposition": @"attachment; filename=\"r e.txt\"", @"Content-Type": @"text/plain"}],
		@[@"http://example.com/x", @{}],
		@[@"http://example.com/name%20x.png", @{@"Content-Type": @"image/png", @"Content-Length": @"abc"}],
		@[@"http://example.com/", @{@"Content-Type": @"application/json"}],
		@[@"http://example.com/d", @{@"Content-Disposition": @"inline; filename=../../etc/passwd"}],
	];
	for (NSArray *k in cases) {
		NSHTTPURLResponse *r = [[C(@"NSHTTPURLResponse") alloc] initWithURL:U(k[0]) statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:k[1]];
		responseLine(r);
		P(@"status %ld headers %@ value %@", (long)r.statusCode, dictLine(r.allHeaderFields), [r valueForHTTPHeaderField:@"CONTENT-TYPE"]);
	}
	NSURLResponse *p = [[C(@"NSURLResponse") alloc] initWithURL:U(@"file:///tmp/a.txt") MIMEType:@"text/plain" expectedContentLength:7 textEncodingName:nil];
	responseLine(p);
	for (int code = 100; code < 520; code++) {
		NSString *s = [C(@"NSHTTPURLResponse") localizedStringForStatusCode:code];
		if (code % 100 < 32 || code == 451) P(@"%d %@", code, s);
	}
}

static void cookieLine(NSHTTPCookie *c)
{
	double e = c.expiresDate.timeIntervalSinceNow;
	P(@"  %@=%@ domain %@ path %@ version %lu secure %d httponly %d session %d expires %@ samesite %@ comment %@ url %@ ports %@", c.name, c.value, c.domain, c.path,
		(unsigned long)c.version, c.secure, c.HTTPOnly, c.sessionOnly, c.expiresDate ? [NSString stringWithFormat:@"%g days", round(e / 8640) / 10] : @"none", c.sameSitePolicy, c.comment, c.commentURL,
		[c.portList componentsJoinedByString:@","]);
}

static NSArray *parse(NSString *header, NSString *url) { return [C(@"NSHTTPCookie") cookiesWithResponseHeaderFields:@{@"Set-Cookie": header} forURL:U(url)]; }

static void cookie(void)
{
	NSArray *headers = @[
		@"a=1", @"a=1; Path=/x/y", @"a=1; Domain=example.com", @"a=1; Domain=.example.com; Secure; HttpOnly", @"a=1; Max-Age=100", @"a=1; Max-Age=0",
		@"a=1; Expires=Wed, 18 May 2033 03:33:20 GMT", @"a=1; Expires=Thu, 01-Jan-1970 00:00:01 GMT", @"a=1; SameSite=Lax", @"a=1; SameSite=Strict", @"a=1; SameSite=None",
		@"a=\"q v\"; Path=/", @"  a = 1 ; path = / ", @"=novalue", @"noequals", @"a=", @"a=1; Domain=other.org", @"a=b=c",
		@"a=1; Expires=Wed, 18 May 2033 03:33:20 GMT, b=2; Path=/", @"a=1, b=2, c=3; Secure", @"a=1; Version=1; Comment=hi; Port=\"80,81\"", @"__Secure-a=1", @"__Host-a=1; Secure; Path=/",
	];
	for (NSString *h in headers) {
		NSArray *a = parse(h, @"http://www.example.com/dir/page");
		P(@"[%@] %lu", h, (unsigned long)a.count);
		for (NSHTTPCookie *c in a) cookieLine(c);
	}
	NSMutableArray *all = [NSMutableArray array];
	[all addObjectsFromArray:parse(@"z=26; Path=/", @"http://www.example.com/")];
	[all addObjectsFromArray:parse(@"y=25; Path=/dir", @"http://www.example.com/")];
	P(@"request %@", dictLine([C(@"NSHTTPCookie") requestHeaderFieldsWithCookies:all]));
	NSHTTPCookie *p = [C(@"NSHTTPCookie") cookieWithProperties:@{NSHTTPCookieName: @"n", NSHTTPCookieValue: @"v", NSHTTPCookieDomain: @"example.com", NSHTTPCookiePath: @"/"}];
	cookieLine(p);
	P(@"properties %@", [[p.properties.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
	P(@"missing %@ %@", [C(@"NSHTTPCookie") cookieWithProperties:@{NSHTTPCookieName: @"n", NSHTTPCookieValue: @"v"}], [C(@"NSHTTPCookie") cookieWithProperties:@{NSHTTPCookieValue: @"v", NSHTTPCookieDomain: @"d", NSHTTPCookiePath: @"/"}]);
}

static void listCookies(NSHTTPCookieStorage *s, NSString *url)
{
	NSArray *a = [s cookiesForURL:U(url)];
	NSMutableArray *n = [NSMutableArray array];
	for (NSHTTPCookie *c in a) [n addObject:[NSString stringWithFormat:@"%@=%@", c.name, c.value]];
	P(@"for %@: %@", url, [n componentsJoinedByString:@" "]);
}

static void storage(void)
{
	NSHTTPCookieStorage *s = [C(@"NSHTTPCookieStorage") sharedHTTPCookieStorage];
	for (NSHTTPCookie *c in s.cookies.copy) [s deleteCookie:c];
	P(@"policy %lu", (unsigned long)s.cookieAcceptPolicy);
	for (NSHTTPCookie *c in parse(@"host=1", @"http://www.example.com/")) [s setCookie:c];
	for (NSHTTPCookie *c in parse(@"dom=2; Domain=example.com", @"http://www.example.com/")) [s setCookie:c];
	for (NSHTTPCookie *c in parse(@"deep=3; Path=/a/b", @"http://www.example.com/")) [s setCookie:c];
	for (NSHTTPCookie *c in parse(@"sec=4; Secure; Max-Age=900", @"http://www.example.com/")) [s setCookie:c];
	for (NSString *u in @[@"http://www.example.com/", @"https://www.example.com/a/b/c", @"http://www.example.com/a/bc", @"http://example.com/", @"http://sub.www.example.com/", @"http://badexample.com/"])
		listCookies(s, u);
	for (NSHTTPCookie *c in parse(@"host=changed", @"http://www.example.com/")) [s setCookie:c];
	listCookies(s, @"http://www.example.com/");
	P(@"count %lu", (unsigned long)s.cookies.count);
	for (NSHTTPCookie *c in parse(@"host=x; Max-Age=0", @"http://www.example.com/")) [s setCookie:c];
	listCookies(s, @"http://www.example.com/");
	[s setCookies:parse(@"m=1; Domain=tracker.net", @"http://tracker.net/") forURL:U(@"http://tracker.net/") mainDocumentURL:U(@"http://www.example.com/")];
	P(@"count %lu", (unsigned long)s.cookies.count);
	[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
}

/* a second process: what the first one stored on disk */
static void stored(void)
{
	NSHTTPCookieStorage *s = [C(@"NSHTTPCookieStorage") sharedHTTPCookieStorage];
	NSArray *a = [s.cookies sortedArrayUsingComparator:^(NSHTTPCookie *x, NSHTTPCookie *y) { return [x.name compare:y.name]; }];
	P(@"loaded %lu", (unsigned long)a.count);
	for (NSHTTPCookie *c in a) cookieLine(c);
}

static void errLine(NSError *e)
{
	if (e) P(@"error %@ %ld url %@", e.domain, (long)e.code, [[e.userInfo[NSURLErrorFailingURLStringErrorKey] description] stringByReplacingOccurrencesOfString:base withString:@"BASE"]);
	else P(@"error none");
}

static void show(NSData *d, NSURLResponse *r, NSError *e)
{
	errLine(e);
	if (r) {
		NSHTTPURLResponse *h = (NSHTTPURLResponse *)r;
		P(@"url %@", [r.URL.absoluteString stringByReplacingOccurrencesOfString:base withString:@"BASE"]);
		responseLine(r);
		if ([r respondsToSelector:@selector(statusCode)]) P(@"status %ld", (long)h.statusCode);
	}
	if (d.length > 2000) P(@"data %lu bytes", (unsigned long)d.length);
	else if (d) P(@"data [%@]", [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]);
	else P(@"data nil");
}

static void fetch(NSURLSession *s, NSURLRequest *rq)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	P(@"== %@ %@", rq.HTTPMethod, [rq.URL.absoluteString stringByReplacingOccurrencesOfString:base withString:@"BASE"]);
	NSURLSessionDataTask *t = [s dataTaskWithRequest:rq completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		show(d, r, e);
		dispatch_semaphore_signal(done);
	}];
	[t resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

static NSMutableURLRequest *M(NSString *url, NSString *method, NSString *body)
{
	NSMutableURLRequest *r = [C(@"NSMutableURLRequest") requestWithURL:U(url)];
	r.HTTPMethod = method;
	if (body) r.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
	return r;
}

static void session(void)
{
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	P(@"config %g %g %lu %d %lu %ld", c.timeoutIntervalForRequest, c.timeoutIntervalForResource, (unsigned long)c.requestCachePolicy, c.HTTPShouldSetCookies, (unsigned long)c.HTTPCookieAcceptPolicy, (long)c.HTTPMaximumConnectionsPerHost);
	c.HTTPAdditionalHeaders = @{@"X-Extra": @"session", @"X-Test": @"session"};
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c];
	for (NSString *p in @[@"/hello", @"/echo", @"/chunked", @"/gzip", @"/deflate", @"/status/404", @"/status/500", @"/status/204", @"/redirect", @"/loop", @"/close", @"/large", @"/nothing"])
		fetch(s, [C(@"NSURLRequest") requestWithURL:U(p)]);
	NSMutableURLRequest *r = M(@"/echo", @"POST", @"a=1&b=2");
	[r setValue:@"request" forHTTPHeaderField:@"X-Test"];
	fetch(s, r);
	r = M(@"/echo", @"PUT", @"put body");
	[r setValue:@"text/x-thing" forHTTPHeaderField:@"Content-Type"];
	fetch(s, r);
	fetch(s, M(@"/hello", @"HEAD", nil));
	fetch(s, M(@"/echo", @"DELETE", nil));
	fetch(s, M(@"/echo", @"POST", nil));
	for (NSString *p in @[@"/r301", @"/r302", @"/r303", @"/r307", @"/r308"])
		fetch(s, M(p, @"POST", @"payload"));
	fetch(s, M(@"/setcookie", @"GET", nil));
	fetch(s, M(@"/echo", @"GET", nil));
	fetch(s, M(@"/setcookie-redirect", @"GET", nil));
	r = M(@"/echo", @"GET", nil);
	r.HTTPShouldHandleCookies = NO;
	fetch(s, r);
	r = M(@"/slow", @"GET", nil);
	r.timeoutInterval = 1;
	fetch(s, r);
	fetch(s, M(@"http://127.0.0.1:1/", @"GET", nil));
	fetch(s, M(@"http://no-such-host.invalid/", @"GET", nil));
	fetch(s, M(@"foo://bar/", @"GET", nil));

	__block BOOL ran = NO;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	NSURLSessionDataTask *t = [s dataTaskWithURL:U(@"/slow") completionHandler:^(NSData *d, NSURLResponse *rs, NSError *e) { show(d, rs, e); ran = YES; dispatch_semaphore_signal(done); }];
	P(@"state %ld id>0 %d original %d", (long)t.state, t.taskIdentifier > 0, t.originalRequest != nil);
	[t resume];
	P(@"state %ld", (long)t.state);
	[NSThread sleepForTimeInterval:0.5];
	[t cancel];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	P(@"state %ld error %ld", (long)t.state, (long)t.error.code);

	dispatch_semaphore_t dl = dispatch_semaphore_create(0);
	[[s downloadTaskWithURL:U(@"/large") completionHandler:^(NSURL *loc, NSURLResponse *rs, NSError *e) {
		errLine(e);
		responseLine(rs);
		P(@"downloaded %lu bytes, file %d prefix %@", (unsigned long)[NSData dataWithContentsOfURL:loc].length, loc.isFileURL, [loc.lastPathComponent substringToIndex:10]);
		dispatch_semaphore_signal(dl);
	}] resume];
	dispatch_semaphore_wait(dl, DISPATCH_TIME_FOREVER);

	[[s uploadTaskWithRequest:M(@"/echo", @"POST", nil) fromData:[@"uploaded" dataUsingEncoding:NSUTF8StringEncoding] completionHandler:^(NSData *d, NSURLResponse *rs, NSError *e) {
		show(d, rs, e);
		dispatch_semaphore_signal(dl);
	}] resume];
	dispatch_semaphore_wait(dl, DISPATCH_TIME_FOREVER);
	[s invalidateAndCancel];
}

@interface Delegate : NSObject <NSURLSessionDataDelegate, NSURLSessionDownloadDelegate>
@property (strong) dispatch_semaphore_t done;
@property (strong) NSMutableData *data;
@property BOOL follow;
@property NSURLSessionResponseDisposition disposition;
@end

@implementation Delegate
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))h
{
	P(@"redirect %ld to %@ %@", (long)r.statusCode, q.HTTPMethod, q.URL.path);
	h(self.follow ? q : nil);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	P(@"response %ld", (long)((NSHTTPURLResponse *)r).statusCode);
	h(self.disposition);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { [self.data appendData:d]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	P(@"complete data %lu state %ld received %lld expected %lld main %d", (unsigned long)self.data.length, (long)t.state, t.countOfBytesReceived, t.countOfBytesExpectedToReceive, NSThread.isMainThread);
	errLine(e);
	dispatch_semaphore_signal(self.done);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)u { P(@"finished %lu bytes", (unsigned long)[NSData dataWithContentsOfURL:u].length); }
- (void)URLSession:(NSURLSession *)s didBecomeInvalidWithError:(NSError *)e { P(@"invalid %ld", (long)e.code); dispatch_semaphore_signal(self.done); }
@end

static void delegate(void)
{
	Delegate *d = [Delegate new];
	d.done = dispatch_semaphore_create(0);
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:d delegateQueue:nil];
	for (int i = 0; i < 4; i++) {
		d.data = [NSMutableData data];
		d.follow = i != 1;
		d.disposition = i == 3 ? NSURLSessionResponseCancel : NSURLSessionResponseAllow;
		[[s dataTaskWithURL:U(i < 2 ? @"/redirect" : @"/large")] resume];
		dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	}
	d.data = [NSMutableData data];
	[[s downloadTaskWithURL:U(@"/large")] resume];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	[s finishTasksAndInvalidate];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
}

static void cache(void)
{
	NSURLCache *k = [C(@"NSURLCache") sharedURLCache];
	[k removeAllCachedResponses];
	[NSThread sleepForTimeInterval:1];
	P(@"capacity %lu %lu", (unsigned long)k.memoryCapacity, (unsigned long)k.diskCapacity);
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") defaultSessionConfiguration];
	P(@"shared %d", c.URLCache == k);
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c];
	for (NSString *p in @[@"/cache", @"/cache", @"/nostore", @"/nostore"]) {
		fetch(s, [C(@"NSURLRequest") requestWithURL:U(p)]);
		[NSThread sleepForTimeInterval:0.3];
	}
	NSURLRequest *rq = [C(@"NSURLRequest") requestWithURL:U(@"/cache")];
	NSCachedURLResponse *cr = [k cachedResponseForRequest:rq];
	P(@"stored %d %@ policy %lu status %ld", cr != nil, [[NSString alloc] initWithData:cr.data encoding:4], (unsigned long)cr.storagePolicy, (long)((NSHTTPURLResponse *)cr.response).statusCode);
	P(@"nostore %d", [k cachedResponseForRequest:[C(@"NSURLRequest") requestWithURL:U(@"/nostore")]] != nil);
	fetch(s, [C(@"NSURLRequest") requestWithURL:U(@"/cache") cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10]);
	[NSThread sleepForTimeInterval:0.3];
	fetch(s, [C(@"NSURLRequest") requestWithURL:U(@"/cache") cachePolicy:NSURLRequestReturnCacheDataDontLoad timeoutInterval:10]);
	fetch(s, [C(@"NSURLRequest") requestWithURL:U(@"/hello?never") cachePolicy:NSURLRequestReturnCacheDataDontLoad timeoutInterval:10]);
	/* for the second process */
	NSURL *u = [NSURL URLWithString:@"http://disk.example.com/small"];
	NSHTTPURLResponse *h = [[C(@"NSHTTPURLResponse") alloc] initWithURL:u statusCode:201 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type": @"text/plain; charset=utf-8", @"Cache-Control": @"max-age=3600"}];
	[k storeCachedResponse:[[C(@"NSCachedURLResponse") alloc] initWithResponse:h data:[@"small on disk" dataUsingEncoding:4]] forRequest:[C(@"NSURLRequest") requestWithURL:u]];
	NSURL *u2 = [NSURL URLWithString:@"http://disk.example.com/big"];
	h = [[C(@"NSHTTPURLResponse") alloc] initWithURL:u2 statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Cache-Control": @"max-age=3600"}];
	[k storeCachedResponse:[[C(@"NSCachedURLResponse") alloc] initWithResponse:h data:[NSMutableData dataWithLength:100000]] forRequest:[C(@"NSURLRequest") requestWithURL:u2]];
	[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:8]];
}

static void cached(void)
{
	NSURLCache *k = [C(@"NSURLCache") sharedURLCache];
	for (NSString *p in @[@"http://disk.example.com/small", @"http://disk.example.com/big", @"http://disk.example.com/none"]) {
		NSCachedURLResponse *cr = [k cachedResponseForRequest:[C(@"NSURLRequest") requestWithURL:U(p)]];
		P(@"%@: %d bytes %lu status %ld", p, cr != nil, (unsigned long)cr.data.length, (long)((NSHTTPURLResponse *)cr.response).statusCode);
		if (cr) {
			responseLine(cr.response);
			P(@"headers %@", dictLine(((NSHTTPURLResponse *)cr.response).allHeaderFields));
		}
	}
	P(@"disk used %d", k.currentDiskUsage > 0);
}

/* ---- TLS and proxies */
static int certPorts[2], h2Port;
static int tlsPort, proxyPort, socksPort;

static NSString *portless(NSString *s)
{
	s = [s stringByReplacingOccurrencesOfString:base withString:@"BASE"];
	int ports[] = { tlsPort, proxyPort, socksPort, [[base componentsSeparatedByString:@":"].lastObject intValue], certPorts[0], certPorts[1], h2Port };
	NSString *names[] = { @"TLSPORT", @"PROXYPORT", @"SOCKSPORT", @"PORT", @"CERTPORT", @"MUSTPORT", @"H2PORT" };
	for (int i = 0; i < 7; i++)
		if (ports[i]) s = [s stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"%d", ports[i]] withString:names[i]];
	return s;
}

static void errDetail(NSError *e)
{
	if (!e) { P(@"error none"); return; }
	P(@"error %@ %ld", e.domain, (long)e.code);
	/* _NSURLErrorNWPathKey is Network.framework's description of the path: not ours */
	NSMutableArray *keys = [[e.userInfo.allKeys sortedArrayUsingSelector:@selector(compare:)] mutableCopy];
	[keys removeObject:@"_NSURLErrorNWPathKey"];
	P(@"  keys %@", [keys componentsJoinedByString:@" "]);
	P(@"  says %@ / %@", e.localizedDescription, e.localizedRecoverySuggestion);
	P(@"  url %@", portless([e.userInfo[NSURLErrorFailingURLStringErrorKey] description] ?: @"-"));
	/* macOS 26.7.2 gives -9813 for some untrusted certificates and -9807 for others, with the same SecTrust answers */
	int code = [e.userInfo[@"_kCFStreamErrorCodeKey"] intValue];
	P(@"  stream %@ %d trust %d", e.userInfo[@"_kCFStreamErrorDomainKey"], code == -9813 ? -9807 : code, e.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] != nil);
	NSError *u = e.userInfo[NSUnderlyingErrorKey];
	if (u) P(@"  under %@ %ld", u.domain, (long)u.code);
}

@interface Challenged : NSObject <NSURLSessionDataDelegate>
@property (strong) dispatch_semaphore_t done;
@property int disposition;	/* of the challenge; -1 = use the server's trust */
@end

@implementation Challenged
- (void)answer:(NSURLAuthenticationChallenge *)ch from:(NSString *)who with:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	NSURLProtectionSpace *p = ch.protectionSpace;
	P(@"%@ challenge %@ host %@ port %@ protocol %@ realm %@ proxy %d %@ secure %d", who, p.authenticationMethod, p.host, portless([NSString stringWithFormat:@"%ld", (long)p.port]),
		p.protocol, p.realm, p.isProxy, p.proxyType, p.receivesCredentialSecurely);
	P(@"  failures %ld proposed %d response %d error %d sender %d trust %d names %lu", (long)ch.previousFailureCount, ch.proposedCredential != nil, ch.failureResponse != nil, ch.error != nil,
		ch.sender != nil, p.serverTrust != NULL, (unsigned long)p.distinguishedNames.count);
	if (self.disposition >= 0) { h(self.disposition, nil); return; }
	NSURLCredential *c = [C(@"NSURLCredential") credentialForTrust:p.serverTrust];
	P(@"  credential %d user %@ persistence %lu password %d identity %d", c != nil, c.user, (unsigned long)c.persistence, c.hasPassword, c.identity != NULL);
	h(NSURLSessionAuthChallengeUseCredential, c);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	errDetail(e);
	if (t.response) P(@"status %ld", (long)((NSHTTPURLResponse *)t.response).statusCode);
	dispatch_semaphore_signal(self.done);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { P(@"data [%@]", portless([[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding])); }
@end

@interface SessionChallenged : Challenged
@end
@implementation SessionChallenged
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	[self answer:c from:@"session" with:h];
}
@end

@interface TaskChallenged : Challenged
@end
@implementation TaskChallenged
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	[self answer:c from:@"task" with:h];
}
@end

@interface BothChallenged : SessionChallenged
@end
@implementation BothChallenged
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	[self answer:c from:@"task" with:h];
}
@end

static void challenged(Class who, int disposition, NSDictionary *proxies, NSString *url)
{
	Challenged *d = [who new];
	d.done = dispatch_semaphore_create(0);
	d.disposition = disposition;
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	if (proxies) c.connectionProxyDictionary = proxies;
	c.timeoutIntervalForRequest = 20;
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
	P(@"== %@ %d %@", NSStringFromClass(who), disposition, portless(url));
	[[s dataTaskWithURL:U(url)] resume];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	[s finishTasksAndInvalidate];
}

static void plain(NSDictionary *proxies, NSString *url)
{
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	if (proxies) c.connectionProxyDictionary = proxies;
	c.timeoutIntervalForRequest = 20;
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	P(@"== %@", portless(url));
	[[s dataTaskWithURL:U(url) completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		errDetail(e);
		if (r) P(@"status %ld", (long)((NSHTTPURLResponse *)r).statusCode);
		if (d) P(@"data [%@]", portless(d.length > 300 ? [NSString stringWithFormat:@"%d or more bytes", 300] : [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]));
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	[s finishTasksAndInvalidate];
}

static void tls(void)
{
	NSString *local = [NSString stringWithFormat:@"https://127.0.0.1:%d/hello", tlsPort];
	plain(nil, local);
	challenged([SessionChallenged class], -1, nil, local);
	challenged([SessionChallenged class], NSURLSessionAuthChallengePerformDefaultHandling, nil, local);
	challenged([SessionChallenged class], NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil, local);
	challenged([SessionChallenged class], NSURLSessionAuthChallengeRejectProtectionSpace, nil, local);
	challenged([TaskChallenged class], -1, nil, local);
	challenged([BothChallenged class], -1, nil, local);
	challenged([BothChallenged class], NSURLSessionAuthChallengePerformDefaultHandling, nil, local);
}

/* a server of TLS 1.3 only (openssl s_server -www, started by run-url.sh), and the limits a configuration puts on the versions */
static void tls13(void)
{
	int port = atoi(getenv("TLS13PORT") ?: "0");
	NSString *modern = [NSString stringWithFormat:@"https://127.0.0.1:%d/", port];
	NSString *old = [NSString stringWithFormat:@"https://127.0.0.1:%d/hello", tlsPort];
	int cases[][3] = { {0, 0, 1}, {0, 0, 1}, {0, tls_protocol_version_TLSv12, 1}, {tls_protocol_version_TLSv13, 0, 1}, {0, 0, 0}, {tls_protocol_version_TLSv13, 0, 0}, {0, tls_protocol_version_TLSv12, 0} };
	Challenged *d = [SessionChallenged new];
	d.disposition = -1;
	for (int i = 0; i < 7; i++) {
		NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
		if (i == 0) P(@"usual versions %d %d", (int)c.TLSMinimumSupportedProtocolVersion, (int)c.TLSMaximumSupportedProtocolVersion);
		if (cases[i][0]) c.TLSMinimumSupportedProtocolVersion = cases[i][0];
		if (cases[i][1]) c.TLSMaximumSupportedProtocolVersion = cases[i][1];
		c.timeoutIntervalForRequest = 20;
		NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		P(@"== %@ server, versions %d %d", cases[i][2] ? @"a TLS 1.3" : @"the old", cases[i][0], cases[i][1]);
		/* the challenge goes to the session's delegate, the end to the handler */
		[[s dataTaskWithURL:U(cases[i][2] ? modern : old) completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
			if (e) P(@"error %@ %ld stream %@", e.domain, (long)e.code, e.userInfo[@"_kCFStreamErrorCodeKey"] ? @"given" : @"-");
			else P(@"status %ld, TLS 1.3 %d", (long)((NSHTTPURLResponse *)r).statusCode, [[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] containsString:@"TLSv1.3"]);
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
		[s finishTasksAndInvalidate];
	}
}

/* real servers: needs the network, and badssl.com does not always answer, so not in the default run */
static void public(void)
{
	for (NSString *h in @[@"https://www.apple.com/robots.txt", @"https://expired.badssl.com/", @"https://wrong.host.badssl.com/", @"https://self-signed.badssl.com/", @"https://untrusted-root.badssl.com/"])
		plain(nil, h);
	challenged([SessionChallenged class], NSURLSessionAuthChallengePerformDefaultHandling, nil, @"https://www.apple.com/robots.txt");
}

static void proxy(void)
{
	NSDictionary *http = @{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort)};
	NSDictionary *https = @{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(proxyPort)};
	NSDictionary *socks = @{@"SOCKSEnable": @1, @"SOCKSProxy": @"127.0.0.1", @"SOCKSPort": @(socksPort)};
	NSDictionary *pac = @{@"ProxyAutoConfigEnable": @1, @"ProxyAutoConfigURLString": [base stringByAppendingString:@"/proxy.pac"]};
	plain(http, @"http://proxied.example/a%20b?c=1");
	plain(http, @"http://proxied.example:8099/x");
	plain(@{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort), @"ExceptionsList": @[@"*.example"]}, @"http://no-such-host.invalid.example/");
	plain(@{@"HTTPEnable": @0, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort)}, @"http://no-such-host.invalid/");
	plain(@{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @1}, @"http://proxied.example/");
	plain(@{}, @"/hello");
	challenged([SessionChallenged class], -1, https, @"https://proxied.example/hello");
	plain(nil, @"/lastconnect");
	plain(https, @"https://proxied.example/hello");
	plain(https, @"https://refused.example/");
	plain(@{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @1}, @"https://proxied.example/");
	plain(socks, @"http://proxied.example/hello");
	plain(nil, @"/socks");
	challenged([SessionChallenged class], -1, socks, @"https://proxied.example/hello");
	plain(nil, @"/socks");
	plain(pac, @"http://proxied.example/pac");
	plain(pac, @"http://direct.example.invalid/");
}

/* ---- passwords */
@interface Asked : NSObject <NSURLSessionDataDelegate>
@property (strong) dispatch_semaphore_t done;
@property (strong) NSArray *answers;	/* per challenge: "user:password:persistence", "nil", "default", "cancel", "reject" */
@property NSUInteger next;
@property BOOL serverTrust;
@end
@implementation Asked
- (void)answer:(NSURLAuthenticationChallenge *)ch from:(NSString *)who with:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	NSURLProtectionSpace *p = ch.protectionSpace;
	if ([p.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) { h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:p.serverTrust]); return; }
	P(@"%@ challenge %@ host %@ port %@ protocol %@ realm %@ proxy %d %@ secure %d", who, p.authenticationMethod, p.host, portless([NSString stringWithFormat:@"%ld", (long)p.port]),
		p.protocol, p.realm, p.isProxy, p.proxyType, p.receivesCredentialSecurely);
	P(@"  failures %ld proposed %@ %d response %ld error %d sender %d", (long)ch.previousFailureCount, ch.proposedCredential.user, ch.proposedCredential.hasPassword,
		(long)((NSHTTPURLResponse *)ch.failureResponse).statusCode, ch.error != nil, ch.sender != nil);
	NSString *a = self.next < self.answers.count ? self.answers[self.next++] : @"default";
	if ([a isEqual:@"default"]) h(NSURLSessionAuthChallengePerformDefaultHandling, nil);
	else if ([a isEqual:@"cancel"]) h(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
	else if ([a isEqual:@"reject"]) h(NSURLSessionAuthChallengeRejectProtectionSpace, nil);
	else if ([a isEqual:@"nil"]) h(NSURLSessionAuthChallengeUseCredential, nil);
	else if ([a isEqual:@"proposed"]) h(NSURLSessionAuthChallengeUseCredential, ch.proposedCredential);
	else {
		NSArray *k = [a componentsSeparatedByString:@":"];
		h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialWithUser:k[0] password:k[1] persistence:[k[2] intValue]]);
	}
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	[self answer:c from:@"task" with:h];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	P(@"response %ld", (long)((NSHTTPURLResponse *)r).statusCode);
	h(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { P(@"data [%@]", portless([[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding])); }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	errDetail(e);
	dispatch_semaphore_signal(self.done);
}
@end

@interface AskedSession : Asked
@end
@implementation AskedSession
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	[self answer:c from:@"session" with:h];
}
@end

@interface SessionOnly : NSObject <NSURLSessionDataDelegate>
@property (strong) dispatch_semaphore_t done;
@property (strong) NSArray *answers;
@end
@implementation SessionOnly
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	P(@"session challenge %@", c.protectionSpace.authenticationMethod);
	h(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	errDetail(e);
	P(@"status %ld", (long)((NSHTTPURLResponse *)t.response).statusCode);
	dispatch_semaphore_signal(self.done);
}
@end

static void authlog(void)
{
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[[s dataTaskWithURL:U(@"/authlog") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		P(@"server saw [%@]", portless([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]));
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

static void stored_(NSURLCredentialStorage *st)
{
	NSDictionary *all = st.allCredentials;
	NSMutableArray *a = [NSMutableArray array];
	for (NSURLProtectionSpace *p in all)
		for (NSString *u in all[p])
			[a addObject:[NSString stringWithFormat:@"%@/%@/%@=%lu default %d", p.realm, p.authenticationMethod, u, (unsigned long)((NSURLCredential *)all[p][u]).persistence, [[st defaultCredentialForProtectionSpace:p].user isEqual:u]]];
	P(@"storage %@", [[a sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" ; "]);
}

static NSURLSession *asking(Asked *d, NSURLSessionConfiguration *c, NSArray *answers)
{
	d.done = dispatch_semaphore_create(0);
	d.answers = answers;
	c.timeoutIntervalForRequest = 20;
	return [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
}

static void get(NSURLSession *s, Asked *d, NSString *url)
{
	d.next = 0;
	P(@"== %@ %@", portless(url), [d.answers componentsJoinedByString:@" "]);
	[[s dataTaskWithURL:U(url)] resume];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	authlog();
}

static void once(Class who, NSDictionary *proxies, NSArray *answers, NSString *url)
{
	Asked *d = [who new];
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	if (proxies) c.connectionProxyDictionary = proxies;
	NSURLSession *s = asking(d, c, answers);
	get(s, d, url);
	stored_(c.URLCredentialStorage);
	[s finishTasksAndInvalidate];
}

static void auth(void)
{
	NSURLSessionConfiguration *e = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	P(@"ephemeral storage %d shared %d", e.URLCredentialStorage != nil, e.URLCredentialStorage == [C(@"NSURLCredentialStorage") sharedCredentialStorage]);
	for (NSString *type in @[NSURLProtectionSpaceHTTPProxy, NSURLProtectionSpaceHTTPSProxy, NSURLProtectionSpaceSOCKSProxy]) {
		NSURLProtectionSpace *p = [[C(@"NSURLProtectionSpace") alloc] initWithProxyHost:@"px" port:8 type:type realm:@"r" authenticationMethod:nil];
		P(@"proxy space protocol %@ type %@ proxy %d method %@ secure %d", p.protocol, p.proxyType, p.isProxy, p.authenticationMethod, p.receivesCredentialSecurely);
	}
	plain(nil, @"/basic");
	authlog();
	once([Asked class], nil, @[@"alice:secret:0"], @"/basic");
	once([Asked class], nil, @[@"alice:secret:1"], @"/basic");
	once([Asked class], nil, @[@"alice:no:1", @"alice:secret:1"], @"/basic");
	once([Asked class], nil, @[@"alice:no:1", @"alice:no:1", @"alice:no:1"], @"/basic");
	once([Asked class], nil, @[@"default"], @"/basic");
	once([Asked class], nil, @[@"cancel"], @"/basic");
	once([Asked class], nil, @[@"reject"], @"/basic");
	once([Asked class], nil, @[@"nil"], @"/basic");
	once([AskedSession class], nil, @[@"alice:secret:0"], @"/basic");
	once([Asked class], nil, @[@"alice:secret:1"], @"/digest");
	once([Asked class], nil, @[@"alice:secret:1"], @"/both");
	once([Asked class], nil, @[@"reject", @"alice:secret:1"], @"/both");
	once([Asked class], nil, @[@"alice:secret:1"], @"/unknown");
	once([Asked class], nil, @[], [base stringByReplacingOccurrencesOfString:@"//" withString:@"//alice:secret@"].length ? [[base stringByReplacingOccurrencesOfString:@"//" withString:@"//alice:secret@"] stringByAppendingString:@"/basic"] : @"");
	once([Asked class], nil, @[@"default"], [[base stringByReplacingOccurrencesOfString:@"//" withString:@"//alice:wrong@"] stringByAppendingString:@"/basic"]);

	/* what a session remembers */
	Asked *d = [Asked new];
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	NSURLSession *s = asking(d, c, @[@"alice:secret:1"]);
	get(s, d, @"/basic");
	get(s, d, @"/basic2");
	get(s, d, @"/basic");
	get(s, d, @"/other");
	stored_(c.URLCredentialStorage);
	[s finishTasksAndInvalidate];

	/* where and how long */
	for (NSString *first in @[@"alice:secret:0", @"alice:secret:1"]) {
		d = [Asked new];
		s = asking(d, [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration], @[first]);
		for (NSString *p in @[@"/dir/basic", @"/dir/basic", @"/dir/sub/basic", @"/basic", @"/elsewhere/basic", @"/digest", @"/digest"])
			get(s, d, p);
		[s finishTasksAndInvalidate];
	}
	/* a delegate that has only the session's method */
	SessionOnly *o = [SessionOnly new];
	s = asking((Asked *)o, [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration], @[]);
	P(@"== session only");
	[[s dataTaskWithURL:U(@"/basic")] resume];
	dispatch_semaphore_wait(o.done, DISPATCH_TIME_FOREVER);
	authlog();
	[s finishTasksAndInvalidate];

	/* a default credential set before the request */
	d = [Asked new];
	c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	int port = [[base componentsSeparatedByString:@":"].lastObject intValue];
	NSURLProtectionSpace *space = [[C(@"NSURLProtectionSpace") alloc] initWithHost:@"127.0.0.1" port:port protocol:@"http" realm:@"basic realm" authenticationMethod:NSURLAuthenticationMethodDefault];
	[c.URLCredentialStorage setDefaultCredential:[C(@"NSURLCredential") credentialWithUser:@"alice" password:@"secret" persistence:1] forProtectionSpace:space];
	s = asking(d, c, @[@"proposed"]);
	get(s, d, @"/basic");
	plain(nil, @"/basic");
	stored_(c.URLCredentialStorage);
	[c.URLCredentialStorage removeCredential:[c.URLCredentialStorage defaultCredentialForProtectionSpace:space] forProtectionSpace:space];
	stored_(c.URLCredentialStorage);
	[s finishTasksAndInvalidate];

	/* a body is sent again */
	d = [Asked new];
	s = asking(d, [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration], @[@"alice:secret:0"]);
	P(@"== POST");
	[[s dataTaskWithRequest:M(@"/basic", @"POST", @"the body")] resume];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	authlog();
	[s finishTasksAndInvalidate];

	/* proxies that want a password */
	NSDictionary *http = @{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort)};
	NSDictionary *https = @{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(proxyPort)};
	plain(http, @"http://auth.proxied.example/x");
	authlog();
	once([Asked class], http, @[@"alice:secret:1"], @"http://auth.proxied.example/x");
	once([Asked class], http, @[@"cancel"], @"http://auth.proxied.example/x");
	once([Asked class], https, @[@"alice:secret:1"], @"https://auth.proxied.example/hello");
	once([Asked class], https, @[@"default"], @"https://auth.proxied.example/hello");
	plain(https, @"https://auth.proxied.example/hello");
	authlog();
}

/* ---- client certificates */
@interface Certified : Asked
@end
@implementation Certified
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	NSURLProtectionSpace *p = c.protectionSpace;
	if ([p.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) { h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:p.serverTrust]); return; }
	P(@"session challenge %@ host %@ protocol %@ realm %@ proxy %d secure %d failures %ld proposed %d response %d error %d names %lu", p.authenticationMethod, p.host, p.protocol, p.realm,
		p.isProxy, p.receivesCredentialSecurely, (long)c.previousFailureCount, c.proposedCredential != nil, c.failureResponse != nil, c.error != nil, (unsigned long)p.distinguishedNames.count);
	NSString *a = self.next < self.answers.count ? self.answers[self.next++] : @"default";
	if ([a isEqual:@"default"]) h(NSURLSessionAuthChallengePerformDefaultHandling, nil);
	else if ([a isEqual:@"cancel"]) h(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
	else if ([a isEqual:@"reject"]) h(NSURLSessionAuthChallengeRejectProtectionSpace, nil);
	else if ([a isEqual:@"nil"]) h(NSURLSessionAuthChallengeUseCredential, nil);
	else {
		NSData *p12 = [NSData dataWithContentsOfFile:@"client.p12"];
		CFArrayRef items = NULL;
		OSStatus st = SecPKCS12Import((__bridge CFDataRef)p12, (__bridge CFDictionaryRef)@{(__bridge id)kSecImportExportPassphrase: @"pw", @"memory": @YES}, &items);
		NSDictionary *one = [(__bridge_transfer NSArray *)items firstObject];
		SecIdentityRef identity = (__bridge SecIdentityRef)one[(__bridge id)kSecImportItemIdentity];
		if (st || !identity) P(@"no identity %d", (int)st);
		NSURLCredential *cred = [C(@"NSURLCredential") credentialWithIdentity:identity certificates:nil persistence:NSURLCredentialPersistenceForSession];
		P(@"credential identity %d user %@ persistence %lu certificates %lu", cred.identity != NULL, cred.user, (unsigned long)cred.persistence, (unsigned long)cred.certificates.count);
		h(NSURLSessionAuthChallengeUseCredential, cred);
	}
}
@end

static void cert(void)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[[[C(@"NSURLSession") sharedSession] dataTaskWithURL:U(@"/certports") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		sscanf([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String, "%d %d", &certPorts[0], &certPorts[1]);
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	for (int i = 0; i < 2; i++)
		for (NSString *answer in @[@"identity", @"default", @"cancel", @"reject", @"nil"]) {
			Certified *d = [Certified new];
			NSURLSession *s = asking(d, [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration], @[answer]);
			P(@"== %s %@", i ? "required" : "optional", answer);
			for (int n = 0; n < 2; n++) {
				d.next = 0;
				[[s dataTaskWithURL:U(([NSString stringWithFormat:@"https://127.0.0.1:%d/whoami", certPorts[i]]))] resume];
				dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
			}
			[s finishTasksAndInvalidate];
		}
}

/* ---- HTTP/2 */
/* Asked, trusting the test server */
@interface Certified2 : Asked
@end
@implementation Certified2
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:c.protectionSpace.serverTrust]);
}
@end
@interface Metered : NSObject <NSURLSessionDataDelegate>
@property (strong) dispatch_semaphore_t done;
@end
@implementation Metered
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:c.protectionSpace.serverTrust]);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	NSHTTPURLResponse *x = (NSHTTPURLResponse *)r;
	if (x.statusCode == 401) P(@"401 delivered");
	NSDictionary *f = x.allHeaderFields;
	NSMutableArray *a = [NSMutableArray array];
	for (NSString *k in [f.allKeys sortedArrayUsingSelector:@selector(compare:)])
		[a addObject:[NSString stringWithFormat:@"%@=%@", k, f[k]]];
	P(@"response %ld [%@] length %lld", (long)x.statusCode, portless([a componentsJoinedByString:@"; "]), x.expectedContentLength);
	P(@"url %@ x-upper %@ X-TWICE %@", portless(x.URL.absoluteString), [x valueForHTTPHeaderField:@"X-Upper"], [x valueForHTTPHeaderField:@"X-TWICE"]);
	h(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d
{
	if (d.length <= 2000 && t.countOfBytesReceived <= 2000)	/* a long body comes in as many pieces as the network makes */
		P(@"data [%@]", portless([[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]));
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	if (e) errDetail(e);
	P(@"done received %lld sent %lld", t.countOfBytesReceived, t.countOfBytesSent);
	dispatch_semaphore_signal(self.done);
}
@end

static void two(void)
{
	__block int port = 0;
	dispatch_semaphore_t got = dispatch_semaphore_create(0);
	[[[C(@"NSURLSession") sharedSession] dataTaskWithURL:U(@"/h2port") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		port = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].intValue;
		dispatch_semaphore_signal(got);
	}] resume];
	dispatch_semaphore_wait(got, DISPATCH_TIME_FOREVER);
	if (!port) { P(@"no HTTP/2 server"); return; }
	h2Port = port;
	Metered *d = [Metered new];
	d.done = dispatch_semaphore_create(0);
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	c.timeoutIntervalForRequest = 20;
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
	NSString *root = [NSString stringWithFormat:@"https://127.0.0.1:%d", port];
	void (^go)(NSURLRequest *) = ^(NSURLRequest *q) {
		P(@"== %@ %@", q.HTTPMethod, portless(q.URL.absoluteString));
		[[s dataTaskWithRequest:q] resume];
		dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	};
	NSMutableURLRequest *(^make)(NSString *, NSString *, NSData *) = ^(NSString *path, NSString *method, NSData *body) {
		NSMutableURLRequest *q = [C(@"NSMutableURLRequest") requestWithURL:[NSURL URLWithString:[root stringByAppendingString:path]]];
		q.HTTPMethod = method;
		q.HTTPBody = body;
		[q setValue:@"agent" forHTTPHeaderField:@"User-Agent"];
		[q setValue:@"en" forHTTPHeaderField:@"Accept-Language"];
		return q;
	};
	for (NSString *path in @[@"/conn", @"/conn", @"/hello", @"/redirect", @"/nothing", @"/big", @"/conn"])
		go(make(path, @"GET", nil));
	NSMutableURLRequest *q = make(@"/headers", @"GET", nil);
	[q setValue:@"Mixed Case" forHTTPHeaderField:@"X-Mine"];
	[q setValue:@"close" forHTTPHeaderField:@"Connection"];
	go(q);
	go(make(@"/cookie", @"GET", nil));
	q = make(@"/headers", @"POST", [@"a=b" dataUsingEncoding:NSUTF8StringEncoding]);
	[q setValue:@"Basic eDp5" forHTTPHeaderField:@"Authorization"];
	go(q);
	q = make(@"/headers", @"PUT", nil);
	[q setValue:@"host.example" forHTTPHeaderField:@"Host"];
	[q setValue:@"chunked" forHTTPHeaderField:@"Transfer-Encoding"];
	go(q);
	go(make(@"/echo", @"POST", [@"the body" dataUsingEncoding:NSUTF8StringEncoding]));
	go(make(@"/count", @"POST", [NSMutableData dataWithLength:300000]));
	go(make(@"/hello", @"HEAD", nil));
	/* several at once share the connection */
	NSMutableArray *seen = [NSMutableArray array];
	dispatch_group_t group = dispatch_group_create();
	NSURLSession *plainer = [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
	for (int i = 0; i < 6; i++) {
		dispatch_group_enter(group);
		[[s dataTaskWithURL:[NSURL URLWithString:[root stringByAppendingString:@"/conn"]] completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
			NSString *t = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
			@synchronized (seen) { [seen addObject:e ? @"error" : [t componentsSeparatedByString:@" stream"][0]]; }
			dispatch_group_leave(group);
		}] resume];
	}
	dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
	P(@"at once: %lu answers on %lu connections", (unsigned long)seen.count, (unsigned long)[NSSet setWithArray:seen].count);
	[plainer invalidateAndCancel];
	go(make(@"/reset", @"GET", nil));
	go(make(@"/conn", @"GET", nil));
	go(make(@"/goaway", @"GET", nil));
	go(make(@"/conn", @"GET", nil));
	go(make(@"/close", @"GET", nil));
	usleep(300000);
	go(make(@"/conn", @"GET", nil));
	[s finishTasksAndInvalidate];
	/* passwords, and a proxy in between */
	Asked *a = [Certified2 new];
	s = asking(a, [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration], @[@"alice:secret:1"]);
	for (int i = 0; i < 2; i++) {
		P(@"== basic");
		a.next = 0;
		[[s dataTaskWithRequest:make(@"/basic", @"POST", [@"body" dataUsingEncoding:NSUTF8StringEncoding])] resume];
		dispatch_semaphore_wait(a.done, DISPATCH_TIME_FOREVER);
	}
	[s finishTasksAndInvalidate];
	NSDictionary *https = @{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(proxyPort)};
	NSURLSessionConfiguration *p = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	p.connectionProxyDictionary = https;
	s = [C(@"NSURLSession") sessionWithConfiguration:p delegate:d delegateQueue:nil];
	for (int i = 0; i < 2; i++) {
		P(@"== through the proxy");
		[[s dataTaskWithURL:[NSURL URLWithString:@"https://two.proxied.example/conn"]] resume];
		dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	}
	[s finishTasksAndInvalidate];
}

/* ---- NSURLConnection */
@interface Conn : NSObject
@property (strong) NSString *how;	/* of an authentication question: "modern", "legacy", "none" */
@property (strong) NSArray *answers;
@property NSUInteger next;
@property BOOL finished, refuse;
@end
@implementation Conn
- (NSString *)where { return [NSThread isMainThread] ? @"main" : @"other"; }
- (NSURLRequest *)connection:(NSURLConnection *)c willSendRequest:(NSURLRequest *)q redirectResponse:(NSURLResponse *)r
{
	P(@"willSendRequest %@ %@ after %ld %@", q.HTTPMethod, portless(q.URL.absoluteString), (long)((NSHTTPURLResponse *)r).statusCode, self.where);
	return self.refuse && r ? nil : q;
}
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)r
{
	P(@"didReceiveResponse %ld %lld %@ %@", (long)((NSHTTPURLResponse *)r).statusCode, r.expectedContentLength, portless(r.URL.absoluteString), self.where);
}
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d
{
	P(@"didReceiveData [%@] %@", d.length > 200 ? @"long" : portless([[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]), self.where);
}
- (void)connection:(NSURLConnection *)c didSendBodyData:(NSInteger)n totalBytesWritten:(NSInteger)t totalBytesExpectedToWrite:(NSInteger)e
{
	P(@"didSendBodyData %ld of %ld", (long)t, (long)e);
}
- (NSCachedURLResponse *)connection:(NSURLConnection *)c willCacheResponse:(NSCachedURLResponse *)r
{
	P(@"willCacheResponse %lu bytes %@", (unsigned long)r.data.length, self.where);
	return r;
}
- (void)connectionDidFinishLoading:(NSURLConnection *)c
{
	P(@"didFinishLoading %@ request %@", self.where, portless(c.currentRequest.URL.absoluteString));
	self.finished = YES;
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e
{
	P(@"didFailWithError %@", self.where);
	errDetail(e);
	self.finished = YES;
}
- (BOOL)respondsToSelector:(SEL)s
{
	NSString *n = NSStringFromSelector(s);
	if ([n isEqual:@"connection:willSendRequestForAuthenticationChallenge:"]) return [self.how isEqual:@"modern"];
	if ([n hasSuffix:@"AuthenticationChallenge:"] || [n isEqual:@"connection:canAuthenticateAgainstProtectionSpace:"]) return [self.how isEqual:@"legacy"];
	return [super respondsToSelector:s];
}
- (void)answer:(NSURLAuthenticationChallenge *)ch
{
	NSString *a = self.next < self.answers.count ? self.answers[self.next++] : @"default";
	P(@"  failures %ld proposed %@ sender %d -> %@", (long)ch.previousFailureCount, ch.proposedCredential.user, ch.sender != nil, a);
	if ([a isEqual:@"default"]) [ch.sender performDefaultHandlingForAuthenticationChallenge:ch];
	else if ([a isEqual:@"cancel"]) [ch.sender cancelAuthenticationChallenge:ch];
	else if ([a isEqual:@"without"]) [ch.sender continueWithoutCredentialForAuthenticationChallenge:ch];
	else if ([a isEqual:@"reject"]) [ch.sender rejectProtectionSpaceAndContinueWithChallenge:ch];
	else {
		NSArray *k = [a componentsSeparatedByString:@":"];
		[ch.sender useCredential:[C(@"NSURLCredential") credentialWithUser:k[0] password:k[1] persistence:[k[2] intValue]] forAuthenticationChallenge:ch];
	}
}
- (void)connection:(NSURLConnection *)c willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
	P(@"willSendRequestForAuthenticationChallenge %@ %@", ch.protectionSpace.authenticationMethod, self.where);
	if ([ch.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) {
		[ch.sender useCredential:[C(@"NSURLCredential") credentialForTrust:ch.protectionSpace.serverTrust] forAuthenticationChallenge:ch];
		return;
	}
	[self answer:ch];
}
- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)p
{
	P(@"canAuthenticate %@", p.authenticationMethod);
	return YES;
}
- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
	P(@"didReceiveAuthenticationChallenge %@ %@", ch.protectionSpace.authenticationMethod, self.where);
	if ([ch.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) {
		[ch.sender useCredential:[C(@"NSURLCredential") credentialForTrust:ch.protectionSpace.serverTrust] forAuthenticationChallenge:ch];
		return;
	}
	[self answer:ch];
}
@end

static void spin(Conn *d, double limit)
{
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:limit];
	while (!d.finished && until.timeIntervalSinceNow > 0)
		[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

/* in the protocol section another thread asks the classes while the load is made */
static BOOL raced;

static void load(NSString *title, NSURLRequest *q, NSString *how, NSArray *answers, BOOL refuse)
{
	Conn *d = [Conn new];
	d.how = how;
	d.answers = answers;
	d.refuse = refuse;
	P(@"== %@ %@", title, portless(q.URL.absoluteString));
	NSURLConnection *c = [[C(@"NSURLConnection") alloc] initWithRequest:q delegate:d];
	if (!raced) P(@"made %d original %@", c != nil, portless(c.originalRequest.URL.absoluteString));
	spin(d, 15);
}

static void synchronous(NSURLRequest *q)
{
	NSURLResponse *r = nil;
	NSError *e = nil;
	NSData *data = [C(@"NSURLConnection") sendSynchronousRequest:q returningResponse:&r error:&e];
	P(@"== synchronous %@", portless(q.URL.absoluteString));
	errDetail(e);
	P(@"status %ld data %d [%@]", (long)((NSHTTPURLResponse *)r).statusCode, data != nil, data.length > 200 ? @"long" : portless([[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding]));
}

static void connection(void)
{
	[[C(@"NSURLCache") sharedURLCache] removeAllCachedResponses];
	P(@"can %d %d %d", [C(@"NSURLConnection") canHandleRequest:M(@"/hello", @"GET", nil)],
		[C(@"NSURLConnection") canHandleRequest:[C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"gopher://x/"]]],
		[C(@"NSURLConnection") canHandleRequest:M(@"/x", @"POST", nil)]);
	load(@"plain", M(@"/hello", @"GET", nil), @"none", nil, NO);
	load(@"post", M(@"/echo", @"POST", @"the body"), @"none", nil, NO);
	load(@"redirect", M(@"/redirect", @"GET", nil), @"none", nil, NO);
	load(@"redirect refused", M(@"/redirect", @"GET", nil), @"none", nil, YES);
	load(@"refused", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:1/"]], @"none", nil, NO);
	load(@"no handling", M(@"/basic", @"GET", nil), @"none", nil, NO);
	load(@"modern", M(@"/basic", @"GET", nil), @"modern", @[@"alice:no:0", @"alice:secret:0"], NO);
	load(@"modern default", M(@"/basic", @"GET", nil), @"modern", @[@"default"], NO);
	load(@"modern without", M(@"/basic", @"GET", nil), @"modern", @[@"without"], NO);
	load(@"modern cancel", M(@"/basic", @"GET", nil), @"modern", @[@"cancel"], NO);
	load(@"modern reject", M(@"/both", @"GET", nil), @"modern", @[@"reject", @"alice:secret:0"], NO);
	load(@"legacy", M(@"/basic", @"GET", nil), @"legacy", @[@"alice:secret:0"], NO);
	load(@"legacy cancel", M(@"/basic", @"GET", nil), @"legacy", @[@"cancel"], NO);
	load(@"legacy without", M(@"/basic", @"GET", nil), @"legacy", @[@"without"], NO);
	NSString *secure = [NSString stringWithFormat:@"https://127.0.0.1:%d/hello", tlsPort];
	load(@"untrusted", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:secure]], @"none", nil, NO);
	load(@"trusted by modern", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:secure]], @"modern", nil, NO);
	/* another name of the server: the connection that was trusted above is not used again */
	load(@"trusted by legacy", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:[secure stringByReplacingOccurrencesOfString:@"127.0.0.1" withString:@"localhost"]]], @"legacy", nil, NO);

	synchronous(M(@"/hello", @"GET", nil));
	synchronous(M(@"/redirect", @"GET", nil));
	synchronous(M(@"/basic", @"GET", nil));
	synchronous([C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:1/"]]);

	__block BOOL asked = NO;
	[C(@"NSURLConnection") sendAsynchronousRequest:M(@"/basic", @"GET", nil) queue:[NSOperationQueue new] completionHandler:^(NSURLResponse *r, NSData *data, NSError *e) {
		P(@"== asynchronous with a password wanted: %ld data %d", (long)((NSHTTPURLResponse *)r).statusCode, data != nil);
		errDetail(e);
		asked = YES;
	}];
	while (!asked)
		usleep(10000);

	__block BOOL done = NO;
	NSOperationQueue *queue = [NSOperationQueue new];
	queue.name = @"mine";
	[C(@"NSURLConnection") sendAsynchronousRequest:M(@"/hello", @"GET", nil) queue:queue completionHandler:^(NSURLResponse *r, NSData *data, NSError *e) {
		P(@"== asynchronous on %@: %ld [%@] error %d", NSOperationQueue.currentQueue.name, (long)((NSHTTPURLResponse *)r).statusCode,
			[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding], e != nil);
		done = YES;
	}];
	while (!done)
		usleep(10000);

	/* not started until asked, on a queue, cancelled */
	Conn *d = [Conn new];
	d.how = @"none";
	NSURLConnection *c = [[C(@"NSURLConnection") alloc] initWithRequest:M(@"/hello", @"GET", nil) delegate:d startImmediately:NO];
	spin(d, 0.5);
	P(@"== started late, finished before %d", d.finished);
	[c start];
	spin(d, 15);
	d = [Conn new];
	d.how = @"none";
	c = [[C(@"NSURLConnection") alloc] initWithRequest:M(@"/hello", @"GET", nil) delegate:d startImmediately:NO];
	[c setDelegateQueue:queue];
	P(@"== on a queue");
	[c start];
	while (!d.finished)
		usleep(10000);
	d = [Conn new];
	d.how = @"none";
	c = [[C(@"NSURLConnection") alloc] initWithRequest:M(@"/hello", @"GET", nil) delegate:d];
	P(@"== cancelled at once");
	[c cancel];
	spin(d, 1);
	P(@"finished %d", d.finished);
}

/* ---- NSURLProtocol: a program's own protocol classes.  URLs of the host "p" are theirs; the path says what the class does.  The classes are made at run time,
 * under the NSURLProtocol of the side that is tested. */
static NSString *plainName(Class c)
{
	NSString *n = NSStringFromClass(c);
	return [n hasPrefix:@"PEAR"] ? [n substringFromIndex:4] : n;
}

static int startedLoads, stoppedLoads;

/* the system asks some classes the same thing several times */
static void asked_(NSString *line)
{
	static NSString *last;
	if (![line isEqual:last]) P(@"%@", line);
	last = line;
}

static void stops(void)
{
	[NSThread sleepForTimeInterval:0.3];
	P(@"stopped %d", stoppedLoads);
	stoppedLoads = 0;
	asked_(@"--");
}

@interface Proto : NSObject
@end
@implementation Proto
+ (BOOL)canInitWithRequest:(NSURLRequest *)r
{
	if (![r.URL.host isEqual:@"p"]) return NO;
	asked_([NSString stringWithFormat:@"  %@ canInitWithRequest %@ %@", NSStringFromClass(self), r.HTTPMethod, r.URL.path]);
	return ![r.URL.path isEqual:@"/declined"] && !([r.URL.path isEqual:@"/second"] && [NSStringFromClass(self) isEqual:@"ProtoA"]);
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r
{
	P(@"  %@ canonical %@", NSStringFromClass(self), r.URL.path);
	NSMutableURLRequest *m = [r mutableCopy];
	[m setValue:@"yes" forHTTPHeaderField:@"X-Canonical"];
	return m;
}
+ (BOOL)requestIsCacheEquivalent:(NSURLRequest *)a toRequest:(NSURLRequest *)b
{
	P(@"  %@ cacheEquivalent", NSStringFromClass(self));
	return YES;
}
- (void)answer:(NSString *)body policy:(NSURLCacheStoragePolicy)policy
{
	NSURLProtocol *me = (NSURLProtocol *)self;
	NSURLResponse *r = [[C(@"NSHTTPURLResponse") alloc] initWithURL:me.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type": @"text/x-p; charset=utf-8", @"Cache-Control": @"max-age=100"}];
	[me.client URLProtocol:me didReceiveResponse:r cacheStoragePolicy:policy];
	for (NSString *piece in [body componentsSeparatedByString:@"+"])
		[me.client URLProtocol:me didLoadData:[piece dataUsingEncoding:NSUTF8StringEncoding]];
	[me.client URLProtocolDidFinishLoading:me];
}
- (void)startLoading
{
	NSURLProtocol *me = (NSURLProtocol *)self;
	NSURLRequest *q = me.request;
	NSString *path = q.URL.path;
	startedLoads++;
	P(@"  %@ startLoading %@ %@ canonical %@ cached %@ client %d main %d runloop %d extra %@", NSStringFromClass(object_getClass(self)), q.HTTPMethod, path, [q valueForHTTPHeaderField:@"X-Canonical"],
		me.cachedResponse ? @"yes" : @"no", me.client != nil, NSThread.isMainThread, [NSRunLoop currentRunLoop].currentMode != nil, [q valueForHTTPHeaderField:@"X-Extra"]);
	if ([path isEqual:@"/fail"])
		[me.client URLProtocol:me didFailWithError:[NSError errorWithDomain:@"MyDomain" code:7 userInfo:@{@"k": @"v"}]];
	else if ([path isEqual:@"/redirect"]) {
		NSURLResponse *r = [[C(@"NSHTTPURLResponse") alloc] initWithURL:q.URL statusCode:302 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Location": @"test://p/after"}];
		[me.client URLProtocol:me wasRedirectedToRequest:[C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/after"]] redirectResponse:r];
	} else if ([path isEqual:@"/auth"]) {
		NSURLProtectionSpace *space = [[C(@"NSURLProtectionSpace") alloc] initWithHost:@"p" port:1 protocol:@"test" realm:@"r" authenticationMethod:NSURLAuthenticationMethodHTTPBasic];
		NSURLAuthenticationChallenge *ch = [[C(@"NSURLAuthenticationChallenge") alloc] initWithProtectionSpace:space proposedCredential:nil previousFailureCount:0 failureResponse:nil error:nil sender:(id)self];
		[me.client URLProtocol:me didReceiveAuthenticationChallenge:ch];
	} else if ([path isEqual:@"/never"])
		;
	else if ([path isEqual:@"/later"]) {
		[NSTimer scheduledTimerWithTimeInterval:0.2 target:self selector:@selector(late:) userInfo:nil repeats:NO];
	} else if ([path isEqual:@"/cache"])
		[self answer:[NSString stringWithFormat:@"kept %d", startedLoads] policy:NSURLCacheStorageAllowed];
	else if ([path isEqual:@"/cachedok"]) {
		if (me.cachedResponse) [me.client URLProtocol:me cachedResponseIsValid:me.cachedResponse], [me.client URLProtocolDidFinishLoading:me];
		else [self answer:@"first" policy:NSURLCacheStorageAllowed];
	} else
		[self answer:@"one+two" policy:NSURLCacheStorageNotAllowed];
}
- (void)useCredential:(NSURLCredential *)c forAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self answer:[NSString stringWithFormat:@"with %@", c.user] policy:NSURLCacheStorageNotAllowed]; }
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self answer:@"without" policy:NSURLCacheStorageNotAllowed]; }
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self answer:@"cancelled" policy:NSURLCacheStorageNotAllowed]; }
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch { [self answer:@"default" policy:NSURLCacheStorageNotAllowed]; }
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)ch { [self answer:@"rejected" policy:NSURLCacheStorageNotAllowed]; }
- (void)late:(NSTimer *)t { [self answer:@"late" policy:NSURLCacheStorageNotAllowed]; }
- (void)stopLoading
{
	stoppedLoads++;
}
@end

static Class protoClass(NSString *name)
{
	Class c = objc_allocateClassPair(C(@"NSURLProtocol"), name.UTF8String, 0);
	for (int meta = 0; meta < 2; meta++) {
		unsigned n = 0;
		Method *m = class_copyMethodList(meta ? object_getClass([Proto class]) : [Proto class], &n);
		for (unsigned i = 0; i < n; i++)
			class_addMethod(meta ? object_getClass(c) : c, method_getName(m[i]), method_getImplementation(m[i]), method_getTypeEncoding(m[i]));
		free(m);
	}
	objc_registerClassPair(c);
	return c;
}

@interface ProtoWatch : NSObject <NSURLSessionDataDelegate>
@property (strong) dispatch_semaphore_t done;
@end
@implementation ProtoWatch
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)ch completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	P(@"challenge %@ %@", ch.protectionSpace.authenticationMethod, ch.protectionSpace.realm);
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialWithUser:@"bob" password:@"pw" persistence:NSURLCredentialPersistenceNone]);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))h
{
	P(@"redirect %ld to %@", (long)r.statusCode, q.URL);
	h(q);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	P(@"didReceiveResponse %@ %@", r.URL.isFileURL ? r.URL.lastPathComponent : r.URL.absoluteString, r.MIMEType);
	h(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { P(@"didReceiveData [%@]", [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]); }
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t willCacheResponse:(NSCachedURLResponse *)r completionHandler:(void (^)(NSCachedURLResponse *))h
{
	P(@"willCacheResponse %lu policy %lu", (unsigned long)r.data.length, (unsigned long)r.storagePolicy);
	h(r);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	P(@"complete received %lld state %ld", t.countOfBytesReceived, (long)t.state);
	if (e) P(@"error %@ %ld keys %@", e.domain, (long)e.code, [[e.userInfo.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
	dispatch_semaphore_signal(self.done);
}
@end

static void pfetch(NSURLSession *s, NSString *url)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	P(@"== %@", [url stringByReplacingOccurrencesOfString:base withString:@"BASE"]);
	[[s dataTaskWithURL:[NSURL URLWithString:url] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		if (e) P(@"error %@ %ld keys %@", e.domain, (long)e.code, [[e.userInfo.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
		else P(@"status %ld url %@ data [%@]", (long)((NSHTTPURLResponse *)r).statusCode, [r.URL.absoluteString stringByReplacingOccurrencesOfString:base withString:@"BASE"], [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]);
		dispatch_semaphore_signal(done);
	}] resume];
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) P(@"no answer");
	stops();
}

static void protocol(void)
{
	Class A = protoClass(@"ProtoA"), B = protoClass(@"ProtoB");
	P(@"register %d %d %d", [C(@"NSURLProtocol") registerClass:[NSString class]], [C(@"NSURLProtocol") registerClass:A], [C(@"NSURLProtocol") registerClass:A]);

	NSMutableURLRequest *m = [C(@"NSMutableURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/x"]];
	P(@"property %@", [C(@"NSURLProtocol") propertyForKey:@"k" inRequest:m]);
	[C(@"NSURLProtocol") setProperty:@"v" forKey:@"k" inRequest:m];
	NSURLRequest *copy = [m copy];
	P(@"property %@ copy %@ headers %lu equal %d", [C(@"NSURLProtocol") propertyForKey:@"k" inRequest:m], [C(@"NSURLProtocol") propertyForKey:@"k" inRequest:copy],
		(unsigned long)m.allHTTPHeaderFields.count, [m isEqual:[C(@"NSURLRequest") requestWithURL:m.URL]]);
	[C(@"NSURLProtocol") removePropertyForKey:@"k" inRequest:m];
	P(@"property %@ copy %@", [C(@"NSURLProtocol") propertyForKey:@"k" inRequest:m], [C(@"NSURLProtocol") propertyForKey:@"k" inRequest:copy]);

	for (NSString *which in @[@"default", @"ephemeral"]) {
		NSURLSessionConfiguration *c = [which isEqual:@"default"] ? [C(@"NSURLSessionConfiguration") defaultSessionConfiguration] : [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
		NSMutableArray *names = [NSMutableArray array];
		for (Class k in c.protocolClasses) [names addObject:plainName(k)];
		P(@"%@ classes %@", which, [names componentsJoinedByString:@" "]);
	}

	P(@"-- shared session, ProtoA registered");
	NSURLSession *shared = [C(@"NSURLSession") sharedSession];
	pfetch(shared, @"test://p/x");
	pfetch(shared, @"http://p/x");
	pfetch(shared, @"test://p/declined");
	pfetch(shared, @"http://p/later");

	P(@"-- own ephemeral session, ProtoA registered");
	NSURLSession *own = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	pfetch(own, @"test://p/x");

	P(@"-- session with protocolClasses ProtoB ProtoA");
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	c.protocolClasses = [@[B, A] arrayByAddingObjectsFromArray:c.protocolClasses];
	c.HTTPAdditionalHeaders = @{@"X-Extra": @"session"};
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c];
	pfetch(s, @"test://p/x");
	pfetch(s, @"test://p/second");
	pfetch(s, @"test://p/fail");
	pfetch(s, @"test://p/redirect");
	pfetch(s, @"test://p/cache");
	pfetch(s, @"test://p/cache");
	pfetch(s, @"test://p/cachedok");
	pfetch(s, @"test://p/cachedok");
	pfetch(s, @"test://p/auth");
	pfetch(s, [base stringByAppendingString:@"/hello"]);
	NSURLSessionConfiguration *only = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	only.protocolClasses = @[B];
	pfetch([C(@"NSURLSession") sessionWithConfiguration:only], [base stringByAppendingString:@"/hello"]);
	pfetch([C(@"NSURLSession") sessionWithConfiguration:only], @"data:,x");
	pfetch([C(@"NSURLSession") sessionWithConfiguration:only], @"file:///System/Library/CoreServices/nothing-there");
	pfetch([C(@"NSURLSession") sessionWithConfiguration:only], @"about:blank");
	only.protocolClasses = nil;
	P(@"none %lu", (unsigned long)only.protocolClasses.count);

	P(@"-- with a delegate");
	ProtoWatch *w = [ProtoWatch new];
	w.done = dispatch_semaphore_create(0);
	NSURLSession *d = [C(@"NSURLSession") sessionWithConfiguration:c delegate:w delegateQueue:nil];
	for (NSString *u in @[@"test://p/x", @"test://p/redirect", @"test://p/fail", @"test://p/cache", @"test://p/auth"]) {
		P(@"== %@", u);
		[[d dataTaskWithURL:[NSURL URLWithString:u]] resume];
		if (dispatch_semaphore_wait(w.done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) P(@"no answer");
		stops();
	}
	P(@"== cancelled");
	NSURLSessionDataTask *t = [d dataTaskWithURL:[NSURL URLWithString:@"test://p/never"]];
	[t resume];
	[NSThread sleepForTimeInterval:0.5];
	[t cancel];
	if (dispatch_semaphore_wait(w.done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) P(@"no answer");
	stops();

	P(@"-- NSURLConnection, ProtoA registered");
	P(@"can %d %d", [C(@"NSURLConnection") canHandleRequest:[C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/x"]]],
		[C(@"NSURLConnection") canHandleRequest:[C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://q/x"]]]);
	synchronous([C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/x"]]);
	raced = YES;
	load(@"delegate", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/x"]], @"none", nil, NO);
	stops();
	load(@"redirect", [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/redirect"]], @"none", nil, NO);
	stops();
	[C(@"NSURLProtocol") unregisterClass:A];
	synchronous([C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:@"test://p/x"]]);
}

/* ---- data: and file: URLs ---- */
static NSString *localRoot;

static NSString *clean(NSString *s)
{
	return [s stringByReplacingOccurrencesOfString:localRoot withString:@"DIR"];
}

static void localShow(NSData *d, NSURLResponse *r, NSError *e)
{
	if (e) {
		P(@"error %@ %ld says %@ keys %@", e.domain, (long)e.code, clean(e.localizedDescription), [[e.userInfo.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
		NSError *u = e.userInfo[NSUnderlyingErrorKey];
		if (u) P(@"under %@ %ld", u.domain, (long)u.code);
		P(@"url %@", clean([[e.userInfo[NSURLErrorFailingURLStringErrorKey] description] ?: @"(none)" description]));
	}
	if (r) {
		P(@"class %@ url %@", [r respondsToSelector:@selector(statusCode)] ? @"http" : @"plain", clean(r.URL.absoluteString));
		P(@"mime %@ length %lld encoding %@ file %@", r.MIMEType, r.expectedContentLength, r.textEncodingName, clean(r.suggestedFilename));
	}
	if (d) P(@"data %lu [%@]", (unsigned long)d.length, d.length > 100 ? @"long" : [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]);
	else P(@"data nil");
}

static void localFetch(NSURLSession *s, NSURLRequest *q)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	P(@"== %@ %@", q.HTTPMethod, clean(q.URL.absoluteString));
	[[s dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { localShow(d, r, e); dispatch_semaphore_signal(done); }] resume];
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) P(@"no answer");
}

static void local(void)
{
	NSFileManager *fm = NSFileManager.defaultManager;
	localRoot = [[NSTemporaryDirectory() stringByAppendingPathComponent:@"urltest-local"] stringByResolvingSymlinksInPath];
	[fm createDirectoryAtPath:[localRoot stringByAppendingPathComponent:@"sub"] withIntermediateDirectories:YES attributes:nil error:NULL];
	NSDictionary *files = @{@"a.txt": @"plain text\n", @"b.html": @"<html><body>x</body></html>", @"c.png": @"png?", @"noext": @"some bytes", @"d.xyzzy": @"<?xml version=\"1.0\"?>",
		@"html": @"<!DOCTYPE html><p>y", @"empty.txt": @"", @"with space.json": @"{}", @"e.tar.gz": @"zz", @"secret": @"no"};
	for (NSString *n in files)
		[[files[n] dataUsingEncoding:NSISOLatin1StringEncoding] writeToFile:[localRoot stringByAppendingPathComponent:n] atomically:NO];
	chmod([localRoot stringByAppendingPathComponent:@"secret"].fileSystemRepresentation, 0);
	/* what the first bytes say */
	static const struct { const char *name, *bytes; int n; } kinds[] = {
		{"s1", "\x89PNG\r\n\x1a\n\0\0\0\rIHDR", 16}, {"s2", "\xff\xd8\xff\xe0\0\x10JFIF\0", 11}, {"s3", "GIF89a\x01\0\x01\0", 10}, {"s4", "%PDF-1.4\n", 9},
		{"s5", "%!PS-Adobe\n", 11}, {"s6", "  \n<HTML><body>", 15}, {"s7", "<head><title>t", 14}, {"s8", "\0\x01\x02\x03\xfe", 5}, {"s9", "{\"a\":1}", 7}, {"s10", "PK\x03\x04\x14\0", 6},
		{"s11", "\x1f\x8b\x08\0\0\0", 6}, {"s12", "<svg xmlns=\"x\">", 15}, {"b.xyzzy", "\0\x01\x02", 3}, {"h.txt", "<html>x", 7}, {"p.jpg", "\x89PNG\r\n\x1a\n", 8}, {"d.plist", "bplist00", 8},
		{"e.mp3", "ID3", 3}, {"f.mp4", "x", 1}, {"g.zip", "x", 1}, {"i.swift", "x", 1}, {"j.md", "x", 1}, {"k.css", "x", 1}, {"l.js", "x", 1}, {"m.pdf", "x", 1}, {"n.xml", "x", 1}, {"o.svg", "x", 1},
	};
	for (size_t i = 0; i < sizeof kinds / sizeof *kinds; i++)
		[[NSData dataWithBytes:kinds[i].bytes length:kinds[i].n] writeToFile:[localRoot stringByAppendingPathComponent:@(kinds[i].name)] atomically:NO];

	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	for (NSString *u in @[@"data:,Hello%20World", @"data:text/html;charset=utf-8,%3Cb%3Ex%3C/b%3E", @"data:;base64,SGVsbG8=", @"data:text/plain;base64,SGVsbG8", @"data:text/plain;base64,!!!!",
			@"data:image/png;base64,iVBORw0KGgo=", @"data:", @"data:,", @"data:text/plain", @"data:;charset=utf-8,%E2%98%BA", @"data:text/plain;foo=bar;charset=us-ascii,x", @"data:TEXT/HTML;BASE64,PGI+",
			@"data:;base64,SGV%20sbG8%3D", @"data://text/plain,x", @"data:text/plain,a#b", @"data:text/plain,a?b=1", @"data:foo,x", @"data:;charset=utf-8;base64,eA==", @"data:text/plain;name=n.txt,x",
			@"about:blank", @"ftp://127.0.0.1:1/x", @"gopher://x/",
			@"data:text/plain;base64,SGVsbG8==", @"data:text/plain;base64,", @"data:;BaSe64,eA==", @"data:text/plain;base64x,eA==", @"data:%20text/html%20;charset=utf-8,x", @"data:text/plain;charset=%22utf-8%22,x",
			@"data:,%zz", @"data:;base64,e A==", @"DATA:,x", @"data:text/,x", @"data:;charset=,x"])
		localFetch(s, [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:u]]);
	for (NSString *n in @[@"a.txt", @"b.html", @"c.png", @"noext", @"d.xyzzy", @"html", @"empty.txt", @"with space.json", @"e.tar.gz", @"sub", @"missing", @"secret", @"a.txt/x",
			@"s1", @"s2", @"s3", @"s4", @"s5", @"s6", @"s7", @"s8", @"s9", @"s10", @"s11", @"s12", @"b.xyzzy", @"h.txt", @"p.jpg", @"d.plist", @"e.mp3", @"f.mp4", @"g.zip", @"i.swift", @"j.md", @"k.css", @"l.js", @"m.pdf", @"n.xml", @"o.svg"])
		localFetch(s, [C(@"NSURLRequest") requestWithURL:[NSURL fileURLWithPath:[localRoot stringByAppendingPathComponent:n]]]);
	for (NSString *u in @[@"file://localhost%@/a.txt", @"file://example.com%@/a.txt", @"file://%@/a.txt?q=1#f"])
		localFetch(s, [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:u, localRoot]]]);
	NSURL *a = [NSURL fileURLWithPath:[localRoot stringByAppendingPathComponent:@"a.txt"]];
	for (NSString *m in @[@"HEAD", @"POST", @"DELETE"]) {
		NSMutableURLRequest *q = [C(@"NSMutableURLRequest") requestWithURL:a];
		q.HTTPMethod = m;
		localFetch(s, q);
		q.URL = [NSURL URLWithString:@"data:,x"];
		localFetch(s, q);
	}
	NSMutableURLRequest *ranged = [C(@"NSMutableURLRequest") requestWithURL:a];
	[ranged setValue:@"bytes=2-4" forHTTPHeaderField:@"Range"];
	localFetch(s, ranged);

	ProtoWatch *w = [ProtoWatch new];
	w.done = dispatch_semaphore_create(0);
	NSURLSession *d = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:w delegateQueue:nil];
	for (NSURL *u in @[[NSURL URLWithString:@"data:text/plain,abc"], a]) {
		P(@"== delegate %@", clean(u.absoluteString));
		[[d dataTaskWithURL:u] resume];
		if (dispatch_semaphore_wait(w.done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) P(@"no answer");
	}
	for (NSURL *u in @[[NSURL URLWithString:@"data:text/plain,abc"], a, [NSURL URLWithString:@"file:///nonexistent"]]) {
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		P(@"== download %@", clean(u.absoluteString));
		[[s downloadTaskWithURL:u completionHandler:^(NSURL *loc, NSURLResponse *r, NSError *e) {
			localShow(loc ? [NSData dataWithContentsOfURL:loc] : nil, r, e);
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	}
	for (NSString *u in @[@"data:text/plain,abc", a.absoluteString, @"file:///nonexistent"]) {
		NSURLResponse *r = nil;
		NSError *e = nil;
		NSURLRequest *q = [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:u]];
		P(@"== connection %@ can %d", clean(u), [C(@"NSURLConnection") canHandleRequest:q]);
		NSData *data = [C(@"NSURLConnection") sendSynchronousRequest:q returningResponse:&r error:&e];
		localShow(data, r, e);
	}
	for (NSString *u in @[@"data:,x", @"file:///x", @"about:blank", @"ftp://x/", @"http://x/", @"foo:x"])
		P(@"can %@ %d", u, [C(@"NSURLConnection") canHandleRequest:[C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:u]]]);
	chmod([localRoot stringByAppendingPathComponent:@"secret"].fileSystemRepresentation, 0600);
	[fm removeItemAtPath:localRoot error:NULL];
}

/* ---- HTTP/1.1: which requests share a connection.  The server names the connection and the request's turn on it. ---- */
static void one(NSURLSession *s, NSString *url, NSString *method)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	NSMutableURLRequest *q = [C(@"NSMutableURLRequest") requestWithURL:U(url)];
	q.HTTPMethod = method;
	if ([method isEqual:@"POST"]) q.HTTPBody = [@"body" dataUsingEncoding:NSUTF8StringEncoding];
	q.timeoutInterval = 8;
	__block NSString *line;
	[[s dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		line = e ? [NSString stringWithFormat:@"error %@ %ld", e.domain, (long)e.code]
			: [NSString stringWithFormat:@"%ld %@", (long)((NSHTTPURLResponse *)r).statusCode, d.length > 100 ? @"long" : [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]];
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	P(@"%@ %@ -> %@", method, url.lastPathComponent, line);
	[NSThread sleepForTimeInterval:0.2];
}

static void arrived(NSString *title)
{
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[[s dataTaskWithURL:U(@"/connlog") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		P(@"-- arrived (%@):\n%@", title, [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]);
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

static NSURLSession *fresh_(NSInteger perHost)
{
	NSURLSession *s = [C(@"NSURLSession") sharedSession];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[[s dataTaskWithURL:U(@"/connreset") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { dispatch_semaphore_signal(done); }] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	if (perHost) c.HTTPMaximumConnectionsPerHost = perHost;
	return [C(@"NSURLSession") sessionWithConfiguration:c];
}

@interface Trusting : NSObject <NSURLSessionDelegate>
@end
@implementation Trusting
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)ch completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	P(@"challenge %@", ch.protectionSpace.authenticationMethod);
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:ch.protectionSpace.serverTrust]);
}
@end

static void reuse(void)
{
	NSURLSession *s = fresh_(0);
	for (NSString *p in @[@"/conn/a", @"/conn/b", @"/conn/chunked", @"/conn/status/204", @"/conn/status/304", @"/conn/status/404", @"/conn/status/500", @"/conn/c"])
		one(s, p, @"GET");
	one(s, @"/conn/d", @"HEAD");
	one(s, @"/conn/e", @"POST");
	one(s, @"/conn/f", @"GET");
	arrived(@"one after another");

	s = fresh_(0);
	for (NSString *p in @[@"/conn/a", @"/conn/close", @"/conn/b", @"/conn/10", @"/conn/c"])
		one(s, p, @"GET");
	arrived(@"closed by the answer");

	for (NSString *m in @[@"GET", @"POST", @"PUT", @"HEAD", @"DELETE"]) {
		s = fresh_(0);
		one(s, @"/conn/drop", @"GET");
		one(s, @"/conn/after", m);
		arrived([@"closed while idle, then " stringByAppendingString:m]);
		s = fresh_(0);
		one(s, @"/conn/a", @"GET");
		one(s, @"/conn/die", m);
		arrived([@"closed on the request, " stringByAppendingString:m]);
	}
	s = fresh_(0);
	one(s, @"/conn/dead", @"GET");
	arrived(@"never answered");

	s = fresh_(0);
	NSURLSession *other = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	one(s, @"/conn/a", @"GET");
	one(other, @"/conn/b", @"GET");
	one(s, @"/conn/c", @"GET");
	one([C(@"NSURLSession") sharedSession], @"/conn/d", @"GET");
	one([C(@"NSURLSession") sharedSession], @"/conn/e", @"GET");
	arrived(@"sessions");

	for (NSNumber *n in @[@0, @2, @1]) {
		s = fresh_(n.integerValue);
		dispatch_group_t g = dispatch_group_create();
		for (int i = 0; i < 9; i++) {
			dispatch_group_enter(g);
			[[s dataTaskWithURL:U([NSString stringWithFormat:@"/conn/wait%d", i]) completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { dispatch_group_leave(g); }] resume];
			[NSThread sleepForTimeInterval:0.02];
		}
		dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
		/* which turn each connection had, not which request it was */
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		NSURLSession *look = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
		[[look dataTaskWithURL:U(@"/connlog") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
			NSMutableArray *lines = [NSMutableArray array];
			for (NSString *l in [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\n"])
				[lines addObject:[[[l componentsSeparatedByString:@" "] subarrayWithRange:NSMakeRange(0, 4)] componentsJoinedByString:@" "]];
			[lines sortUsingSelector:@selector(compare:)];
			NSMutableArray *connections = [NSMutableArray array];
			for (NSString *l in lines)
				[connections addObject:[l componentsSeparatedByString:@" turn"][0]];
			/* which of two connections is free first is chance: then only how many there were */
			if (n.intValue == 2)
				P(@"-- nine at once, 2 a host: %lu requests on %lu connections", (unsigned long)lines.count,
					(unsigned long)[NSSet setWithArray:connections].count);
			/* and which of six gets a fourth or a second request: then how many requests each connection had */
			else if (n.intValue == 0) {
				NSCountedSet *each = [[NSCountedSet alloc] initWithArray:connections];
				NSMutableArray *turns = [NSMutableArray array];
				for (NSString *c in each)
					[turns addObject:@([each countForObject:c])];
				[turns sortUsingSelector:@selector(compare:)];
				P(@"-- nine at once, 0 a host: %lu requests, turns per connection %@", (unsigned long)lines.count, [turns componentsJoinedByString:@" "]);
			} else
				P(@"-- nine at once, %@ a host:\n%@", n, [lines componentsJoinedByString:@"\n"]);
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	}

	/* a download broken off is not a connection to use again */
	s = fresh_(0);
	NSURLSessionDataTask *t = [s dataTaskWithURL:U(@"/conn/wait") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {}];
	[t resume];
	[NSThread sleepForTimeInterval:0.3];
	[t cancel];
	one(s, @"/conn/a", @"GET");
	arrived(@"after a cancelled task");

	s = fresh_(0);
	one(s, @"/conn/a", @"GET");
	[s finishTasksAndInvalidate];
	s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]];
	one(s, @"/conn/b", @"GET");
	arrived(@"invalidated");

	fresh_(0);
	s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:[Trusting new] delegateQueue:nil];
	for (int i = 0; i < 3; i++)
		one(s, [NSString stringWithFormat:@"https://127.0.0.1:%d/conn/tls", tlsPort], @"GET");
	for (int i = 0; i < 2; i++)
		one(s, @"/conn/plain", @"GET");
	arrived(@"TLS and plain");
}

/* ---- passwords kept in the keychain.  "keychain" leaves items, "keyread" reads them: each also what the other side's run left. ---- */
#define KHOST @"keychain.test"

static void items(NSString *title, NSString *server)
{
	NSDictionary *q = @{(id)kSecClass: (id)kSecClassInternetPassword, (id)kSecAttrServer: server, (id)kSecMatchLimit: (id)kSecMatchLimitAll,
		(id)kSecReturnAttributes: @YES, (id)kSecAttrSynchronizable: (id)kSecAttrSynchronizableAny};
	CFTypeRef found = NULL;
	OSStatus e = SecItemCopyMatching((__bridge CFDictionaryRef)q, &found);
	NSMutableArray *lines = [NSMutableArray array];
	for (NSDictionary *d in (__bridge NSArray *)found) {
		NSMutableArray *a = [NSMutableArray array];
		for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
			if ([@[@"cdat", @"mdat", @"sha1", @"UUID", @"persistref"] containsObject:k]) continue;
			id v = d[k];
			if ([k isEqual:@"port"] && [server isEqual:@"127.0.0.1"]) v = @"PORT";
			[a addObject:[NSString stringWithFormat:@"%@=%@", k, v]];
		}
		[lines addObject:[a componentsJoinedByString:@" | "]];
	}
	[lines sortUsingSelector:@selector(compare:)];
	P(@"items %@: status %d, %lu\n%@", title, (int)e, (unsigned long)lines.count, [lines componentsJoinedByString:@"\n"]);
	if (found) CFRelease(found);
}

static void wipe(NSString *server)
{
	NSDictionary *q = @{(id)kSecClass: (id)kSecClassInternetPassword, (id)kSecAttrServer: server, (id)kSecAttrSynchronizable: (id)kSecAttrSynchronizableAny};
	while (!SecItemDelete((__bridge CFDictionaryRef)q))
		;
}

static NSURLProtectionSpace *kspace(NSString *protocol, NSString *realm, NSString *method)
{
	return [[C(@"NSURLProtectionSpace") alloc] initWithHost:KHOST port:12345 protocol:protocol realm:realm authenticationMethod:method];
}

static NSString *who(NSURLCredential *c)
{
	return c ? [NSString stringWithFormat:@"%@/%@/%lu has %d", c.user, c.password, (unsigned long)c.persistence, c.hasPassword] : @"(none)";
}

static void stored2(NSString *title)
{
	NSURLCredentialStorage *st = [C(@"NSURLCredentialStorage") sharedCredentialStorage];
	NSArray *spaces = @[kspace(@"http", @"r1", NSURLAuthenticationMethodHTTPBasic), kspace(@"https", @"r2", NSURLAuthenticationMethodHTTPDigest), kspace(@"http", @"r1", NSURLAuthenticationMethodDefault),
		kspace(@"http", @"other", NSURLAuthenticationMethodHTTPBasic), kspace(@"http", nil, NSURLAuthenticationMethodDefault),
		[[C(@"NSURLProtectionSpace") alloc] initWithProxyHost:KHOST port:8080 type:NSURLProtectionSpaceHTTPProxy realm:@"pr" authenticationMethod:NSURLAuthenticationMethodHTTPBasic],
		kspace(@"http", @"added", NSURLAuthenticationMethodHTTPBasic)];
	P(@"-- %@", title);
	int i = 0;
	for (NSURLProtectionSpace *sp in spaces) {
		NSDictionary *d = [st credentialsForProtectionSpace:sp];
		NSMutableArray *a = [NSMutableArray array];
		for (NSString *u in [d.allKeys sortedArrayUsingSelector:@selector(compare:)])
			[a addObject:who(d[u])];
		P(@"space %d: %@ default %@", i++, a.count ? [a componentsJoinedByString:@" "] : @"(none)", who([st defaultCredentialForProtectionSpace:sp]));
	}
	NSMutableArray *a = [NSMutableArray array];
	for (NSURLProtectionSpace *sp in st.allCredentials)
		if ([sp.host isEqual:KHOST])
			[a addObject:[NSString stringWithFormat:@"%@ %ld %@ %@ %@ %@: %@", sp.host, (long)sp.port, sp.protocol, sp.realm, sp.authenticationMethod, sp.proxyType,
				[[st.allCredentials[sp] allKeys] componentsJoinedByString:@","]]];
	[a sortUsingSelector:@selector(compare:)];
	P(@"all %@", [a componentsJoinedByString:@"; "]);
}

static void keychain(void)
{
	NSURLCredentialStorage *st = [C(@"NSURLCredentialStorage") sharedCredentialStorage];
	wipe(KHOST);
	NSURLProtectionSpace *basic = kspace(@"http", @"r1", NSURLAuthenticationMethodHTTPBasic);
	stored2(@"empty");
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"alice" password:@"one" persistence:NSURLCredentialPersistencePermanent] forProtectionSpace:basic];
	[NSThread sleepForTimeInterval:0.5];
	items(@"alice", KHOST);
	stored2(@"alice");
	[st setDefaultCredential:[C(@"NSURLCredential") credentialWithUser:@"bob" password:@"two" persistence:NSURLCredentialPersistencePermanent] forProtectionSpace:basic];
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"carol" password:@"three" persistence:NSURLCredentialPersistenceForSession] forProtectionSpace:basic];
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"dave" password:@"four" persistence:NSURLCredentialPersistencePermanent] forProtectionSpace:kspace(@"https", @"r2", NSURLAuthenticationMethodHTTPDigest)];
	[st setDefaultCredential:[C(@"NSURLCredential") credentialWithUser:@"erin" password:@"five" persistence:NSURLCredentialPersistencePermanent]
		forProtectionSpace:[[C(@"NSURLProtectionSpace") alloc] initWithProxyHost:KHOST port:8080 type:NSURLProtectionSpaceHTTPProxy realm:@"pr" authenticationMethod:NSURLAuthenticationMethodHTTPBasic]];
	[NSThread sleepForTimeInterval:0.5];
	items(@"all", KHOST);
	stored2(@"all");
	/* only for the session, in a space the keychain has nothing of */
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"gus" password:@"seven" persistence:NSURLCredentialPersistenceForSession] forProtectionSpace:kspace(@"http", @"other", NSURLAuthenticationMethodHTTPBasic)];
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"hal" password:@"eight" persistence:NSURLCredentialPersistencePermanent] forProtectionSpace:kspace(@"http", @"digest", NSURLAuthenticationMethodHTTPDigest)];
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"ida" password:@"nine" persistence:NSURLCredentialPersistenceSynchronizable] forProtectionSpace:kspace(@"http", @"sync", NSURLAuthenticationMethodHTMLForm)];
	[NSThread sleepForTimeInterval:0.5];
	items(@"more", KHOST);
	stored2(@"more");
	/* a new password for a user there is */
	[st setCredential:[C(@"NSURLCredential") credentialWithUser:@"alice" password:@"new" persistence:NSURLCredentialPersistencePermanent] forProtectionSpace:basic];
	[NSThread sleepForTimeInterval:0.5];
	items(@"changed", KHOST);
}

static void keyread(void)
{
	NSURLCredentialStorage *st = [C(@"NSURLCredentialStorage") sharedCredentialStorage];
	NSURLProtectionSpace *basic = kspace(@"http", @"r1", NSURLAuthenticationMethodHTTPBasic);
	stored2(@"another process");
	/* an item a program made itself */
	NSDictionary *add = @{(id)kSecClass: (id)kSecClassInternetPassword, (id)kSecAttrServer: KHOST, (id)kSecAttrPort: @12345, (id)kSecAttrProtocol: (id)kSecAttrProtocolHTTP,
		(id)kSecAttrAuthenticationType: (id)kSecAttrAuthenticationTypeHTTPBasic, (id)kSecAttrSecurityDomain: @"added", (id)kSecAttrAccount: @"frank",
		(id)kSecValueData: [@"six" dataUsingEncoding:NSUTF8StringEncoding]};
	P(@"add %d", (int)SecItemAdd((__bridge CFDictionaryRef)add, NULL));
	stored2(@"added");
	NSDictionary *d = [st credentialsForProtectionSpace:basic];
	if (d[@"alice"]) [st removeCredential:d[@"alice"] forProtectionSpace:basic];
	[NSThread sleepForTimeInterval:0.5];
	items(@"alice removed", KHOST);
	stored2(@"alice removed");
	for (NSURLProtectionSpace *sp in st.allCredentials)
		if ([sp.host isEqual:KHOST])
			for (NSURLCredential *c in [st.allCredentials[sp] allValues])
				[st removeCredential:c forProtectionSpace:sp];
	[NSThread sleepForTimeInterval:0.5];
	items(@"all removed", KHOST);
	wipe(KHOST);

	/* a password a delegate has kept permanently, and the next session */
	wipe(@"127.0.0.1");
	Asked *a = [Asked new];
	a.done = dispatch_semaphore_create(0);
	a.answers = @[@"alice:secret:2"];
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") defaultSessionConfiguration];
	c.URLCache = nil;
	get([C(@"NSURLSession") sessionWithConfiguration:c delegate:a delegateQueue:nil], a, @"/basic");
	[NSThread sleepForTimeInterval:0.5];
	items(@"from a challenge", @"127.0.0.1");
	a.answers = @[];
	a.next = 0;
	get([C(@"NSURLSession") sessionWithConfiguration:c delegate:a delegateQueue:nil], a, @"/basic");
	wipe(@"127.0.0.1");
}

/* ---- NSURLDownload ---- */
@interface Down : NSObject
@property (strong) NSString *directory, *destination, *how;
@property BOOL over, overwrite, refuse;
@property long long got;
@property (strong) NSURLDownload *download;
@end
@implementation Down
- (NSString *)clean:(NSString *)s { return [s stringByReplacingOccurrencesOfString:self.directory withString:@"DIR"]; }
- (void)downloadDidBegin:(NSURLDownload *)d { P(@"didBegin main %d", NSThread.isMainThread); }
- (NSURLRequest *)download:(NSURLDownload *)d willSendRequest:(NSURLRequest *)q redirectResponse:(NSURLResponse *)r
{
	P(@"willSendRequest %@ after %ld", q.URL.path, (long)((NSHTTPURLResponse *)r).statusCode);
	return self.refuse && r ? nil : q;
}
- (void)download:(NSURLDownload *)d didReceiveResponse:(NSURLResponse *)r
{
	P(@"didReceiveResponse %@ %lld %@ %@", r.URL.isFileURL ? r.URL.lastPathComponent : r.URL.path, r.expectedContentLength, r.MIMEType, r.suggestedFilename);
}
- (BOOL)download:(NSURLDownload *)d shouldDecodeSourceDataOfMIMEType:(NSString *)t { P(@"shouldDecode %@", t); return YES; }
- (void)download:(NSURLDownload *)d decideDestinationWithSuggestedFilename:(NSString *)n
{
	P(@"decideDestination %@", n);
	if ([self.how isEqual:@"never"]) return;
	self.destination = [self.directory stringByAppendingPathComponent:n];
	[d setDestination:self.destination allowOverwrite:self.overwrite];
}
- (void)download:(NSURLDownload *)d didCreateDestination:(NSString *)path { P(@"didCreateDestination %@", [path hasPrefix:self.directory] ? [self clean:path] : @"a temporary file"); self.destination = path; }
- (void)download:(NSURLDownload *)d didReceiveDataOfLength:(NSUInteger)n
{
	if (!self.got) P(@"didReceiveData %d", n > 0);
	self.got += n;
}
- (void)downloadDidFinish:(NSURLDownload *)d
{
	P(@"didFinish received %lld file %lu request %@", self.got, (unsigned long)[NSData dataWithContentsOfFile:self.destination].length, d.request.URL.lastPathComponent);
	self.over = YES;
}
- (void)download:(NSURLDownload *)d didFailWithError:(NSError *)e
{
	P(@"didFailWithError %@ %ld keys %@", e.domain, (long)e.code, [[e.userInfo.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
	self.over = YES;
}
@end

static Down *downloaded(NSString *title, NSString *dir, NSString *url, NSString *how, BOOL overwrite, BOOL refuse)
{
	Down *d = [Down new];
	d.directory = dir;
	d.how = how;
	d.overwrite = overwrite;
	d.refuse = refuse;
	P(@"== %@", title);
	d.download = [[C(@"NSURLDownload") alloc] initWithRequest:[C(@"NSURLRequest") requestWithURL:U(url)] delegate:d];
	P(@"made deletes %d resume %lu", d.download.deletesFileUponFailure, (unsigned long)d.download.resumeData.length);
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:[how isEqual:@"cancel"] || [how isEqual:@"keep"] ? 1.5 : 10];
	while (!d.over && until.timeIntervalSinceNow > 0)
		[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	if ([how isEqual:@"cancel"] || [how isEqual:@"keep"]) {
		if ([how isEqual:@"keep"]) [d.download setDeletesFileUponFailure:NO];
		[d.download cancel];
		[NSThread sleepForTimeInterval:0.5];
		P(@"cancelled: file %d over %d resume %d", [NSFileManager.defaultManager fileExistsAtPath:d.destination ?: @"/nonexistent"], d.over, d.download.resumeData.length > 0);
	}
	return d;
}

static void download(void)
{
	NSString *dir = [[NSTemporaryDirectory() stringByAppendingPathComponent:@"urltest-download"] stringByResolvingSymlinksInPath];
	[NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
	[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	downloaded(@"large", dir, @"/large", @"", NO, NO);
	downloaded(@"the same name again", dir, @"/large", @"", NO, NO);
	downloaded(@"overwrite", dir, @"/large", @"", YES, NO);
	downloaded(@"redirect", dir, @"/redirect", @"", NO, NO);
	downloaded(@"redirect refused", dir, @"/redirect", @"", NO, YES);
	downloaded(@"gzip", dir, @"/gzip", @"", NO, NO);
	downloaded(@"404", dir, @"/status/404", @"", NO, NO);
	downloaded(@"no server", dir, @"http://127.0.0.1:1/x", @"", NO, NO);
	downloaded(@"data", dir, @"data:text/plain,abc", @"", NO, NO);
	downloaded(@"password wanted", dir, @"/basic", @"", NO, NO);
	downloaded(@"no destination", dir, @"/hello", @"never", NO, NO);
	downloaded(@"cancel while waiting", dir, @"/slow", @"cancel", NO, NO);
	downloaded(@"cut off", dir, @"/cut", @"", NO, NO);
	downloaded(@"cancel in the middle", dir, @"/half", @"cancel", NO, NO);
	downloaded(@"cancel, file kept", dir, @"/half", @"keep", NO, NO);
	NSArray *left = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
	P(@"left: %@", [left componentsJoinedByString:@", "]);
	for (NSString *m in @[@"text/html", @"application/gzip", @"application/x-gzip", @"application/macbinary", @"application/mac-binhex40"])
		P(@"can resume decoded %@ %d", m, [C(@"NSURLDownload") canResumeDownloadDecodedWithEncodingMIMEType:m]);
	[NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
}

/* ---- the body as it arrives ---- */
@interface Streamed : NSObject <NSURLSessionDataDelegate, NSURLSessionDownloadDelegate>
@property (strong) dispatch_semaphore_t done;
@property BOOL over;
@property int responses;
@end
@implementation Streamed
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))h
{
	P(@"response %ld %lld over %d received %lld", (long)((NSHTTPURLResponse *)r).statusCode, r.expectedContentLength, self.over, t.countOfBytesReceived);
	h(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d
{
	P(@"data %lu state %ld received %d", (unsigned long)d.length, (long)t.state, t.countOfBytesReceived > 0);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	self.over = YES;
	P(@"complete %ld received %lld expected %lld", (long)e.code, t.countOfBytesReceived, t.countOfBytesExpectedToReceive);
	dispatch_semaphore_signal(self.done);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didWriteData:(int64_t)n totalBytesWritten:(int64_t)all totalBytesExpectedToWrite:(int64_t)e
{
	P(@"wrote %lld of %lld, %lld", n, e, all);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)u
{
	P(@"finished %lu bytes", (unsigned long)[NSData dataWithContentsOfURL:u].length);
}
@end

static void stream(void)
{
	Streamed *d = [Streamed new];
	d.done = dispatch_semaphore_create(0);
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:d delegateQueue:nil];
	for (NSString *p in @[@"/trickle", @"/trickle-gzip", @"/trickle-length"]) {
		for (int download = 0; download < 2; download++) {
			d.over = NO;
			P(@"== %@ %@", download ? @"download" : @"data", p);
			[download ? (NSURLSessionTask *)[s downloadTaskWithURL:U(p)] : [s dataTaskWithURL:U(p)] resume];
			dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
		}
		P(@"== handler %@", p);
		fetch([C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration]], [C(@"NSURLRequest") requestWithURL:U(p)]);
	}
	for (NSString *p in @[@"/gzip", @"/deflate", @"/hello"]) {
		d.over = NO;
		P(@"== whole %@", p);
		[[s dataTaskWithURL:U(p)] resume];
		dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	}
	P(@"== cancelled while the body comes");
	d.over = NO;
	NSURLSessionDataTask *t = [s dataTaskWithURL:U(@"/trickle")];
	[t resume];
	[NSThread sleepForTimeInterval:1.2];
	[t cancel];
	dispatch_semaphore_wait(d.done, DISPATCH_TIME_FOREVER);
	[s invalidateAndCancel];
}

/* ---- the private functions programs of macOS import */
static void *priv(const char *name)
{
	static void *system;
	if (!system)
		system = dlopen("/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork", RTLD_NOW);
	void *f = dlsym(ours ? RTLD_MAIN_ONLY : system, name);
	/* a run without CFN_OBJECTS has our classes over the system's C layer */
	if (!f)
		f = dlsym(system, name);
	if (!f) { printf("no function %s\n", name); exit(1); }
	return f;
}

static void private(void)
{
	Boolean (*safe)(id) = priv("_CFN_isSafeRequestForBackgroundDownload");
	NSString *(*fragment)(id, NSString *) = priv("destinationURLFragment");
	long long (*size)(id) = priv("estimatedPropertyListSize");
	for (NSString *u in @[@"http://a.example/x", @"HTTPS://a.example/", @"ftp://a.example/", @"file:///tmp/x", @"data:,a"]) {
		NSURLRequest *r = [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:u]];
		P(@"safe %d fragment %@ %@", safe(r), fragment(r, @"prefix"), fragment(r, @""));
	}
	P(@"size %lld %lld %lld %lld", size(@"abc"), size([NSData dataWithBytes:"12345" length:5]), size(@7), size([NSDate date]));
	P(@"size %lld %lld %lld %lld %lld", size(@[@"ab", @[@1, @"c"]]), size(@{@"key": @"value", @"k": @{}}), size([NSSet setWithObject:@"abc"]), size([NSNull null]), size(nil));

	NSMutableURLRequest *m = [C(@"NSMutableURLRequest") requestWithURL:U(@"/private")];
	void (*pipeline)(id, Boolean, Boolean) = priv("CFURLRequestSetShouldPipelineHTTP");
	pipeline(m, 1, 0);
	P(@"pipelining %d", m.HTTPShouldUsePipelining);
	void (*property)(id, NSString *, id) = priv("_CFURLRequestSetProtocolProperty");
	property(m, @"mine", @"value");
	property(m, @"_kCFHTTPCookiePolicyPropertySiteForCookies", [NSURL URLWithString:@"http://site.example/"]);
	P(@"property %@ %@", [C(@"NSURLProtocol") propertyForKey:@"mine" inRequest:m], [C(@"NSURLProtocol") propertyForKey:@"_kCFHTTPCookiePolicyPropertySiteForCookies" inRequest:m]);
	property(m, @"mine", nil);
	P(@"property %@", [C(@"NSURLProtocol") propertyForKey:@"mine" inRequest:m]);
	void (*types)(id, uint64_t) = priv("_CFURLRequestSetAllowedProtocolTypes");
	void (*probe)(id, Boolean) = priv("_CFURLRequestSetShouldSkipPipelineProbe");
	void (*nonidempotent)(id, Boolean) = priv("_CFURLRequestSetShouldPipelineNonIdempotentHTTP");
	types(m, 1); probe(m, 1); nonidempotent(m, 1);
	P(@"still %@ %@", m.HTTPMethod, m.URL.path);

	CFDataRef (*peer)(id) = priv("CFURLResponseCopyPeerAddress");
	CFTypeRef (*message)(id) = priv("CFURLResponseGetHTTPResponse");
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	NSURLSession *s = fresh_(0);
	[[s dataTaskWithURL:U(@"/conn/a") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		NSData *address = CFBridgingRelease(peer(r));
		const struct sockaddr_in *a = address.bytes;
		P(@"peer %lu bytes family %d address %08x port ok %d", (unsigned long)address.length, a ? a->sin_family : -1, a ? ntohl(a->sin_addr.s_addr) : 0, a && ntohs(a->sin_port) == U(@"/").port.intValue);
		CFTypeRef h = message(r);
		CFIndex (*status)(CFTypeRef) = priv("CFHTTPMessageGetResponseStatusCode");
		CFStringRef (*header)(CFTypeRef, CFStringRef) = priv("CFHTTPMessageCopyHeaderFieldValue");
		P(@"message %d status %ld length %@", h != NULL, h ? status(h) : 0, h ? CFBridgingRelease(header(h, CFSTR("content-length"))) : nil);
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	NSURLResponse *plain = [[C(@"NSURLResponse") alloc] initWithURL:U(@"/x") MIMEType:@"text/plain" expectedContentLength:1 textEncodingName:nil];
	CFDataRef none = peer(plain);
	P(@"plain peer %d", none != NULL);

	CFTypeRef (*fromName)(CFAllocatorRef, NSString *) = priv("_CFNetServiceCreateFromServiceName");
	CFTypeRef (*fromURL)(CFAllocatorRef, NSURL *) = priv("_CFNetServiceCreateFromURL");
	/* the object is the implementation's own, so are the functions that read it */
	NSString *(*getName)(CFTypeRef) = priv("CFNetServiceGetName"), *(*getType)(CFTypeRef) = priv("CFNetServiceGetType"), *(*getDomain)(CFTypeRef) = priv("CFNetServiceGetDomain");
	SInt32 (*getPort)(CFTypeRef) = priv("CFNetServiceGetPortNumber");
	for (NSString *n in @[@"Printer._ipp._tcp.local.", @"A\\.B\\032C._http._tcp.local", @"x._ftp._tcp.", @"x._ftp._tcp", @"nothing", @"_http._tcp.local.", @"a.b.c.d", @""]) {
		CFTypeRef v = fromName(NULL, n);
		if (!v) { P(@"service of %@: none", n); continue; }
		P(@"service of %@: name %@ type %@ domain %@ port %d", n, getName(v), getType(v), getDomain(v), (int)getPort(v));
		CFRelease(v);
	}
	for (NSString *u in @[@"ipp://Printer._ipp._tcp.local./queue", @"http://example.com/", @"file:///x"]) {
		CFTypeRef v = fromURL(NULL, [NSURL URLWithString:u]);
		if (!v) { P(@"service of %@: none", u); continue; }
		P(@"service of %@: name %@ type %@ domain %@", u, getName(v), getType(v), getDomain(v));
		CFRelease(v);
	}

	CFTypeRef (*storage)(CFAllocatorRef, NSURL *, CFTypeRef) = priv("CFHTTPCookieStorageCreateFromFile");
	void (*schedule)(CFTypeRef, CFRunLoopRef, CFStringRef) = priv("CFHTTPCookieStorageScheduleWithRunLoop");
	NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"private-%d.binarycookies", ours]]];
	CFTypeRef j = storage(NULL, file, NULL);
	schedule(j, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	P(@"storage %d", j != NULL);
}

/* ---- the C interface of requests, responses, cookie storages, caches and storage sessions */
#define F(ret, name, ...) ret (*name)(__VA_ARGS__) = priv(#name)
static NSString *headerLine(NSDictionary *d) { return d.count ? dictLine(d) : (d ? @"empty" : @"none"); }

static void cfurl(void)
{
	F(CFTypeRef, CFHTTPMessageCreateResponse, CFAllocatorRef, CFIndex, CFStringRef, CFStringRef);
	F(void, CFHTTPMessageSetHeaderFieldValue, CFTypeRef, CFStringRef, CFStringRef);
	F(CFStringRef, CFHTTPMessageCopyRequestMethod, CFTypeRef);
	F(CFURLRef, CFHTTPMessageCopyRequestURL, CFTypeRef);
	F(CFDictionaryRef, CFHTTPMessageCopyAllHeaderFields, CFTypeRef);
	F(CFDataRef, CFHTTPMessageCopyBody, CFTypeRef);
	F(CFTypeRef, CFURLRequestCreate, CFAllocatorRef, NSURL *, CFIndex, double, NSURL *);
	F(CFTypeRef, CFURLRequestCreateMutable, CFAllocatorRef, NSURL *, CFIndex, double, NSURL *);
	F(CFTypeRef, CFURLRequestCreateCopy, CFAllocatorRef, CFTypeRef);
	F(CFTypeRef, CFURLRequestCreateMutableCopy, CFAllocatorRef, CFTypeRef);
	F(CFURLRef, CFURLRequestGetURL, CFTypeRef);
	F(CFDictionaryRef, CFURLRequestCopyAllHTTPHeaderFields, CFTypeRef);
	F(void, CFURLRequestSetHTTPHeaderFieldValue, CFTypeRef, NSString *, NSString *);
	F(void, CFURLRequestAppendHTTPHeaderFieldValue, CFTypeRef, NSString *, NSString *);
	F(void, CFURLRequestSetMultipleHTTPHeaderFields, CFTypeRef, NSDictionary *);
	F(void, CFURLRequestSetHTTPRequestMethod, CFTypeRef, NSString *);
	F(void, CFURLRequestSetHTTPRequestBody, CFTypeRef, NSData *);
	F(CFTypeRef, CFURLRequestCopyHTTPRequest, CFTypeRef);
	F(CFIndex, CFURLRequestGetRequestPriority, CFTypeRef);
	F(void, CFURLRequestSetRequestPriority, CFTypeRef, CFIndex);
	F(CFDictionaryRef, CFURLRequestGetProxySettings, CFTypeRef);
	F(void, CFURLRequestSetProxySettings, CFTypeRef, NSDictionary *);
	F(CFDictionaryRef, CFURLRequestGetSSLProperties, CFTypeRef);
	F(void, CFURLRequestSetSSLProperties, CFTypeRef, NSDictionary *);

	NSURL *url = U(@"http://example.com/a");
	CFTypeRef r = CFURLRequestCreate(NULL, url, 1, 7, U(@"http://main.example/"));
	NSURLRequest *o = (__bridge NSURLRequest *)r;
	P(@"create %@ %lu %g %@ %@ mutable %d", CFURLRequestGetURL(r), (unsigned long)o.cachePolicy, o.timeoutInterval, o.mainDocumentURL, o.HTTPMethod, [o isKindOfClass:C(@"NSMutableURLRequest")]);
	P(@"headers %@ priority %ld proxy %d ssl %d", headerLine(CFBridgingRelease(CFURLRequestCopyAllHTTPHeaderFields(r))), (long)CFURLRequestGetRequestPriority(r),
		CFURLRequestGetProxySettings(r) != NULL, CFURLRequestGetSSLProperties(r) != NULL);
	CFTypeRef m = CFURLRequestCreateMutableCopy(NULL, r);
	CFURLRequestSetHTTPHeaderFieldValue(m, @"x-one", @"1");
	CFURLRequestAppendHTTPHeaderFieldValue(m, @"X-One", @"2");
	CFURLRequestSetMultipleHTTPHeaderFields(m, @{@"accept": @"a/b", @"X-Two": @"2"});
	CFURLRequestSetHTTPRequestMethod(m, @"PUT");
	CFURLRequestSetHTTPRequestBody(m, [@"body" dataUsingEncoding:NSUTF8StringEncoding]);
	CFURLRequestSetRequestPriority(m, 3);
	CFURLRequestSetProxySettings(m, @{@"p": @1});
	CFURLRequestSetSSLProperties(m, @{@"s": @2});
	NSURLRequest *om = (__bridge NSURLRequest *)m;
	P(@"headers %@", headerLine(CFBridgingRelease(CFURLRequestCopyAllHTTPHeaderFields(m))));
	P(@"method %@ body %lu priority %ld proxy %@ ssl %@", om.HTTPMethod, (unsigned long)om.HTTPBody.length, (long)CFURLRequestGetRequestPriority(m),
		[(__bridge NSDictionary *)CFURLRequestGetProxySettings(m) description].length ? @"set" : @"none", CFURLRequestGetSSLProperties(m) ? @"set" : @"none");
	CFTypeRef c = CFURLRequestCreateCopy(NULL, m);
	P(@"copy %@ %ld", ((__bridge NSURLRequest *)c).HTTPMethod, (long)CFURLRequestGetRequestPriority(c));
	CFTypeRef h = CFURLRequestCopyHTTPRequest(m);
	P(@"message %@ %@ %@ body %lu", h ? CFBridgingRelease(CFHTTPMessageCopyRequestMethod(h)) : nil, h ? CFBridgingRelease(CFHTTPMessageCopyRequestURL(h)) : nil,
		h ? headerLine(CFBridgingRelease(CFHTTPMessageCopyAllHeaderFields(h))) : nil, h ? (unsigned long)[CFBridgingRelease(CFHTTPMessageCopyBody(h)) length] : 0);
	CFTypeRef e = CFURLRequestCreateMutable(NULL, url, 0, 60, NULL);
	P(@"create mutable %@ %g", ((__bridge NSURLRequest *)e).HTTPMethod, ((__bridge NSURLRequest *)e).timeoutInterval);

	F(CFTypeRef, CFURLResponseCreate, CFAllocatorRef, NSURL *, NSString *, int64_t, NSString *, CFIndex);
	F(CFTypeRef, CFURLResponseCreateWithHTTPResponse, CFAllocatorRef, NSURL *, CFTypeRef, CFIndex);
	F(CFURLRef, CFURLResponseGetURL, CFTypeRef);
	F(NSString *, CFURLResponseGetMIMEType, CFTypeRef);
	F(void, CFURLResponseSetMIMEType, CFTypeRef, NSString *);
	F(CFTypeID, CFURLResponseGetTypeID, void);
	CFTypeRef a = CFURLResponseCreate(NULL, url, @"text/x", 12, @"utf-8", 0);
	NSURLResponse *oa = (__bridge NSURLResponse *)a;
	P(@"response %@ %@ %lld %@ type %d", CFURLResponseGetURL(a), CFURLResponseGetMIMEType(a), oa.expectedContentLength, oa.textEncodingName, CFGetTypeID(a) == CFURLResponseGetTypeID());
	CFURLResponseSetMIMEType(a, @"image/png");
	P(@"mime %@ %@", CFURLResponseGetMIMEType(a), oa.MIMEType);
	CFTypeRef reply = CFHTTPMessageCreateResponse(NULL, 404, NULL, kCFHTTPVersion1_1);
	CFHTTPMessageSetHeaderFieldValue(reply, CFSTR("content-type"), CFSTR("text/html; charset=latin1"));
	CFHTTPMessageSetHeaderFieldValue(reply, CFSTR("Content-Length"), CFSTR("5"));
	CFTypeRef b = CFURLResponseCreateWithHTTPResponse(NULL, url, reply, 0);
	NSHTTPURLResponse *ob = (__bridge NSHTTPURLResponse *)b;
	P(@"http %ld %@ %@ %lld %@ type %d", (long)ob.statusCode, ob.MIMEType, ob.textEncodingName, ob.expectedContentLength, headerLine(ob.allHeaderFields), CFGetTypeID(b) == CFURLResponseGetTypeID());

	F(CFTypeRef, _CFURLStorageSessionCreate, CFAllocatorRef, NSString *, NSDictionary *);
	F(CFTypeRef, _CFURLStorageSessionCopyCookieStorage, CFAllocatorRef, CFTypeRef);
	F(CFTypeRef, _CFURLStorageSessionCopyCache, CFAllocatorRef, CFTypeRef);
	F(CFTypeRef, CFHTTPCookieCreateWithProperties, CFAllocatorRef, NSDictionary *);
	F(CFIndex, CFHTTPCookieStorageGetCookieAcceptPolicy, CFTypeRef);
	F(void, CFHTTPCookieStorageSetCookieAcceptPolicy, CFTypeRef, int);
	F(CFArrayRef, CFHTTPCookieStorageCopyCookies, CFTypeRef);
	F(CFArrayRef, CFHTTPCookieStorageCopyCookiesForURL, CFTypeRef, NSURL *, Boolean);
	F(void, CFHTTPCookieStorageSetCookie, CFTypeRef, CFTypeRef);
	F(void, CFHTTPCookieStorageDeleteCookie, CFTypeRef, CFTypeRef);
	F(void, CFHTTPCookieStorageDeleteAllCookies, CFTypeRef);
	F(CFTypeRef, _CFHTTPCookieStorageGetDefault, CFAllocatorRef);
	F(CFTypeRef, CFURLRequestCopyHTTPCookieStorage, CFTypeRef);
	F(void, CFURLRequestSetHTTPCookieStorage, CFTypeRef, CFTypeRef);
	F(void, _CFURLRequestSetStorageSession, CFTypeRef, CFTypeRef);
	CFTypeRef session = _CFURLStorageSessionCreate(NULL, ours ? @"cfurl.ours" : @"cfurl.system", nil);
	CFTypeRef jar = _CFURLStorageSessionCopyCookieStorage(NULL, session);
	P(@"session %d jar %d policy %ld", session != NULL, jar != NULL, jar ? (long)CFHTTPCookieStorageGetCookieAcceptPolicy(jar) : 0);
	CFHTTPCookieStorageDeleteAllCookies(jar);
	CFTypeRef k = CFHTTPCookieCreateWithProperties(NULL, @{NSHTTPCookieName: @"n", NSHTTPCookieValue: @"v", NSHTTPCookieDomain: @"example.com", NSHTTPCookiePath: @"/"});
	CFTypeRef k2 = CFHTTPCookieCreateWithProperties(NULL, @{NSHTTPCookieName: @"s", NSHTTPCookieValue: @"w", NSHTTPCookieDomain: @"example.com", NSHTTPCookiePath: @"/", NSHTTPCookieSecure: @YES});
	P(@"cookie %d %d %d", k != NULL, k2 != NULL, CFHTTPCookieCreateWithProperties(NULL, @{NSHTTPCookieName: @"n"}) != NULL);
	CFHTTPCookieStorageSetCookie(jar, k);
	CFHTTPCookieStorageSetCookie(jar, k2);
	NSArray *all = CFBridgingRelease(CFHTTPCookieStorageCopyCookies(jar));
	NSArray *open = CFBridgingRelease(CFHTTPCookieStorageCopyCookiesForURL(jar, U(@"http://example.com/x"), 0));
	NSArray *secure = CFBridgingRelease(CFHTTPCookieStorageCopyCookiesForURL(jar, U(@"http://example.com/x"), 1));
	NSArray *tls = CFBridgingRelease(CFHTTPCookieStorageCopyCookiesForURL(jar, U(@"https://example.com/x"), 0));
	P(@"stored %lu for http %lu with secure %lu for https %lu", (unsigned long)all.count, (unsigned long)open.count, (unsigned long)secure.count, (unsigned long)tls.count);
	CFHTTPCookieStorageDeleteCookie(jar, k);
	P(@"left %lu", (unsigned long)[CFBridgingRelease(CFHTTPCookieStorageCopyCookies(jar)) count]);
	CFHTTPCookieStorageDeleteAllCookies(jar);
	P(@"left %lu", (unsigned long)[CFBridgingRelease(CFHTTPCookieStorageCopyCookies(jar)) count]);
	CFHTTPCookieStorageSetCookieAcceptPolicy(jar, 1);
	CFHTTPCookieStorageSetCookie(jar, k);
	P(@"policy %ld stored %lu", (long)CFHTTPCookieStorageGetCookieAcceptPolicy(jar), (unsigned long)[CFBridgingRelease(CFHTTPCookieStorageCopyCookies(jar)) count]);
	CFHTTPCookieStorageSetCookieAcceptPolicy(jar, 2);
	CFTypeRef d = _CFHTTPCookieStorageGetDefault(NULL);
	P(@"default %d", d != NULL);
	CFTypeRef none = CFURLRequestCopyHTTPCookieStorage(e);
	CFURLRequestSetHTTPCookieStorage(e, jar);
	CFTypeRef set = CFURLRequestCopyHTTPCookieStorage(e);
	_CFURLRequestSetStorageSession(m, session);
	CFTypeRef via = CFURLRequestCopyHTTPCookieStorage(m);
	P(@"request storage %d %d %d", none != NULL, set == jar, via != NULL);

	F(CFTypeRef, CFURLCacheCopySharedURLCache, void);
	F(CFIndex, CFURLCacheMemoryCapacity, CFTypeRef);
	F(void, CFURLCacheSetMemoryCapacity, CFTypeRef, CFIndex);
	F(void, CFURLCacheSetDiskCapacity, CFTypeRef, CFIndex);
	F(void, CFURLCacheRemoveAllCachedResponses, CFTypeRef);
	F(CFTypeRef, CFURLCacheCopyResponseForRequest, CFTypeRef, CFTypeRef);
	F(CFIndex, CFCachedURLResponseGetStoragePolicy, CFTypeRef);
	F(CFTypeRef, CFCachedURLResponseGetWrappedResponse, CFTypeRef);
	CFTypeRef cache = CFURLCacheCopySharedURLCache();
	NSURLCache *oc = [C(@"NSURLCache") sharedURLCache];
	P(@"shared %d capacity %ld", cache != NULL, (long)CFURLCacheMemoryCapacity(cache));
	CFURLCacheSetMemoryCapacity(cache, 100000);
	CFURLCacheSetDiskCapacity(cache, 200000);
	P(@"capacity %ld %lu %lu", (long)CFURLCacheMemoryCapacity(cache), (unsigned long)oc.memoryCapacity, (unsigned long)oc.diskCapacity);
	NSURLRequest *q = [C(@"NSURLRequest") requestWithURL:url];
	NSCachedURLResponse *kept = [[C(@"NSCachedURLResponse") alloc] initWithResponse:(__bridge NSURLResponse *)b data:[@"x" dataUsingEncoding:NSUTF8StringEncoding]];
	[oc storeCachedResponse:kept forRequest:q];
	usleep(300000);
	CFTypeRef found = CFURLCacheCopyResponseForRequest(cache, (__bridge CFTypeRef)q);
	P(@"cached %d", found != NULL);
	if (found) {
		CFTypeRef wrapped = CFCachedURLResponseGetWrappedResponse(found);
		P(@"policy %ld wrapped %@", (long)CFCachedURLResponseGetStoragePolicy(found), wrapped ? (__bridge NSURL *)CFURLResponseGetURL(wrapped) : nil);
	}
	CFURLCacheRemoveAllCachedResponses(cache);
	usleep(300000);
	P(@"cached %d", CFURLCacheCopyResponseForRequest(cache, (__bridge CFTypeRef)q) != NULL);
}
#undef F

static NSString *textAt(NSString *path)
{
	__block NSString *text = nil;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[[[NSURLSession sharedSession] dataTaskWithURL:U(path) completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		text = [[NSString alloc] initWithData:d ?: [NSData data] encoding:NSUTF8StringEncoding];
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	return text;
}

/* ---- WebSocket tasks */
@interface Socket : NSObject <NSURLSessionWebSocketDelegate> {
@public
	dispatch_semaphore_t opened, done;
}
@end
@implementation Socket
- (instancetype)init
{
	if ((self = [super init])) {
		opened = dispatch_semaphore_create(0);
		done = dispatch_semaphore_create(0);
	}
	return self;
}
- (void)URLSession:(NSURLSession *)s webSocketTask:(NSURLSessionWebSocketTask *)t didOpenWithProtocol:(NSString *)protocol
{
	P(@"  open protocol %@ status %ld state %ld", protocol, (long)[(NSHTTPURLResponse *)t.response statusCode], (long)t.state);
	dispatch_semaphore_signal(opened);
}
- (void)URLSession:(NSURLSession *)s webSocketTask:(NSURLSessionWebSocketTask *)t didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason
{
	P(@"  closed code %ld reason %@", (long)code, reason);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	P(@"  complete %@ %ld state %ld", e.domain, (long)e.code, (long)t.state);
	dispatch_semaphore_signal(done);
}
@end

static long waitFor(dispatch_semaphore_t s) { return dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)); }

static void receive(NSURLSessionWebSocketTask *t)
{
	dispatch_semaphore_t got = dispatch_semaphore_create(0);
	[t receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *m, NSError *e) {
		if (m)
			P(@"  received type %ld %@ data %lu string %lu", (long)m.type, m.string.length < 60 ? m.string : @"(long)", (unsigned long)m.data.length, (unsigned long)m.string.length);
		else
			P(@"  receive error %@ %ld", e.domain, (long)e.code);
		dispatch_semaphore_signal(got);
	}];
	if (waitFor(got))
		P(@"  receive: nothing");
}

static void sendText(NSURLSessionWebSocketTask *t, NSString *text)
{
	dispatch_semaphore_t sent = dispatch_semaphore_create(0);
	[t sendMessage:[[C(@"NSURLSessionWebSocketMessage") alloc] initWithString:text] completionHandler:^(NSError *e) {
		P(@"  sent %@ %@ %ld", text.length < 60 ? text : @"(long)", e.domain, (long)e.code);
		dispatch_semaphore_signal(sent);
	}];
	if (waitFor(sent))
		P(@"  send: no answer");
}

static void socketCase(NSString *name, NSString *path, NSArray *protocols, void (^body)(NSURLSessionWebSocketTask *, Socket *))
{
	P(@"-- %@", name);
	Socket *d = [Socket new];
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:d delegateQueue:nil];
	NSURL *u = [NSURL URLWithString:[[base stringByReplacingOccurrencesOfString:@"http:" withString:@"ws:"] stringByAppendingString:path]];
	NSURLSessionWebSocketTask *t = protocols ? [s webSocketTaskWithURL:u protocols:protocols] : [s webSocketTaskWithURL:u];
	P(@"  before max %ld code %ld reason %@ state %ld", (long)t.maximumMessageSize, (long)t.closeCode, t.closeReason, (long)t.state);
	body(t, d);
	usleep(300000);
	P(@"  after code %ld reason %@ state %ld error %@ %ld", (long)t.closeCode, t.closeReason, (long)t.state, t.error.domain, (long)t.error.code);
	[s invalidateAndCancel];
	NSString *log = textAt(@"/wslog");
	/* on the GitHub runner the system's client often closes the connection before its close frame has left: these lines are compared on the 26.7.2 machine only */
	if (getenv("GITHUB_ACTIONS"))
		log = [[[log componentsSeparatedByString:@"\n"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *line, id b) {
			return ![line hasPrefix:@"eof"] && ![line hasPrefix:@"frame 8"];
		}]] componentsJoinedByString:@"\n"];
	P(@"  server:\n%@", log);
}

static void websocket(void)
{
	socketCase(@"echo", @"/ws/echo", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		waitFor(d->opened);
		sendText(t, @"hello");
		receive(t);
		dispatch_semaphore_t sent = dispatch_semaphore_create(0);
		[t sendMessage:[[C(@"NSURLSessionWebSocketMessage") alloc] initWithData:[@"bytes" dataUsingEncoding:NSUTF8StringEncoding]] completionHandler:^(NSError *e) {
			P(@"  sent data %@", e);
			dispatch_semaphore_signal(sent);
		}];
		waitFor(sent);
		receive(t);
		sendText(t, [@"" stringByPaddingToLength:200 withString:@"ab" startingAtIndex:0]);
		receive(t);
		sendText(t, [@"" stringByPaddingToLength:70000 withString:@"ab" startingAtIndex:0]);
		receive(t);
		sendText(t, @"frag");
		receive(t);
		sendText(t, @"ping");
		receive(t);
		dispatch_semaphore_t pong = dispatch_semaphore_create(0);
		[t sendPingWithPongReceiveHandler:^(NSError *e) {
			/* on the GitHub runner the pong races the end of the connection: compared on the 26.7.2 machine only */
			if (!getenv("GITHUB_ACTIONS"))
				P(@"  pong %@ %ld", e.domain, (long)e.code);
			dispatch_semaphore_signal(pong);
		}];
		waitFor(pong);
		[t cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:[@"done" dataUsingEncoding:NSUTF8StringEncoding]];
		waitFor(d->done);
		sendText(t, @"late");
		receive(t);
	});
	socketCase(@"before resume", @"/ws/early", @[@"one", @"two"], ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t sendMessage:[[C(@"NSURLSessionWebSocketMessage") alloc] initWithString:@"early"] completionHandler:^(NSError *e) { P(@"  early sent %@", e); }];
		[t resume];
		receive(t);
		[t cancel];
		waitFor(d->done);
	});
	socketCase(@"server closes", @"/ws/close", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		waitFor(d->opened);
		sendText(t, @"close:1001:going");
		receive(t);
		waitFor(d->done);
		sendText(t, @"late");
	});
	socketCase(@"server closes without code", @"/ws/close0", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		sendText(t, @"close:0:");
		receive(t);
		waitFor(d->done);
	});
	socketCase(@"dropped", @"/ws/drop", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		sendText(t, @"drop");
		receive(t);
		waitFor(d->done);
	});
	socketCase(@"too long", @"/ws/big", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		t.maximumMessageSize = 100;
		[t resume];
		sendText(t, @"big:100");
		receive(t);
		sendText(t, @"big:101");
		receive(t);
		waitFor(d->done);
	});
	socketCase(@"bad text", @"/ws/badtext", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		sendText(t, @"badtext");
		receive(t);
		waitFor(d->done);
	});
	socketCase(@"no upgrade", @"/hello", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		receive(t);
		waitFor(d->done);
		P(@"  status %ld", (long)[(NSHTTPURLResponse *)t.response statusCode]);
	});
	socketCase(@"bad accept", @"/wsbad", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		receive(t);
		waitFor(d->done);
	});
	socketCase(@"cancel with no reason", @"/ws/bare", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		waitFor(d->opened);
		[t cancelWithCloseCode:NSURLSessionWebSocketCloseCodeGoingAway reason:nil];
		P(@"  at once code %ld state %ld", (long)t.closeCode, (long)t.state);
		waitFor(d->done);
	});
	socketCase(@"deflate", @"/wsdeflate", nil, ^(NSURLSessionWebSocketTask *t, Socket *d) {
		[t resume];
		for (int i = 0; i < 2; i++) {
			sendText(t, [@"" stringByPaddingToLength:300 withString:@"ab" startingAtIndex:0]);
			receive(t);
		}
		[t cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
		waitFor(d->done);
	});
	P(@"-- message");
	NSURLSessionWebSocketMessage *m = [[C(@"NSURLSessionWebSocketMessage") alloc] initWithString:@"s"], *n = [[C(@"NSURLSessionWebSocketMessage") alloc] initWithData:[NSData data]];
	P(@"  %ld %@ %@ / %ld %@ %lu", (long)m.type, m.string, m.data, (long)n.type, n.string, (unsigned long)n.data.length);
}

static int tlsPort, proxyPort, socksPort;
/* ---- task metrics: which dates are there and in which order, and what does not depend on chance */
@interface Measured : NSObject <NSURLSessionDataDelegate> {
@public
	dispatch_semaphore_t done;
}
@end
@implementation Measured
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:c.protectionSpace.serverTrust]);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)m
{
	P(@"  metrics redirects %lu interval %d transactions %lu class %d", (unsigned long)m.redirectCount, m.taskInterval.duration > 0, (unsigned long)m.transactionMetrics.count,
		[m isKindOfClass:C(@"NSURLSessionTaskMetrics")]);
	for (NSURLSessionTaskTransactionMetrics *x in m.transactionMetrics) {
		P(@"  -- %@ %@ status %ld", x.request.HTTPMethod, x.request.URL.path, (long)[(NSHTTPURLResponse *)x.response statusCode]);
		NSDate *d[] = { x.fetchStartDate, x.domainLookupStartDate, x.domainLookupEndDate, x.connectStartDate, x.secureConnectionStartDate, x.secureConnectionEndDate,
			x.connectEndDate, x.requestStartDate, x.requestEndDate, x.responseStartDate, x.responseEndDate };
		NSMutableString *have = [NSMutableString string];
		NSDate *last = nil;
		int ordered = 1;
		for (int i = 0; i < 11; i++) {
			[have appendString:d[i] ? @"1" : @"0"];
			if (d[i] && last && [d[i] timeIntervalSinceDate:last] < 0)
				ordered = 0;
			if (d[i])
				last = d[i];
		}
		P(@"  dates %@ ordered %d", have, x.secureConnectionStartDate ? 1 : ordered);	/* macOS's own TLS dates are not in order */
		P(@"  protocol %@ proxy %d reused %d fetch %ld", x.networkProtocolName, x.isProxyConnection, x.isReusedConnection, (long)x.resourceFetchType);
		P(@"  sent header %d body %lld/%lld received header %d body %lld/%lld", x.countOfRequestHeaderBytesSent > 0, x.countOfRequestBodyBytesSent, x.countOfRequestBodyBytesBeforeEncoding,
			x.countOfResponseHeaderBytesReceived > 0, x.countOfResponseBodyBytesReceived, x.countOfResponseBodyBytesAfterDecoding);
		P(@"  addresses %@ port %d %@ tls %d cipher %d", x.localAddress ? @"local" : @"none", x.localPort.intValue > 0, x.remoteAddress, x.negotiatedTLSProtocolVersion.intValue,
			x.negotiatedTLSCipherSuite != nil);
		P(@"  cellular %d expensive %d constrained %d multipath %d", x.isCellular, x.isExpensive, x.isConstrained, x.isMultipath);
	}
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	P(@"  complete %@ %ld", e.domain, (long)e.code);
	dispatch_semaphore_signal(done);
}
@end

static void metrics(void)
{
	Measured *d = [Measured new];
	d->done = dispatch_semaphore_create(0);
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	c.URLCache = [[C(@"NSURLCache") alloc] initWithMemoryCapacity:1000000 diskCapacity:0 diskPath:nil];
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c delegate:d delegateQueue:nil];
	for (NSString *path in @[@"/hello", @"/hello", @"/echo", @"/redirect", @"/gzip", @"/large", @"/nothing-here"]) {
		P(@"-- %@", path);
		NSMutableURLRequest *r = [C(@"NSMutableURLRequest") requestWithURL:U(path)];
		if ([path isEqual:@"/echo"]) {
			r.HTTPMethod = @"POST";
			r.HTTPBody = [@"some body" dataUsingEncoding:NSUTF8StringEncoding];
		}
		[[s dataTaskWithRequest:r] resume];
		dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
	}
	for (int i = 0; i < 2; i++) {
		P(@"-- tls %d", i);
		[[s dataTaskWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%d/hello", tlsPort]]] resume];
		dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
	}
	for (NSString *path in @[@"/hello", @"/echo", @"/redirect", @"/gzip", @"/large", @"/nothing-here"])
		P(@"kept %@ %d", path, [c.URLCache cachedResponseForRequest:[C(@"NSURLRequest") requestWithURL:U(path)]] != nil);
	P(@"-- refused");
	[[s dataTaskWithURL:[NSURL URLWithString:@"http://127.0.0.1:1/"]] resume];
	dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
	[s invalidateAndCancel];
}

/* ---- HTTP Strict Transport Security: the store */
@interface NSObject (HSTSStorage)
- (id)initInMemoryStore;
- (id)initPersistentStoreWithURL:(NSURL *)folder;
- (void)handleSTSHeader:(NSString *)header forURL:(NSURL *)url;
- (BOOL)shouldPromoteHostToHTTPS:(NSString *)host;
- (NSArray *)nonPreloadedHosts;
- (void)resetHSTSForHost:(NSString *)host;
- (void)resetHSTSHostsSinceDate:(NSDate *)date;
- (NSURL *)path;
@end

@interface Strictly : NSObject <NSURLSessionDataDelegate>
@end
@implementation Strictly
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))h
{
	P(@"  asked %@", c.protectionSpace.authenticationMethod);
	h(NSURLSessionAuthChallengeUseCredential, [C(@"NSURLCredential") credentialForTrust:c.protectionSpace.serverTrust]);
}
@end

static void hsts(void)
{
	Class c = NSClassFromString(ours ? @"PEAR_NSHSTSStorage" : @"_NSHSTSStorage");
	id st = [[c alloc] initInMemoryStore];
	P(@"path %@ hosts %lu", [st path], (unsigned long)[[st nonPreloadedHosts] count]);
	NSArray *cases = @[@[@"max-age=100", @"https://a.test.com/"], @[@"max-age=100", @"http://b.test.com/"], @[@"max-age=100; includeSubDomains", @"https://c.test.com/x"],
		@[@"includeSubDomains", @"https://d.test.com/"], @[@"max-age=\"100\"", @"https://e.test.com/"], @[@"MAX-AGE=100;INCLUDESUBDOMAINS;preload", @"https://F.Test.COM:444/"],
		@[@"max-age=abc", @"https://g.test.com/"], @[@"max-age=100, max-age=0", @"https://h.test.com/"], @[@"max-age=100", @"https://127.0.0.1/"], @[@"max-age=100", @"https://[::1]/"],
		@[@"max-age=100", @"https://localhost/"], @[@"max-age=100", @"https://a.invalidtld/"], @[@"max-age=100", @"https://com/"], @[@"max-age=100", @"https://trail.test.com./"],
		@[@"max-age=100; max-age=200", @"https://i.test.com/"], @[@" max-age = 100 ; x=y", @"https://j.test.com/"], @[@"max-age=-1", @"https://k.test.com/"], @[@"max-age=100", @"wss://l.test.com/"]];
	for (NSArray *x in cases)
		[st handleSTSHeader:x[0] forURL:[NSURL URLWithString:x[1]]];
	for (NSString *h in @[@"a.test.com", @"A.TEST.com", @"sub.a.test.com", @"b.test.com", @"c.test.com", @"x.y.c.test.com", @"d.test.com", @"e.test.com", @"f.test.com", @"z.f.test.com",
			@"g.test.com", @"h.test.com", @"127.0.0.1", @"::1", @"localhost", @"a.invalidtld", @"com", @"x.com", @"trail.test.com", @"trail.test.com.", @"a.test.com.", @"i.test.com", @"j.test.com",
			@"k.test.com", @"l.test.com", @"test.com", @"google.com", @"x.app", @"app", @"x.dev", @"x.page", @"x.new", @"x.day", @"x.foo", @"x.bank", @"x.insurance", @"x.zip", @"x.mov", @"x.how",
			@"x.soy", @"x.channel", @"x.boo", @"x.rsvp", @"x.dad", @"x.prof", @"x.phd", @"x.meme", @"x.ing", @"x.nexus", @"x.google", @"x.gle", @"x.chrome", @"x.android", @"x.gmail", @"x.youtube",
			@"x.play", @"x.search", @"x.hangout", @"x.meet", @"x.fly", @"x.esq"])
		P(@"promote %@ %d", h, [st shouldPromoteHostToHTTPS:h]);
	P(@"hosts %@", [[[st nonPreloadedHosts] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
	[st handleSTSHeader:@"max-age=0" forURL:[NSURL URLWithString:@"https://a.test.com/"]];
	[st resetHSTSForHost:@"c.test.com"];
	P(@"after %d %d %d", [st shouldPromoteHostToHTTPS:@"a.test.com"], [st shouldPromoteHostToHTTPS:@"c.test.com"], [st shouldPromoteHostToHTTPS:@"e.test.com"]);
	[st resetHSTSHostsSinceDate:[NSDate distantPast]];
	P(@"after reset %d hosts %lu", [st shouldPromoteHostToHTTPS:@"e.test.com"], (unsigned long)[[st nonPreloadedHosts] count]);

	NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"hsts-%d-%d", ours, getpid()]] isDirectory:YES];
	[NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
	id p = [[c alloc] initPersistentStoreWithURL:folder];
	P(@"file %@", [[p path] lastPathComponent]);
	[p handleSTSHeader:@"max-age=1000; includeSubDomains" forURL:[NSURL URLWithString:@"https://o.test.com/"]];
	usleep(3000000);
	[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:6]];
	NSData *data = [NSData dataWithContentsOfURL:[p path]];
	NSDictionary *all = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
	for (NSString *session in all) {
		P(@"session %@", session);
		for (NSString *host in all[session]) {
			NSDictionary *e = all[session][host];
			P(@"entry %@ keys %@ age %g sub %@", host, [[e.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","], [e[@"Expiry"] doubleValue] - [e[@"Create Time"] doubleValue] > 999 ? 1000.0 : 0, e[@"Include Subdomains"]);
		}
	}
	P(@"read again %d", [[[c alloc] initPersistentStoreWithURL:folder] shouldPromoteHostToHTTPS:@"x.o.test.com"]);

	/* a task of a session with this store: which URL it ends up with */
	[st handleSTSHeader:@"max-age=100" forURL:[NSURL URLWithString:@"https://n.proxied.example/"]];
	NSURLSessionConfiguration *conf = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	conf.connectionProxyDictionary = @{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort), @"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(proxyPort)};
	conf.timeoutIntervalForRequest = 10;
	[conf setValue:st forKey:@"_hstsStorage"];
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:conf];
	for (NSString *u in @[@"http://n.proxied.example/hello?q#f", @"http://n.proxied.example:80/hello", @"http://n.proxied.example:8080/hello", @"http://o.proxied.example/hello"]) {
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		__block NSURLSessionDataTask *t = nil;
		t = [s dataTaskWithURL:[NSURL URLWithString:u] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
			P(@"%@ -> %@ current %@ %@ %ld", u, r.URL, t.currentRequest.URL, e.domain, (long)e.code);
			dispatch_semaphore_signal(done);
		}];
		[t resume];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC));
	}
	[s invalidateAndCancel];

	/* the delegate accepts the certificate: does that count for a host that asked for TLS? */
	s = [C(@"NSURLSession") sessionWithConfiguration:conf delegate:[Strictly new] delegateQueue:nil];
	for (NSString *u in @[@"https://n.proxied.example/hello", @"http://n.proxied.example/hello", @"https://o.proxied.example/hello"]) {
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		[[s dataTaskWithURL:[NSURL URLWithString:u] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
			P(@"%@ -> %@ %@ %ld", u, r.URL, e.domain, (long)e.code);
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC));
	}
	[s invalidateAndCancel];
}

/* ---- public suffixes and error texts */
static void suffix(void)
{
	const char *(*tld)(const char *, size_t, Boolean) = priv("_CFHostGetTopLevelDomain");
	Boolean (*is)(CFStringRef) = priv("_CFHostIsDomainTopLevel"), (*cert)(CFStringRef) = priv("_CFHostIsDomainTopLevelForCertificatePolicy");
	const char *names[] = {"com", "co.uk", "example.com", "a.b.example.co.uk", "uk", "localhost", "foo.localhost", "x.github.io", "github.io", "s3.amazonaws.com", "appspot.com",
		"ck", "www.ck", "a.ck", "b.a.ck", "city.kobe.jp", "x.kobe.jp", "kobe.jp", "unknowntld", "a.unknowntld", "COM", "Example.Co.UK", "example.com.", ".com", "com.",
		"127.0.0.1", "1.2.3.4", "::1", "xn--p1ai", "рф", "a..com", "", ".", "blogspot.com"};
	for (int i = 0; i < sizeof(names) / sizeof(*names); i++) {
		size_t n = strlen(names[i]);
		const char *a = tld(names[i], n, 0), *b = tld(names[i], n, 1);
		CFStringRef s = CFStringCreateWithCString(NULL, names[i], kCFStringEncodingUTF8);
		P(@"[%s] %s | %s | %d %d", names[i], a ?: "none", b ?: "none", is(s), cert(s));
		CFRelease(s);
	}
	CFStringRef (*text)(long, CFStringRef) = priv("_CFNetworkErrorCopyLocalizedDescriptionWithHostname");
	CFStringRef (*why)(long) = priv("_CFNetworkErrorGetLocalizedFailureReason"), (*advice)(long) = priv("_CFNetworkErrorGetLocalizedRecoverySuggestion");
	for (long code = -3100; code <= 320; code++) {
		NSString *a = CFBridgingRelease(text(code, NULL)), *b = CFBridgingRelease(text(code, CFSTR("host.example")));
		if (a || b || why(code) || advice(code))
			P(@"%ld|%@|%@|%@|%@", code, a, b, why(code), advice(code));
	}
}


/* ---- resume data of download tasks ---- */
@interface Resumed : NSObject <NSURLSessionDownloadDelegate> {
@public
	dispatch_semaphore_t wrote, done;
	BOOL seen, quiet;
}
@end
@implementation Resumed
- (instancetype)init
{
	if ((self = [super init])) {
		wrote = dispatch_semaphore_create(0);
		done = dispatch_semaphore_create(0);
	}
	return self;
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didWriteData:(int64_t)n totalBytesWritten:(int64_t)all totalBytesExpectedToWrite:(int64_t)expected
{
	if (!seen) {
		seen = YES;
		if (!quiet)
			P(@"  wrote, expected %lld", expected);
		dispatch_semaphore_signal(wrote);
	}
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didResumeAtOffset:(int64_t)offset expectedTotalBytes:(int64_t)total
{
	P(@"  resumed at %lld of %lld", offset, total);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)u
{
	NSData *d = [NSData dataWithContentsOfURL:u];
	const uint8_t *b = d.bytes;
	BOOL right = YES;
	for (NSUInteger i = 0; i < d.length; i++)
		right &= b[i] == (uint8_t)i;
	P(@"  finished %lu bytes, right %d, status %ld", (unsigned long)d.length, right, (long)((NSHTTPURLResponse *)t.response).statusCode);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e
{
	P(@"  complete %@ %ld, resume data in the error %d, received %lld", e.domain, (long)e.code, e.userInfo[NSURLSessionDownloadTaskResumeData] != nil, t.countOfBytesReceived);
	if (e.userInfo[NSURLSessionDownloadTaskResumeData])
		objc_setAssociatedObject(self, "data", e.userInfo[NSURLSessionDownloadTaskResumeData], OBJC_ASSOCIATION_RETAIN);
	dispatch_semaphore_signal(done);
}
@end

/* the archive: what the property list holds, and what a secure unarchiver makes of it */
static void showResume(NSData *data)
{
	NSPropertyListFormat format = 0;
	NSDictionary *p = [NSPropertyListSerialization propertyListWithData:data options:0 format:&format error:NULL];
	P(@"  format %lu archiver %@ top %@", (unsigned long)format, p[@"$archiver"], [[[p[@"$top"] allKeys] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
	NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
	NSDictionary *d = [u decodeObjectOfClasses:[NSSet setWithArray:@[[NSDictionary class], [NSString class], [NSNumber class], [NSData class], [NSDate class], [NSURLRequest class], [NSArray class]]] forKey:@"NSKeyedArchiveRootObjectKey"];
	[u finishDecoding];
	for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
		id v = d[k];
		if ([v isKindOfClass:[NSData class]]) {
			/* the objects inside are each system's own coding: the key they are under is compared, the request through _CFN_requestFromResumeData */
			NSDictionary *inner = [NSPropertyListSerialization propertyListWithData:v options:0 format:NULL error:NULL];
			P(@"  %@ = data: archive, top %@", k, [[inner[@"$top"] allKeys] componentsJoinedByString:@" "]);
		} else if ([k isEqual:@"NSURLSessionResumeInfoTempFileName"])
			P(@"  %@ = %@ length %lu", k, [v substringToIndex:MIN((NSUInteger)18, [v length])], (unsigned long)[v length]);
		else
			P(@"  %@ = %@ (%@)", k, portless([v description]), [v isKindOfClass:[NSNumber class]] ? @"number" : [v isKindOfClass:[NSString class]] ? @"string" : NSStringFromClass([v class]));
	}
}

static void resume(void)
{
	NSURLRequest *(*from)(NSData *) = priv("_CFN_requestFromResumeData");
	NSData *(*renamed)(NSData *, NSString *) = priv("_CFN_createNewResumeDataWithExtractor");
	for (NSString *path in @[@"/ranged", @"/ranged-noetag", @"/ranged-noranges", @"/ranged-plain", @"/ranged-changed", @"/ranged-cut"]) {
		P(@"== %@", path);
		Resumed *d = [Resumed new];
		NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] delegate:d delegateQueue:nil];
		NSURLSessionDownloadTask *t = [s downloadTaskWithURL:U(path)];
		[t resume];
		dispatch_semaphore_wait(d->wrote, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
		__block NSData *data = nil;
		if ([path isEqual:@"/ranged-cut"]) {
			dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
			data = objc_getAssociatedObject(d, "data");
		} else {
			[NSThread sleepForTimeInterval:0.3];
			dispatch_semaphore_t got = dispatch_semaphore_create(0);
			[t cancelByProducingResumeData:^(NSData *r) {
				data = r;
				dispatch_semaphore_signal(got);
			}];
			dispatch_semaphore_wait(got, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
			dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
		}
		P(@"  resume data %d", data != nil);
		if (!data) {
			textAt(@"/rangelog");
			continue;
		}
		showResume(data);
		NSURLRequest *q = from(data);
		P(@"  request from it %@ %@", q.HTTPMethod, portless(q.URL.absoluteString));
		NSData *other = renamed(data, @"other-name.tmp");
		P(@"  renamed %d", other != nil);
		if (other && [path isEqual:@"/ranged"])
			showResume(other);
		d->seen = NO;
		d->quiet = NO;
		NSURLSessionDownloadTask *again = [s downloadTaskWithResumeData:data];
		P(@"  task %@ original %@ received %lld", again.originalRequest.HTTPMethod, portless(again.originalRequest.URL.path ?: @"-"), again.countOfBytesReceived);
		[again resume];
		dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
		P(@"  server saw:\n%@", textAt(@"/rangelog"));
		[s invalidateAndCancel];
	}
}

/* ---- NSNetService, NSNetServiceBrowser: a service of this run is published, found, resolved and watched on this computer */
@interface Net : NSObject <NSNetServiceDelegate, NSNetServiceBrowserDelegate> {
@public
	NSMutableArray *found;
	NSString *wanted;
	BOOL done;
}
@end
static NSString *errorLine(NSDictionary *d)
{
	return [NSString stringWithFormat:@"code %@ domain %@", d[@"NSNetServicesErrorCode"], d[@"NSNetServicesErrorDomain"]];
}
@implementation Net
- (void)netServiceWillPublish:(NSNetService *)s { P(@"will publish"); }
- (void)netServiceDidPublish:(NSNetService *)s { P(@"did publish %@ %@ %ld", s.type, s.domain, (long)s.port > 0); done = YES; }
- (void)netService:(NSNetService *)s didNotPublish:(NSDictionary *)e { P(@"did not publish %@", errorLine(e)); done = YES; }
- (void)netServiceWillResolve:(NSNetService *)s { P(@"will resolve"); }
- (void)netServiceDidResolveAddress:(NSNetService *)s
{
	if (done)
		return;
	P(@"did resolve: addresses %d host %d port %ld txt %@", s.addresses.count > 0, s.hostName.length > 0, (long)s.port,
		[[NSString alloc] initWithData:s.TXTRecordData ?: [NSData data] encoding:NSASCIIStringEncoding]);
	done = YES;
}
- (void)netService:(NSNetService *)s didNotResolve:(NSDictionary *)e { P(@"did not resolve %@", errorLine(e)); done = YES; }
- (void)netServiceDidStop:(NSNetService *)s { P(@"service stopped"); }
- (void)netService:(NSNetService *)s didUpdateTXTRecordData:(NSData *)d
{
	P(@"txt is %@", [[NSString alloc] initWithData:d encoding:NSASCIIStringEncoding]);
	done = YES;
}
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser *)b { P(@"will search"); }
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser *)b { P(@"search stopped"); }
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didNotSearch:(NSDictionary *)e { P(@"did not search %@", errorLine(e)); done = YES; }
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didFindService:(NSNetService *)s moreComing:(BOOL)more
{
	if ([s.name isEqual:wanted]) {
		P(@"found %@ %@ port %ld addresses %lu", s.type, s.domain, (long)s.port, (unsigned long)s.addresses.count);
		[found addObject:s];
		done = YES;
	}
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didRemoveService:(NSNetService *)s moreComing:(BOOL)more
{
	if ([s.name isEqual:wanted]) {
		P(@"removed, the object found %d", [found indexOfObjectIdenticalTo:s] != NSNotFound);
		done = YES;
	}
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didFindDomain:(NSString *)d moreComing:(BOOL)more
{
	if ([d hasPrefix:@"local"]) {
		P(@"domain %@", d);
		done = YES;
	}
}
@end

static void until(Net *n, double seconds)
{
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
	while (!n->done && end.timeIntervalSinceNow > 0)
		[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	if (!n->done)
		P(@"(nothing in %g s)", seconds);
	n->done = NO;
}

static void netservice(void)
{
	Net *n = [Net new];
	n->found = [NSMutableArray new];
	n->wanted = [NSString stringWithFormat:@"pear-%d-%d", getpid(), ours];
	NSNetService *p = [[C(@"NSNetService") alloc] initWithDomain:@"local." type:@"_peartest._tcp." name:n->wanted port:4321];
	P(@"name %d type %@ domain %@ port %ld host %@ addresses %@ txt %@ peer %d", [p.name isEqual:n->wanted], p.type, p.domain, (long)p.port, p.hostName, p.addresses, p.TXTRecordData, p.includesPeerToPeer);
	P(@"set txt %d", [p setTXTRecordData:[[p class] dataFromTXTRecordDictionary:@{@"a": [@"1" dataUsingEncoding:NSASCIIStringEncoding]}]]);
	p.delegate = n;
	[p publish];
	until(n, 10);

	NSNetServiceBrowser *b = [C(@"NSNetServiceBrowser") new];
	b.delegate = n;
	[b searchForServicesOfType:@"_peartest._tcp." inDomain:@"local."];
	until(n, 10);
	NSNetService *r = n->found.firstObject;
	r.delegate = n;
	[r resolveWithTimeout:5];
	until(n, 10);
	[r startMonitoring];
	until(n, 10);
	[p setTXTRecordData:[[p class] dataFromTXTRecordDictionary:@{@"b": [@"two" dataUsingEncoding:NSASCIIStringEncoding]}]];
	until(n, 10);
	/* what else the change brings */
	[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
	n->done = NO;
	[r stopMonitoring];
	[r stop];
	[p stop];
	until(n, 10);
	[b stop];
	n->done = NO;
	until(n, 1);
	P(@"== twice");
	NSNetServiceBrowser *t = [C(@"NSNetServiceBrowser") new];
	t.delegate = n;
	[t searchForServicesOfType:@"_nobody._tcp." inDomain:@"local."];
	[t searchForServicesOfType:@"_nobody._tcp." inDomain:@"local."];
	n->done = NO;
	until(n, 2);
	[t stop];
	until(n, 1);

	P(@"== listening");
	NSNetService *l = [[C(@"NSNetService") alloc] initWithDomain:@"" type:@"_peartest._tcp" name:[n->wanted stringByAppendingString:@"-l"] port:0];
	l.delegate = n;
	[l publishWithOptions:NSNetServiceListenForConnections];
	until(n, 10);
	[l stop];

	P(@"== nobody");
	NSNetService *none = [[C(@"NSNetService") alloc] initWithDomain:@"local." type:@"_peartest._tcp." name:@"nobody-has-this-name"];
	none.delegate = n;
	[none resolveWithTimeout:2];
	[none resolveWithTimeout:2];
	n->done = NO;
	until(n, 8);
	P(@"== bad type");
	NSNetService *bad = [[C(@"NSNetService") alloc] initWithDomain:@"local." type:@"nonsense" name:@"x" port:1];
	bad.delegate = n;
	[bad publish];
	until(n, 5);
	P(@"== domains");
	NSNetServiceBrowser *d = [C(@"NSNetServiceBrowser") new];
	d.delegate = n;
	[d searchForBrowsableDomains];
	until(n, 10);
	[d stop];
	NSData *txt = [[C(@"NSNetService") class] dataFromTXTRecordDictionary:@{@"key": [@"v" dataUsingEncoding:NSASCIIStringEncoding]}];
	P(@"txt data %@", txt);
	P(@"txt dictionary %@", dictLine([[C(@"NSNetService") class] dictionaryFromTXTRecordData:txt]));
}

/* ---- NSHost */
static NSString *sorted(NSArray *a) { return [[a sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]; }
static void nshost(void)
{
	Class H = C(@"NSHost");
	for (NSString *name in @[@"localhost", @"127.0.0.1", @"::1", @"nohost.invalid"]) {
		NSHost *h = [H hostWithName:name];
		P(@"name %@: %@ | %@ | first %@ %@", name, sorted(h.names), sorted(h.addresses), h.name, h.address);
		P(@"  localized %@", h.localizedName);
	}
	for (NSString *a in @[@"127.0.0.1", @"::1", @"192.0.2.55", @"not an address"]) {
		NSHost *h = [H hostWithAddress:a];
		P(@"address %@: %@ | %@ | first %@ %@", a, sorted(h.names), sorted(h.addresses), h.name, h.address);
	}
	NSHost *c = [H currentHost];
	P(@"current names %@", sorted(c.names));
	P(@"current addresses %@", sorted(c.addresses));
	P(@"current name %@ address %@ localized %@", c.name, c.address, c.localizedName);
	P(@"equal %d %d %d", [[H hostWithName:@"localhost"] isEqualToHost:[H hostWithAddress:@"127.0.0.1"]], [[H hostWithName:@"127.0.0.1"] isEqual:[H hostWithAddress:@"127.0.0.1"]],
		[[H hostWithAddress:@"::1"] isEqualToHost:[H hostWithAddress:@"127.0.0.1"]]);
	P(@"nil %d %d cache %d", [H hostWithName:nil] == nil, [H hostWithAddress:nil] == nil, [H isHostCacheEnabled]);
}


/* ---- the private names WebKit binds: alternative services, connection cache limits, cache, identifying data of cookie storages, ATS context, proxy override */
@interface NSObject (WebKitNames)
- (id)entries;
- (id)HTTPServiceEntriesWithFilter:(id)filter;
- (void)storeHTTPServiceEntry:(id)entry;
- (void)removeHTTPAlternativeServiceEntriesWithHost:(id)host port:(long)port;
- (void)removeHTTPAlternativeServiceEntriesWithRegistrableDomain:(id)domain;
- (void)removeHTTPAlternativeServiceEntriesCreatedAfterDate:(id)date;
+ (id)emptyFilter;
- (void)setHost:(id)host;
- (void)setPort:(long)port;
- (void)setAlternateHost:(id)host;
- (void)setAlternatePort:(long)port;
- (void)setServiceType:(long)type;
- (void)setPartition:(id)partition;
- (void)setExpirationDate:(id)date;
- (id)alternateHost;
- (long)alternatePort;
- (long)serviceType;
- (id)partition;
- (id)_cookieStorage;
@end

static Class private_(NSString *name) { return NSClassFromString([(ours ? @"PEAR" : @"") stringByAppendingString:name]); }
static id service(NSString *host, long port, NSString *other, long otherPort, long type, double ttl, NSString *partition)
{
	id e = [private_(@"_NSHTTPAlternativeServiceEntry") new];
	[e setHost:host];
	[e setValue:@(port) forKey:@"port"];
	[e setAlternateHost:other];
	[e setAlternatePort:otherPort];
	[e setServiceType:type];
	[e setExpirationDate:[NSDate dateWithTimeIntervalSinceNow:ttl]];
	[e setPartition:partition];
	return e;
}
static void services(NSString *title, NSArray *entries)
{
	NSMutableArray *m = [NSMutableArray array];
	for (id e in entries)
		[m addObject:[NSString stringWithFormat:@"%@:%ld>%@:%ld t%ld p%@", [e host], [[e valueForKey:@"port"] longValue], [e alternateHost], [e alternatePort], [e serviceType], [e partition]]];
	P(@"%@: %@", title, [[m sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" , "]);
}
static id filtering(NSString *host, long port, NSString *partition)
{
	id f = [private_(@"_NSHTTPAlternativeServicesFilter") emptyFilter];
	[f setHost:host];
	[f setValue:@(port) forKey:@"port"];
	[f setPartition:partition];
	return f;
}
static void identifying(NSString *title, CFTypeRef storage)
{
	CFDataRef (*make)(CFAllocatorRef, CFTypeRef) = priv("CFHTTPCookieStorageCreateIdentifyingData");
	CFTypeRef (*read_)(CFAllocatorRef, CFDataRef) = priv("CFHTTPCookieStorageCreateFromIdentifyingData");
	CFArrayRef (*all)(CFTypeRef) = priv("CFHTTPCookieStorageCopyCookies");
	NSData *d = CFBridgingRelease(make(NULL, storage));
	NSArray *a = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
	if (a.count < 4) {
		P(@"%@: none", title);
		return;
	}
	NSMutableArray *shape = [NSMutableArray array];
	for (id x in a)
		[shape addObject:[x isKindOfClass:[NSData class]] ? @"data" : [x isKindOfClass:[NSArray class]] ? @"array" : [x isKindOfClass:[NSDictionary class]] ? [@"dict " stringByAppendingString:[[x allKeys] componentsJoinedByString:@","]] : [x description]];
	P(@"%@: %@", title, [shape componentsJoinedByString:@" | "]);
	CFTypeRef again = read_(NULL, (__bridge CFDataRef)d);
	if (!again) {
		P(@"  not read");
		return;
	}
	NSMutableArray *names = [NSMutableArray array];
	for (id c in CFBridgingRelease(all(again)))
		[names addObject:[NSString stringWithFormat:@"%@=%@ %@%@ secure %d session %d", [c name], [c value], [c domain], [c path], [c isSecure], [c isSessionOnly]]];
	P(@"  read: %@", [[names sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" , "]);
	CFRelease(again);
}

static void webkit(void)
{
	CFIndex (*limit)(int) = priv("_CFNetworkHTTPConnectionCacheGetLimit");
	void (*setLimit)(int, CFIndex) = priv("_CFNetworkHTTPConnectionCacheSetLimit");
	for (int i = 0; i < 11; i++) {
		CFIndex was = limit(i);
		setLimit(i, 40 + i);
		P(@"limit %d was %ld set %ld", i, (long)was, (long)limit(i));
		setLimit(i, was);
	}

	id st = [[private_(@"_NSHTTPAlternativeServicesStorage") alloc] initInMemoryStore];
	id x = service(@"a.test.com", 443, @"alt.test.com", 8443, 1, 100, nil);
	P(@"equal %d %d %d", [x isEqual:[x copy]], [x isEqual:service(@"a.test.com", 443, @"z", 9, 1, 5, nil)], [x isEqual:service(@"a.test.com", 443, @"alt.test.com", 8443, 2, 100, nil)]);
	services(@"empty", [st entries]);
	[st storeHTTPServiceEntry:x];
	[st storeHTTPServiceEntry:service(@"a.test.com", 443, @"other.test.com", 1, 1, 200, nil)];
	services(@"replaced", [st entries]);
	[st storeHTTPServiceEntry:service(@"a.test.com", 443, @"alt.test.com", 8443, 2, 100, nil)];
	[st storeHTTPServiceEntry:service(@"b.test.com", 444, @"alt.test.com", 8443, 1, 100, @"top.com")];
	[st storeHTTPServiceEntry:service(@"c.other.org", 443, @"c.other.org", 8443, 1, 100, nil)];
	[st storeHTTPServiceEntry:service(@"old.test.com", 443, @"alt.test.com", 8443, 1, -10, nil)];
	[st storeHTTPServiceEntry:service(@"D.Test.Com", 443, @"alt.test.com", 8443, 1, 100, nil)];
	services(@"all", [st entries]);
	services(@"f empty", [st HTTPServiceEntriesWithFilter:filtering(nil, 0, nil)]);
	services(@"f nil", [st HTTPServiceEntriesWithFilter:nil]);
	services(@"f host", [st HTTPServiceEntriesWithFilter:filtering(@"a.test.com", 0, nil)]);
	services(@"f port", [st HTTPServiceEntriesWithFilter:filtering(nil, 444, nil)]);
	services(@"f host port", [st HTTPServiceEntriesWithFilter:filtering(@"a.test.com", 443, nil)]);
	services(@"f partition", [st HTTPServiceEntriesWithFilter:filtering(nil, 0, @"top.com")]);
	services(@"f b", [st HTTPServiceEntriesWithFilter:filtering(@"b.test.com", 444, nil)]);
	services(@"f b top", [st HTTPServiceEntriesWithFilter:filtering(@"b.test.com", 444, @"top.com")]);
	services(@"f upper", [st HTTPServiceEntriesWithFilter:filtering(@"d.test.com", 443, nil)]);
	[st removeHTTPAlternativeServiceEntriesWithHost:@"a.test.com" port:443];
	services(@"removed a", [st entries]);
	[st removeHTTPAlternativeServiceEntriesWithRegistrableDomain:@"test.com"];
	services(@"removed domain", [st entries]);
	[st removeHTTPAlternativeServiceEntriesCreatedAfterDate:[NSDate distantPast]];
	services(@"removed all", [st entries]);

	CFTypeRef (*cacheMake)(CFAllocatorRef, CFStringRef, CFDictionaryRef) = priv("_CFURLStorageSessionCreate");
	CFTypeRef (*shared)(void) = priv("CFURLCacheCopySharedURLCache");
	CFStringRef (*directory)(CFTypeRef) = priv("_CFURLCacheCopyCacheDirectory");
	NSString *dir = CFBridgingRelease(directory(shared()));
	P(@"cache directory %@ %@", [[dir stringByDeletingLastPathComponent] lastPathComponent], [dir lastPathComponent]);

	CFTypeRef (*defaults)(CFAllocatorRef) = priv("_CFHTTPCookieStorageGetDefault");
	identifying(@"default storage", defaults(NULL));
	NSHTTPCookieStorage *memory = [[C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration] HTTPCookieStorage];
	CFTypeRef cf = ours ? (__bridge CFTypeRef)memory : (__bridge CFTypeRef)[(id)memory _cookieStorage];
	memory.cookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
	identifying(@"empty memory storage", cf);
	memory.cookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
	[memory setCookie:[C(@"NSHTTPCookie") cookieWithProperties:@{NSHTTPCookieName: @"a", NSHTTPCookieValue: @"1", NSHTTPCookieDomain: @"x.com", NSHTTPCookiePath: @"/"}]];
	[memory setCookie:[C(@"NSHTTPCookie") cookieWithProperties:@{NSHTTPCookieName: @"b", NSHTTPCookieValue: @"2", NSHTTPCookieDomain: @".y.com", NSHTTPCookiePath: @"/p", NSHTTPCookieSecure: @"TRUE", NSHTTPCookieExpires: [NSDate dateWithTimeIntervalSinceNow:1000]}]];
	identifying(@"memory storage", cf);

	CFDataRef (*ats)(void) = priv("_CFNetworkCopyATSContext");
	Boolean (*setATS)(CFDataRef) = priv("_CFNetworkSetATSContext");
	NSData *context = CFBridgingRelease(ats());
	P(@"ats %@", [[[NSPropertyListSerialization propertyListWithData:context options:0 format:NULL error:NULL] description] stringByReplacingOccurrencesOfString:@"\n" withString:@""]);
	P(@"ats set %d %d", setATS((__bridge CFDataRef)context), setATS((__bridge CFDataRef)context));

	CFStringRef (*language)(void) = priv("_CFNetworkCopyPreferredLanguageCode");
	P(@"language %@", CFBridgingRelease(language()));

	/* the program's proxy settings in place of the system's */
	void (*override)(CFDictionaryRef) = priv("_CFNetworkSetOverrideSystemProxySettings");
	NSURLSessionConfiguration *c = [C(@"NSURLSessionConfiguration") ephemeralSessionConfiguration];
	c.timeoutIntervalForRequest = 10;
	NSURLSession *s = [C(@"NSURLSession") sessionWithConfiguration:c];
	for (int i = 0; i < 2; i++) {
		override(i ? NULL : (__bridge CFDictionaryRef)@{@"HTTPEnable": @1, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(proxyPort)});
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		[[s dataTaskWithURL:[NSURL URLWithString:@"http://override.proxied.example/hello"] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
			P(@"override %d -> %ld %@", !i, (long)[(NSHTTPURLResponse *)r statusCode], e ? @"error" : @"ok");
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
	}
	[s invalidateAndCancel];
}

/* ---- CFURLConnection and its client structure */
static NSString *cfWhat;
static void *cfInfo = (void *)0x5eed;
#define CF_LOG(f, ...) P(@"  " f @" main %d info %d", __VA_ARGS__, CFRunLoopGetCurrent() == CFRunLoopGetMain(), i == cfInfo)
static CFTypeRef cfWill(CFTypeRef c, CFTypeRef q, CFTypeRef r, void *i)
{
	CF_LOG(@"willSend %@ redirect %ld", portless([(__bridge NSURLRequest *)q URL].absoluteString), (long)[(__bridge NSHTTPURLResponse *)r statusCode]);
	return CFRetain(q);
}
static void cfResponse(CFTypeRef c, CFTypeRef r, void *i) { CF_LOG(@"response %ld", (long)[(__bridge NSHTTPURLResponse *)r statusCode]); }
static void cfData(CFTypeRef c, CFDataRef d, CFIndex n, void *i) { CF_LOG(@"data %ld of %ld", (long)CFDataGetLength(d), (long)n); }
static void cfDone(CFTypeRef c, void *i) { CF_LOG(@"finished%@", @""); }
static void cfFail(CFTypeRef c, CFErrorRef e, void *i) { CF_LOG(@"failed %@ %ld", (__bridge NSString *)CFErrorGetDomain(e), (long)CFErrorGetCode(e)); }
static CFTypeRef cfCache(CFTypeRef c, CFTypeRef r, void *i) { CF_LOG(@"willCache%@", @""); return CFRetain(r); }
static void cfSent(CFTypeRef c, CFIndex n, CFIndex total, CFIndex expected, void *i) { CF_LOG(@"sent %ld %ld %ld", (long)n, (long)total, (long)expected); }
static Boolean cfStorage(CFTypeRef c, void *i) { CF_LOG(@"storage?%@", @""); return true; }
static void cfChallenge(CFTypeRef c, CFTypeRef ch, void *i)
{
	CFTypeRef (*space)(CFTypeRef) = priv("CFURLAuthChallengeGetProtectionSpace");
	CFStringRef (*host)(CFTypeRef) = priv("CFURLProtectionSpaceGetHost");
	CFIndex (*scheme)(CFTypeRef) = priv("CFURLProtectionSpaceGetAuthenticationScheme");
	CFStringRef (*user)(CFTypeRef) = priv("CFURLCredentialGetUsername");
	CFStringRef (*password)(CFTypeRef) = priv("CFURLCredentialCopyPassword");
	void (*use)(CFTypeRef, CFTypeRef, CFTypeRef) = priv("CFURLConnectionUseCredential");
	void (*reject)(CFTypeRef, CFTypeRef) = priv("CFURLConnectionRejectChallenge");
	void (*dflt)(CFTypeRef, CFTypeRef) = priv("CFURLConnectionPerformDefaultHandlingForChallenge");
	id made = [C(@"NSURLCredential") credentialWithUser:@"alice" password:@"secret" persistence:NSURLCredentialPersistenceNone];
	/* the system's C credential is another object than its NSURLCredential */
	id cred = ours ? made : (__bridge id)((CFTypeRef (*)(id, SEL))objc_msgSend)(made, NSSelectorFromString(@"_cfurlcredential"));
	CF_LOG(@"challenge host %@ scheme %ld user %@ %@", (__bridge NSString *)host(space(ch)), (long)scheme(space(ch)), (__bridge NSString *)user((__bridge CFTypeRef)cred), CFBridgingRelease(password((__bridge CFTypeRef)cred)));
	if ([cfWhat isEqual:@"use"])
		use(c, (__bridge CFTypeRef)cred, ch);
	else if ([cfWhat isEqual:@"default"])
		dflt(c, ch);
	else
		reject(c, ch);
}
static const void *cfRetainInfo(const void *i) { P(@"  retain info"); return i; }
static void cfReleaseInfo(const void *i) { P(@"  release info"); }

static void cfconnection(void)
{
	CFTypeRef (*create)(CFAllocatorRef, CFTypeRef, const void *) = priv("CFURLConnectionCreate");
	void (*schedule)(CFTypeRef, CFRunLoopRef, CFStringRef) = priv("CFURLConnectionScheduleWithRunLoop");
	void (*start)(CFTypeRef) = priv("CFURLConnectionStart");
	void (*cancel)(CFTypeRef) = priv("CFURLConnectionCancel");
	const void *table[19] = { NULL, NULL, cfRetainInfo, cfReleaseInfo, NULL, cfWill, cfResponse, cfData, NULL, cfDone, cfFail, cfCache, cfChallenge, cfSent, cfStorage };
	table[17] = cfChallenge;
	NSString *refused = @"http://127.0.0.1:1/";
	NSArray *cases = @[@[@0, @"/redirect", @""], @[@1, @"/hello", @""], @[@3, @"/echo", @""], @[@6, @"/hello", @""], @[@1, refused, @""],
		@[@1, @"/basic", @"use"], @[@6, @"/basic", @"use"], @[@6, @"/basic", @"default"], @[@3, @"/basic", @"reject"]];
	for (NSArray *one in cases) {
		[[C(@"NSURLCache") sharedURLCache] removeAllCachedResponses];
		const void *client[32] = { 0 };
		long version = [one[0] longValue];
		client[0] = (const void *)version;
		client[1] = cfInfo;
		int length = version >= 6 ? 19 : version == 5 ? 18 : version >= 3 ? 15 : 13;
		for (int i = 2; i < length; i++)
			client[i] = table[i];
		cfWhat = one[2];
		NSString *path = one[1];
		NSURLRequest *q = [path hasPrefix:@"http"] ? [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:path]] : M(path, [path isEqual:@"/echo"] ? @"POST" : @"GET", [path isEqual:@"/echo"] ? @"the body" : nil);
		P(@"== version %ld %@ %@", version, portless(q.URL.absoluteString), cfWhat);
		CFTypeRef c = create(NULL, (__bridge CFTypeRef)q, client);
		schedule(c, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
		start(c);
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.5, false);
		cancel(c);
		CFRelease(c);
	}
	CFDataRef (*synchronous_)(CFTypeRef, CFTypeRef *, CFErrorRef *, CFTimeInterval) = priv("CFURLConnectionSendSynchronousRequest");
	for (NSString *path in @[@"/hello", refused]) {
		CFTypeRef response = NULL;
		CFErrorRef error = NULL;
		NSURLRequest *q = [path hasPrefix:@"http"] ? [C(@"NSURLRequest") requestWithURL:[NSURL URLWithString:path]] : M(path, @"GET", nil);
		NSData *d = CFBridgingRelease(synchronous_((__bridge CFTypeRef)q, &response, &error, 10));
		P(@"synchronous data %d %ld status %ld error %ld", d != nil, (long)d.length, (long)[(__bridge NSHTTPURLResponse *)response statusCode], error ? (long)CFErrorGetCode(error) : 0);
	}
	CFTypeRef (*makeSpace)(CFAllocatorRef, CFStringRef, CFIndex, CFIndex, CFStringRef, CFIndex) = priv("CFURLProtectionSpaceCreate");
	for (int type = 1; type <= 8; type++)
		for (int scheme = 1; scheme <= 8; scheme += type == 2 ? 1 : 7) {
			id made = CFBridgingRelease(makeSpace(NULL, CFSTR("h.example"), 81, type, CFSTR("r"), scheme));
			/* the system's is another object than its NSURLProtectionSpace */
			NSURLProtectionSpace *s = ours ? made : ((id (*)(id, SEL, id))objc_msgSend)([C(@"NSURLProtectionSpace") alloc], NSSelectorFromString(@"_initWithCFURLProtectionSpace:"), made);
			P(@"space %d %d: %@ %ld %@ %@ proxy %d %@ %@", type, scheme, s.host, (long)s.port, s.protocol, s.realm, s.isProxy, s.proxyType, s.authenticationMethod);
		}
}

/* URLTEST_TRACE=1: where every thread of a program that hangs is, when it is told to end (the threads of the work queue take no signals: their frames are walked) */
#include <execinfo.h>
#include <mach/mach.h>
#include <pthread.h>
static void stuck(int signal_)
{
	thread_act_array_t threads;
	mach_msg_type_number_t n = 0;
	task_threads(mach_task_self(), &threads, &n);
	for (unsigned i = 0; i < n; i++) {
		x86_thread_state64_t state;
		mach_msg_type_number_t count = x86_THREAD_STATE64_COUNT;
		if (threads[i] == mach_thread_self() || thread_get_state(threads[i], x86_THREAD_STATE64, (thread_state_t)&state, &count))
			continue;
		void *frames[64];
		int depth = 0;
		frames[depth++] = (void *)state.__rip;
		for (uintptr_t *frame = (uintptr_t *)state.__rbp; frame && depth < 40; frame = (uintptr_t *)frame[0]) {
			uintptr_t pair[2];
			vm_size_t got = 0;
			if (vm_read_overwrite(mach_task_self(), (vm_address_t)frame, sizeof(pair), (vm_address_t)pair, &got) || got != sizeof(pair) || pair[0] <= (uintptr_t)frame) {
				if (got == sizeof(pair))
					frames[depth++] = (void *)pair[1];
				break;
			}
			frames[depth++] = (void *)pair[1];
		}
		fprintf(stderr, "-- thread %u\n", i);
		backtrace_symbols_fd(frames, depth, 2);
	}
	void *frames[64];
	fprintf(stderr, "-- the thread told to end\n");
	backtrace_symbols_fd(frames, backtrace(frames, 64), 2);
	fflush(stdout);
	_exit(99);
}

int main(int argc, char **argv)
{
	if (getenv("URLTEST_TRACE"))
		signal(SIGTERM, stuck);
	@autoreleasepool {
		if (argc < 4) { fprintf(stderr, "usage: urltest system|ours PORT SECTION [TLSPORT PROXYPORT SOCKSPORT]\n"); return 2; }
		if (argc >= 7) { tlsPort = atoi(argv[4]); proxyPort = atoi(argv[5]); socksPort = atoi(argv[6]); }
		setvbuf(stdout, NULL, _IOLBF, 0);
		/* On pearOS the time-out of a run loop pass can be lost (framework/test/runloop_stall.c); URLTEST_POKE wakes the main one now and then */
		if (getenv("URLTEST_POKE")) {
			CFRunLoopRef main = CFRunLoopGetMain();
			dispatch_async(dispatch_get_global_queue(0, 0), ^{ for (;;) { usleep(200000); CFRunLoopWakeUp(main); } });
		}
		ours = !strcmp(argv[1], "ours");
		base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[2]];
		NSDictionary *sections = @{@"request": ^{ request(); }, @"response": ^{ response(); }, @"cookie": ^{ cookie(); }, @"storage": ^{ storage(); }, @"stored": ^{ stored(); },
			@"session": ^{ session(); }, @"delegate": ^{ delegate(); }, @"cache": ^{ cache(); }, @"cached": ^{ cached(); }, @"tls": ^{ tls(); }, @"tls13": ^{ tls13(); }, @"proxy": ^{ proxy(); }, @"public": ^{ public(); }, @"auth": ^{ auth(); }, @"cert": ^{ cert(); }, @"h2": ^{ two(); }, @"connection": ^{ connection(); }, @"protocol": ^{ protocol(); }, @"local": ^{ local(); }, @"reuse": ^{ reuse(); }, @"download": ^{ download(); }, @"stream": ^{ stream(); }, @"keychain": ^{ keychain(); }, @"keyread": ^{ keyread(); }, @"netservice": ^{ netservice(); }, @"nshost": ^{ nshost(); }, @"private": ^{ private(); }, @"cfurl": ^{ cfurl(); }, @"suffix": ^{ suffix(); }, @"hsts": ^{ hsts(); }, @"webkit": ^{ webkit(); }, @"cfconnection": ^{ cfconnection(); }, @"metrics": ^{ metrics(); }, @"websocket": ^{ websocket(); }, @"resume": ^{ resume(); }};
		void (^run)(void) = sections[@(argv[3])];
		if (!run) return 2;
		run();
	}
	return 0;
}
