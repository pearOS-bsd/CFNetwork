/*
 * NSHTTPCookie and NSHTTPCookieStorage.  The storage is kept in Apple's binarycookies format, ~/Library/HTTPStorages/<bundle id or program>.binarycookies:
 * "cook", big-endian page count and page sizes, the pages (one per domain), a checksum (every fourth byte of the pages), 07 17 20 05, and a property list
 * with the accept policy.  Ours, BSD-2-Clause.
 */
#import "URLInternal.h"
#include <libkern/OSByteOrder.h>

#ifndef CFN_TEST	/* in the test program they are the system's */
NSHTTPCookiePropertyKey const NSHTTPCookieName = @"Name";
NSHTTPCookiePropertyKey const NSHTTPCookieValue = @"Value";
NSHTTPCookiePropertyKey const NSHTTPCookieOriginURL = @"OriginURL";
NSHTTPCookiePropertyKey const NSHTTPCookieVersion = @"Version";
NSHTTPCookiePropertyKey const NSHTTPCookieDomain = @"Domain";
NSHTTPCookiePropertyKey const NSHTTPCookiePath = @"Path";
NSHTTPCookiePropertyKey const NSHTTPCookieSecure = @"Secure";
NSHTTPCookiePropertyKey const NSHTTPCookieExpires = @"Expires";
NSHTTPCookiePropertyKey const NSHTTPCookieComment = @"Comment";
NSHTTPCookiePropertyKey const NSHTTPCookieCommentURL = @"CommentURL";
NSHTTPCookiePropertyKey const NSHTTPCookieDiscard = @"Discard";
NSHTTPCookiePropertyKey const NSHTTPCookieMaximumAge = @"Max-Age";
NSHTTPCookiePropertyKey const NSHTTPCookiePort = @"Port";
NSHTTPCookiePropertyKey const NSHTTPCookieSameSitePolicy = @"SameSite";
NSHTTPCookieStringPolicy const NSHTTPCookieSameSiteLax = @"lax";
NSHTTPCookieStringPolicy const NSHTTPCookieSameSiteStrict = @"strict";
NSString *const NSHTTPCookieManagerCookiesChangedNotification = @"NSHTTPCookieManagerCookiesChangedNotification";
NSString *const NSHTTPCookieManagerAcceptPolicyChangedNotification = @"NSHTTPCookieManagerAcceptPolicyChangedNotification";
#endif

#define LONGEST_LIFE (400 * 86400.0)	/* macOS keeps no cookie longer than 400 days */

/* the flags of a record */
enum { F_SECURE = 1, F_HTTPONLY = 4, F_LAX = 8, F_UNSPECIFIED = 0x10, F_STRICT = 0x18, F_FROM_HEADER = 0x20, F_ALWAYS = 0x4200 };

NSString *CFNProcessName(void)
{
	return NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
}

@interface NSHTTPCookie () {
@public
	NSString *_name, *_value, *_domain, *_path, *_comment, *_sameSite;
	NSURL *_commentURL;
	NSArray *_ports;
	NSDate *_expires, *_created;
	NSUInteger _version;
	BOOL _secure, _httpOnly, _fromHeader, _discard;
	NSDictionary *_properties;
}
@end

static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

static NSDate *cookieDate(NSString *s)
{
	static NSArray *formatters;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableArray *a = [NSMutableArray array];
		for (NSString *f in @[@"EEE, dd MMM yyyy HH:mm:ss zzz", @"EEE, dd-MMM-yyyy HH:mm:ss zzz", @"EEEE, dd-MMM-yy HH:mm:ss zzz", @"EEE MMM d HH:mm:ss yyyy", @"EEE, dd-MMM-yy HH:mm:ss zzz"]) {
			NSDateFormatter *d = [NSDateFormatter new];
			d.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
			d.timeZone = [NSTimeZone timeZoneWithName:@"GMT"];
			d.dateFormat = f;
			[a addObject:d];
		}
		formatters = a;
	});
	for (NSDateFormatter *f in formatters) {
		NSDate *d = [f dateFromString:s];
		if (d)
			return d;
	}
	return nil;
}

static NSDate *limited(NSDate *d)
{
	NSDate *most = [NSDate dateWithTimeIntervalSinceNow:LONGEST_LIFE];
	return d && [d compare:most] == NSOrderedDescending ? most : d;
}

@implementation NSHTTPCookie

+ (NSHTTPCookie *)cookieWithProperties:(NSDictionary *)p { return [[self alloc] initWithProperties:p]; }

- (instancetype)initWithProperties:(NSDictionary *)p
{
	if (!(self = [super init]))
		return nil;
	NSString *name = p[NSHTTPCookieName], *value = p[NSHTTPCookieValue], *domain = p[NSHTTPCookieDomain], *path = p[NSHTTPCookiePath];
	id origin = p[NSHTTPCookieOriginURL];
	if ([origin isKindOfClass:[NSString class]])
		origin = [NSURL URLWithString:origin];
	if (!domain)
		domain = [origin host];
	if (!name || !value || !domain || !path)
		return nil;
	_name = [name copy];
	_value = [value copy];
	_domain = [domain.lowercaseString copy];
	_path = [path copy];
	_version = [p[NSHTTPCookieVersion] integerValue];
	_secure = p[NSHTTPCookieSecure] && ![[p[NSHTTPCookieSecure] description] isEqual:@"FALSE"] && ![p[NSHTTPCookieSecure] isEqual:@""];
	_httpOnly = [p[@"HttpOnly"] boolValue];
	_comment = [p[NSHTTPCookieComment] copy];
	id cu = p[NSHTTPCookieCommentURL];
	_commentURL = [cu isKindOfClass:[NSString class]] ? [NSURL URLWithString:cu] : cu;
	_ports = @[];
	NSString *port = p[NSHTTPCookiePort];
	if (port && _version) {
		NSMutableArray *a = [NSMutableArray array];
		for (NSString *s in [port componentsSeparatedByString:@","])
			[a addObject:@(s.intValue)];
		_ports = a;
	}
	NSString *same = [p[NSHTTPCookieSameSitePolicy] lowercaseString];
	if ([same isEqual:@"lax"] || [same isEqual:@"strict"])
		_sameSite = same;
	id e = p[NSHTTPCookieExpires];
	if ([e isKindOfClass:[NSString class]])
		e = cookieDate(e);
	if (p[NSHTTPCookieMaximumAge] && (_version || _fromHeader))
		e = [NSDate dateWithTimeIntervalSinceNow:[p[NSHTTPCookieMaximumAge] doubleValue]];
	_expires = limited(e);
	_discard = [p[NSHTTPCookieDiscard] boolValue];
	_created = [NSDate date];
	_properties = [p copy];
	return self;
}

- (NSDictionary *)properties
{
	NSMutableDictionary *p = [_properties mutableCopy] ?: [NSMutableDictionary dictionary];
	p[NSHTTPCookieName] = _name;
	p[NSHTTPCookieValue] = _value;
	p[NSHTTPCookieDomain] = _domain;
	p[NSHTTPCookiePath] = _path;
	if (_expires)
		p[NSHTTPCookieExpires] = _expires;
	p[@"Created"] = @(_created.timeIntervalSinceReferenceDate);
	if (self.sessionOnly)
		p[NSHTTPCookieDiscard] = @"TRUE";
	return p;
}
- (NSUInteger)version { return _version; }
- (NSString *)name { return _name; }
- (NSString *)value { return _value; }
- (NSDate *)expiresDate { return _expires; }
- (BOOL)isSessionOnly { return _expires == nil || _discard; }
- (NSString *)domain { return _domain; }
- (NSString *)path { return _path; }
- (BOOL)isSecure { return _secure; }
- (BOOL)isHTTPOnly { return _httpOnly; }
- (NSString *)comment { return _comment; }
- (NSURL *)commentURL { return _commentURL; }
- (NSArray *)portList { return _ports; }
- (NSHTTPCookieStringPolicy)sameSitePolicy { return _sameSite; }
- (NSString *)description
{
	return [NSString stringWithFormat:@"<NSHTTPCookie name:%@ value:%@ domain:%@ path:%@ expiresDate:%@>", _name, _value, _domain, _path, _expires];
}
- (BOOL)isEqual:(id)o
{
	if (![o isKindOfClass:[NSHTTPCookie class]])
		return NO;
	NSHTTPCookie *c = o;
	return [c.name isEqual:_name] && [c.value isEqual:_value] && [c.domain isEqual:_domain] && [c.path isEqual:_path];
}
- (NSUInteger)hash { return _name.hash ^ _domain.hash ^ _path.hash; }

+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies
{
	if (!cookies.count)
		return @{};
	NSMutableArray *a = [NSMutableArray array];
	for (NSHTTPCookie *c in cookies)
		[a addObject:[NSString stringWithFormat:@"%@=%@", c.name, c.value]];
	return @{@"Cookie": [a componentsJoinedByString:@"; "]};
}

/* one cookie of a Set-Cookie header */
static NSHTTPCookie *parseOne(NSString *text, NSURL *url)
{
	NSArray *parts = [text componentsSeparatedByString:@";"];
	NSString *first = parts[0];
	NSRange eq = [first rangeOfString:@"="];
	if (eq.location == NSNotFound)
		return nil;
	NSString *name = trim([first substringToIndex:eq.location]), *value = trim([first substringFromIndex:eq.location + 1]);
	if (!name.length)
		return nil;
	NSMutableDictionary *p = [NSMutableDictionary dictionary];
	p[NSHTTPCookieName] = name;
	p[NSHTTPCookieValue] = value;
	BOOL maxAge = NO, httpOnly = NO, secure = NO;
	for (NSUInteger i = 1; i < parts.count; i++) {
		NSString *a = parts[i];
		NSRange e = [a rangeOfString:@"="];
		NSString *k = trim(e.location == NSNotFound ? a : [a substringToIndex:e.location]).lowercaseString;
		NSString *v = e.location == NSNotFound ? @"" : trim([a substringFromIndex:e.location + 1]);
		if (![k isEqual:@"port"] && v.length >= 2 && [v hasPrefix:@"\""] && [v hasSuffix:@"\""])
			v = [v substringWithRange:NSMakeRange(1, v.length - 2)];
		if ([k isEqual:@"domain"] && v.length)
			p[NSHTTPCookieDomain] = v.lowercaseString;
		else if ([k isEqual:@"path"] && v.length)
			p[NSHTTPCookiePath] = v;
		else if ([k isEqual:@"secure"])
			secure = YES;
		else if ([k isEqual:@"httponly"])
			httpOnly = YES;
		else if ([k isEqual:@"max-age"]) {
			p[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSinceNow:v.doubleValue];
			maxAge = YES;
		} else if ([k isEqual:@"expires"] && !maxAge) {
			NSDate *d = cookieDate(v);
			if (d)
				p[NSHTTPCookieExpires] = d;
		} else if ([k isEqual:@"samesite"])
			p[NSHTTPCookieSameSitePolicy] = v;
		else if ([k isEqual:@"version"])
			p[NSHTTPCookieVersion] = v;
		else if ([k isEqual:@"comment"])
			p[NSHTTPCookieComment] = v;
		else if ([k isEqual:@"commenturl"])
			p[NSHTTPCookieCommentURL] = v;
		else if ([k isEqual:@"port"])
			p[NSHTTPCookiePort] = v;
	}
	if (secure)
		p[NSHTTPCookieSecure] = @"TRUE";
	if (httpOnly)
		p[@"HttpOnly"] = @YES;
	/* a page that did not come over TLS cannot set a Secure cookie */
	if (secure && url.scheme && [url.scheme caseInsensitiveCompare:@"http"] == NSOrderedSame)
		return nil;
	NSString *domain = p[NSHTTPCookieDomain];
	if (domain)	/* whether the sender may use the domain is the storage's question */
		p[NSHTTPCookieDomain] = [domain hasPrefix:@"."] ? domain : [@"." stringByAppendingString:domain];
	else
		p[NSHTTPCookieDomain] = url.host.lowercaseString ?: @"";
	if (!p[NSHTTPCookiePath]) {
		NSString *path = url.path;
		NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch];
		p[NSHTTPCookiePath] = slash.location == NSNotFound || slash.location == 0 ? @"/" : [path substringToIndex:slash.location];
	}
	NSHTTPCookie *c = [[NSHTTPCookie alloc] initWithProperties:p];
	if (c)
		c->_fromHeader = YES;
	return c;
}

/* several Set-Cookie headers arrive joined by commas; the only comma inside a cookie that is kept is the one after the weekday of Expires */
+ (NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)fields forURL:(NSURL *)url
{
	NSString *header = CFNHeaderValue(fields, @"Set-Cookie");
	NSMutableArray *out = [NSMutableArray array];
	if (!header)
		return out;
	NSMutableArray *pieces = [NSMutableArray array];
	BOOL date = NO;
	for (NSString *s in [header componentsSeparatedByString:@","]) {
		if (date)
			pieces[pieces.count - 1] = [NSString stringWithFormat:@"%@,%@", pieces.lastObject, s];
		else
			[pieces addObject:s];
		NSString *last = trim([s componentsSeparatedByString:@";"].lastObject).lowercaseString;
		date = [last hasPrefix:@"expires"] && [last rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == NSNotFound;
	}
	for (NSString *s in pieces) {
		NSHTTPCookie *c = parseOne(s, url);
		if (c)
			[out addObject:c];
	}
	return out;
}

@end

/* ---- the file ---- */

static void put32le(NSMutableData *d, uint32_t v) { v = OSSwapHostToLittleInt32(v); [d appendBytes:&v length:4]; }
static void put32be(NSMutableData *d, uint32_t v) { v = OSSwapHostToBigInt32(v); [d appendBytes:&v length:4]; }
static void putString(NSMutableData *d, NSString *s) { const char *c = s.UTF8String ?: ""; [d appendBytes:c length:strlen(c) + 1]; }

static NSData *record(NSHTTPCookie *c)
{
	uint32_t flags = F_ALWAYS | (c->_secure ? F_SECURE : 0) | (c->_httpOnly ? F_HTTPONLY : 0) | (c->_fromHeader ? F_FROM_HEADER : 0);
	if ([c->_sameSite isEqual:@"lax"])
		flags |= F_LAX;
	else if ([c->_sameSite isEqual:@"strict"])
		flags |= F_STRICT;
	else if (![[c->_properties[NSHTTPCookieSameSitePolicy] lowercaseString] isEqual:@"none"])
		flags |= F_UNSPECIFIED;
	NSMutableData *strings = [NSMutableData data];
	uint32_t off[6] = {0}, base = 56;
	if (c->_ports.count) {
		uint16_t port = [c->_ports[0] unsignedShortValue];
		[strings appendBytes:&port length:2];
	}
	if (c->_comment) { off[4] = base + (uint32_t)strings.length; putString(strings, c->_comment); }
	if (c->_commentURL) { off[5] = base + (uint32_t)strings.length; putString(strings, c->_commentURL.absoluteString); }
	off[0] = base + (uint32_t)strings.length; putString(strings, c->_domain);
	off[1] = base + (uint32_t)strings.length; putString(strings, c->_name);
	off[2] = base + (uint32_t)strings.length; putString(strings, c->_path);
	off[3] = base + (uint32_t)strings.length; putString(strings, c->_value);
	NSData *plist = [NSPropertyListSerialization dataWithPropertyList:@{@"AccessTime": @(c->_created.timeIntervalSinceReferenceDate)} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
	[strings appendData:plist];
	NSMutableData *r = [NSMutableData data];
	put32le(r, base + (uint32_t)strings.length);
	put32le(r, (uint32_t)c->_version);
	put32le(r, flags);
	put32le(r, c->_ports.count ? 1 : 0);
	for (int i = 0; i < 6; i++)
		put32le(r, off[i]);
	double expiry = c->_expires.timeIntervalSinceReferenceDate, created = c->_created.timeIntervalSinceReferenceDate;
	[r appendBytes:&expiry length:8];
	[r appendBytes:&created length:8];
	[r appendData:strings];
	return r;
}

static NSData *fileData(NSArray *cookies, NSUInteger policy)
{
	NSMutableDictionary *domains = [NSMutableDictionary dictionary];
	NSMutableArray *order = [NSMutableArray array];
	for (NSHTTPCookie *c in cookies) {
		if (c.sessionOnly)
			continue;
		if (!domains[c.domain]) {
			domains[c.domain] = [NSMutableArray array];
			[order addObject:c.domain];
		}
		[domains[c.domain] addObject:record(c)];
	}
	NSMutableArray *pages = [NSMutableArray array];
	for (NSString *domain in order) {
		NSArray *records = domains[domain];
		NSMutableData *page = [NSMutableData data];
		put32be(page, 0x100);
		put32le(page, (uint32_t)records.count);
		uint32_t at = 12 + 4 * (uint32_t)records.count;
		for (NSData *r in records) {
			put32le(page, at);
			at += r.length;
		}
		put32le(page, 0);
		for (NSData *r in records)
			[page appendData:r];
		[pages addObject:page];
	}
	NSMutableData *d = [NSMutableData dataWithBytes:"cook" length:4];
	put32be(d, (uint32_t)pages.count);
	uint32_t sum = 0;
	for (NSData *p in pages)
		put32be(d, (uint32_t)p.length);
	for (NSData *p in pages) {
		const uint8_t *b = p.bytes;
		for (NSUInteger i = 0; i < p.length; i += 4)
			sum += b[i];
		[d appendData:p];
	}
	put32be(d, sum);
	const uint8_t footer[4] = {0x07, 0x17, 0x20, 0x05};
	[d appendBytes:footer length:4];
	NSData *plist = [NSPropertyListSerialization dataWithPropertyList:@{@"NSHTTPCookieAcceptPolicy": @(policy)} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
	put32be(d, (uint32_t)plist.length);
	[d appendData:plist];
	return d;
}

static NSArray *fileCookies(NSData *d)
{
	NSMutableArray *out = [NSMutableArray array];
	const uint8_t *b = d.bytes;
	NSUInteger len = d.length;
	if (len < 8 || memcmp(b, "cook", 4))
		return out;
	uint32_t n = OSReadBigInt32(b, 4);
	if (n > (len - 8) / 4)
		return out;
	NSUInteger at = 8 + 4 * (NSUInteger)n;
	for (uint32_t i = 0; i < n; i++) {
		NSUInteger size = OSReadBigInt32(b, 8 + 4 * i);
		if (size < 12 || size > len - at)
			return out;
		const uint8_t *p = b + at;
		at += size;
		uint32_t count = OSReadLittleInt32(p, 4);
		if (count > (size - 8) / 4)
			continue;
		for (uint32_t k = 0; k < count; k++) {
			uint32_t o = OSReadLittleInt32(p, 8 + 4 * k);
			if (o > size || size - o < 56)
				continue;
			const uint8_t *r = p + o;
			uint32_t rlen = OSReadLittleInt32(r, 0);
			if (rlen < 56 || rlen > size - o)
				continue;
			NSString *s[6];
			for (int j = 0; j < 6; j++) {
				uint32_t so = OSReadLittleInt32(r, 16 + 4 * j);
				const void *end = so && so < rlen ? memchr(r + so, 0, rlen - so) : NULL;
				s[j] = end ? [NSString stringWithUTF8String:(const char *)r + so] : nil;
			}
			double expiry, created;
			memcpy(&expiry, r + 40, 8);
			memcpy(&created, r + 48, 8);
			uint32_t flags = OSReadLittleInt32(r, 8), version = OSReadLittleInt32(r, 4);
			if (!s[0] || !s[1] || !s[2] || !s[3])
				continue;
			NSMutableDictionary *props = [@{NSHTTPCookieDomain: s[0], NSHTTPCookieName: s[1], NSHTTPCookiePath: s[2], NSHTTPCookieValue: s[3],
				NSHTTPCookieVersion: @(version)} mutableCopy];
			if (expiry) props[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSinceReferenceDate:expiry];
			if (flags & F_SECURE) props[NSHTTPCookieSecure] = @"TRUE";
			if (flags & F_HTTPONLY) props[@"HttpOnly"] = @YES;
			if ((flags & F_STRICT) == F_STRICT) props[NSHTTPCookieSameSitePolicy] = @"strict";
			else if (flags & F_LAX) props[NSHTTPCookieSameSitePolicy] = @"lax";
			else if (!(flags & F_UNSPECIFIED)) props[NSHTTPCookieSameSitePolicy] = @"none";
			if (s[4]) props[NSHTTPCookieComment] = s[4];
			if (s[5]) props[NSHTTPCookieCommentURL] = s[5];
			if (OSReadLittleInt32(r, 12) && rlen >= 58) props[NSHTTPCookiePort] = [NSString stringWithFormat:@"%u", OSReadLittleInt16(r, 56)];
			NSHTTPCookie *c = [[NSHTTPCookie alloc] initWithProperties:props];
			if (c) {
				c->_fromHeader = (flags & F_FROM_HEADER) != 0;
				c->_created = [NSDate dateWithTimeIntervalSinceReferenceDate:created];
				[out addObject:c];
			}
		}
	}
	return out;
}

/* ---- identifying data: what names a storage to another process ([0, accept policy, [], "%ident%", {urlstring}] for a file, [0, policy, [], "%mem%", count,
 * one page per cookie] for one in memory; macOS 26.7.2, urltest section "webkit") ---- */

static NSData *page(NSHTTPCookie *c)
{
	NSData *r = record(c);
	NSMutableData *page = [NSMutableData data];
	put32be(page, 0x100);
	put32le(page, 1);
	put32le(page, 16);
	put32le(page, 0);
	[page appendData:r];
	return page;
}

/* ---- the storage ---- */

@interface NSHTTPCookieStorage () {
@public
	NSMutableArray *_cookies;
	NSString *_file;	/* nil: in memory only (an ephemeral session) */
	NSHTTPCookieAcceptPolicy _policy;
	dispatch_queue_t _queue;
	BOOL _dirty;
}
@end

@implementation NSHTTPCookieStorage

- (instancetype)_initCFNFile:(NSString *)file
{
	if ((self = [super init])) {
		_queue = dispatch_queue_create("com.apple.CFNetwork.CookieStorage", NULL);
		_policy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
		_file = file;
		NSData *d = file ? [NSData dataWithContentsOfFile:file] : nil;
		_cookies = d ? [fileCookies(d) mutableCopy] : [NSMutableArray array];
	}
	return self;
}
- (instancetype)init { return [self _initCFNFile:nil]; }

- (NSData *)_cfnIdentifyingData
{
	[self _cfnSave];
	__block NSArray *list = nil;
	dispatch_sync(_queue, ^{
		NSMutableArray *a = [NSMutableArray arrayWithObjects:@0, @(self->_policy), @[], nil];
		if (self->_file) {
			[a addObject:@"%ident%"];
			[a addObject:@{@"urlstring": self->_file}];
		} else {
			[a addObject:@"%mem%"];
			[a addObject:@(self->_cookies.count)];
			for (NSHTTPCookie *c in self->_cookies)
				[a addObject:page(c)];
		}
		list = a;
	});
	return [NSPropertyListSerialization dataWithPropertyList:list format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}

+ (NSHTTPCookieStorage *)_cfnFromIdentifyingData:(NSData *)data
{
	NSArray *a = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
	if (![a isKindOfClass:[NSArray class]] || a.count < 5 || ![a[1] isKindOfClass:[NSNumber class]])
		return nil;
	NSHTTPCookieStorage *s = nil;
	if ([a[3] isEqual:@"%ident%"] && [a[4] isKindOfClass:[NSDictionary class]] && [a[4][@"urlstring"] isKindOfClass:[NSString class]]) {
		s = [[NSHTTPCookieStorage alloc] _initCFNFile:a[4][@"urlstring"]];
	} else if ([a[3] isEqual:@"%mem%"]) {
		s = [[NSHTTPCookieStorage alloc] _initCFNFile:nil];
		for (NSUInteger i = 5; i < a.count; i++) {
			if (![a[i] isKindOfClass:[NSData class]])
				continue;
			/* a page in the wrapping of a cookie file */
			NSMutableData *file = [NSMutableData dataWithBytes:"cook" length:4];
			put32be(file, 1);
			put32be(file, (uint32_t)[a[i] length]);
			[file appendData:a[i]];
			[s->_cookies addObjectsFromArray:fileCookies(file)];
		}
	}
	s->_policy = [a[1] unsignedIntegerValue];
	return s;
}

static NSHTTPCookieStorage *shared;

static void flushShared(void) { [shared _cfnSave]; }

+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/HTTPStorages"];
		shared = [[NSHTTPCookieStorage alloc] _initCFNFile:[dir stringByAppendingPathComponent:[CFNProcessName() stringByAppendingString:@".binarycookies"]]];
		atexit(flushShared);
	});
	return shared;
}

- (void)_cfnSave
{
	dispatch_sync(_queue, ^{
		if (!self->_dirty || !self->_file)
			return;
		[NSFileManager.defaultManager createDirectoryAtPath:self->_file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
		[fileData(self->_cookies, self->_policy) writeToFile:self->_file atomically:YES];
		self->_dirty = NO;
	});
}

/* on the queue: written a moment later, several changes at once */
- (void)_cfnChanged
{
	if (!_dirty && _file) {
		_dirty = YES;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ [self _cfnSave]; });
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		[NSNotificationCenter.defaultCenter postNotificationName:NSHTTPCookieManagerCookiesChangedNotification object:self];
	});
}

- (NSHTTPCookieAcceptPolicy)cookieAcceptPolicy { return _policy; }
- (void)setCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)p { _policy = p; }

- (NSArray *)cookies
{
	__block NSArray *a;
	dispatch_sync(_queue, ^{ a = [self->_cookies copy]; });
	return a;
}

static NSUInteger find(NSArray *a, NSHTTPCookie *c)
{
	for (NSUInteger i = 0; i < a.count; i++) {
		NSHTTPCookie *o = a[i];
		if ([o.name isEqual:c.name] && [o.domain isEqual:c.domain] && [o.path isEqual:c.path])
			return i;
	}
	return NSNotFound;
}

- (void)setCookie:(NSHTTPCookie *)cookie
{
	if (!cookie || _policy == NSHTTPCookieAcceptPolicyNever)
		return;
	dispatch_sync(_queue, ^{
		NSUInteger i = find(self->_cookies, cookie);
		if (i != NSNotFound)
			[self->_cookies removeObjectAtIndex:i];
		if (!cookie.expiresDate || cookie.expiresDate.timeIntervalSinceNow > 0)
			[self->_cookies addObject:cookie];
		else if (i == NSNotFound)
			return;
		[self _cfnChanged];
	});
}

- (void)deleteCookie:(NSHTTPCookie *)cookie
{
	dispatch_sync(_queue, ^{
		NSUInteger i = find(self->_cookies, cookie);
		if (i != NSNotFound) {
			[self->_cookies removeObjectAtIndex:i];
			[self _cfnChanged];
		}
	});
}

- (void)removeCookiesSinceDate:(NSDate *)date
{
	dispatch_sync(_queue, ^{
		NSIndexSet *s = [self->_cookies indexesOfObjectsPassingTest:^BOOL(NSHTTPCookie *c, NSUInteger i, BOOL *stop) { return [c->_created compare:date] != NSOrderedAscending; }];
		[self->_cookies removeObjectsAtIndexes:s];
		[self _cfnChanged];
	});
}

- (NSArray *)cookiesForURL:(NSURL *)url
{
	NSString *host = url.host.lowercaseString, *path = url.path.length ? url.path : @"/";
	BOOL secure = [url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame || [url.scheme caseInsensitiveCompare:@"wss"] == NSOrderedSame;
	NSMutableArray *a = [NSMutableArray array];
	if (!host)
		return a;
	for (NSHTTPCookie *c in self.cookies) {
		NSString *d = c.domain, *p = c.path;
		if ([d hasPrefix:@"."]) {
			if (![host isEqual:[d substringFromIndex:1]] && ![host hasSuffix:d])
				continue;
		} else if (![host isEqual:d])
			continue;
		if (![path isEqual:p] && !([path hasPrefix:p] && ([p hasSuffix:@"/"] || [path characterAtIndex:p.length] == '/')))
			continue;
		if ((c.secure && !secure) || (c.expiresDate && c.expiresDate.timeIntervalSinceNow <= 0))
			continue;
		[a addObject:c];
	}
	[a sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSHTTPCookie *x, NSHTTPCookie *y) {
		if (x.path.length != y.path.length)
			return x.path.length > y.path.length ? NSOrderedAscending : NSOrderedDescending;
		return [x.name compare:y.name];
	}];
	return a;
}

- (NSArray *)sortedCookiesUsingDescriptors:(NSArray *)d { return [self.cookies sortedArrayUsingDescriptors:d]; }

- (void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main
{
	if (_policy == NSHTTPCookieAcceptPolicyNever)
		return;
	if (_policy == NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain && main.host) {
		/* the last two labels of the host: the site */
		NSString *(^site)(NSString *) = ^NSString *(NSString *h) {
			NSArray *l = [h.lowercaseString componentsSeparatedByString:@"."];
			return l.count > 2 ? [[l subarrayWithRange:NSMakeRange(l.count - 2, 2)] componentsJoinedByString:@"."] : h.lowercaseString;
		};
		if (![site(url.host) isEqual:site(main.host)])
			return;
	}
	NSString *from = url.host.lowercaseString;
	for (NSHTTPCookie *c in cookies) {
		NSString *d = c.domain;
		/* only a domain the sender belongs to */
		if (from && !([d hasPrefix:@"."] ? [from isEqual:[d substringFromIndex:1]] || [from hasSuffix:d] : [from isEqual:d]))
			continue;
		[self setCookie:c];
	}
}

@end
