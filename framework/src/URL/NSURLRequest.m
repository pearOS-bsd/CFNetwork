/* NSURLRequest and NSMutableURLRequest.  Ours, BSD-2-Clause. */
#import "URLInternal.h"

NSString *CFNHeaderKey(NSDictionary *headers, NSString *name)
{
	for (NSString *k in headers)
		if ([k caseInsensitiveCompare:name] == NSOrderedSame)
			return k;
	return nil;
}

NSString *CFNHeaderValue(NSDictionary *headers, NSString *name)
{
	NSString *k = CFNHeaderKey(headers, name);
	return k ? headers[k] : nil;
}

/* the names of the headers HTTP defines are written as HTTP writes them, whatever the program typed */
NSString *CFNCanonicalHeader(NSString *name)
{
	static NSArray *known;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		known = @[@"Accept", @"Accept-Charset", @"Accept-Encoding", @"Accept-Language", @"Accept-Ranges", @"Age", @"Allow", @"Authorization", @"Cache-Control", @"Connection",
			@"Content-Disposition", @"Content-Encoding", @"Content-Language", @"Content-Length", @"Content-Location", @"Content-Range", @"Content-Type", @"Cookie", @"Date", @"ETag",
			@"Expect", @"Expires", @"From", @"Host", @"If-Match", @"If-Modified-Since", @"If-None-Match", @"If-Range", @"If-Unmodified-Since", @"Last-Modified", @"Location",
			@"Max-Forwards", @"Pragma", @"Proxy-Authenticate", @"Proxy-Authorization", @"Range", @"Referer", @"Retry-After", @"Server", @"Set-Cookie", @"TE", @"Trailer",
			@"Transfer-Encoding", @"Upgrade", @"User-Agent", @"Vary", @"Via", @"Warning", @"WWW-Authenticate"];
	});
	for (NSString *k in known)
		if ([k caseInsensitiveCompare:name] == NSOrderedSame)
			return k;
	return name;
}

@interface NSURLRequest () {
@public
	NSURL *_url, *_mainDocumentURL;
	NSString *_method;
	NSMutableDictionary *_headers;
	NSData *_body;
	NSInputStream *_stream;
	NSTimeInterval _timeout;
	NSURLRequestCachePolicy _policy;
	NSURLRequestNetworkServiceType _service;
	BOOL _cookies, _pipelining, _cellular, _expensive, _constrained;
	NSDictionary *_properties;
}
@end

static void copyInto(NSURLRequest *to, NSURLRequest *from)
{
	to->_url = from->_url;
	to->_mainDocumentURL = from->_mainDocumentURL;
	to->_method = from->_method;
	to->_headers = [from->_headers mutableCopy];
	to->_body = from->_body;
	to->_stream = from->_stream;
	to->_timeout = from->_timeout;
	to->_policy = from->_policy;
	to->_service = from->_service;
	to->_cookies = from->_cookies;
	to->_pipelining = from->_pipelining;
	to->_cellular = from->_cellular;
	to->_expensive = from->_expensive;
	to->_constrained = from->_constrained;
	to->_properties = from->_properties;
}

@implementation NSURLRequest

+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)requestWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
+ (instancetype)requestWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)t
{
	return [[self alloc] initWithURL:url cachePolicy:policy timeoutInterval:t];
}
- (instancetype)initWithURL:(NSURL *)url { return [self initWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:60]; }
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)t
{
	if ((self = [super init])) {
		_url = [url copy];
		_policy = policy;
		_timeout = t;
		_method = @"GET";
		_cookies = _cellular = _expensive = _constrained = YES;
	}
	return self;
}
- (instancetype)init { return [self initWithURL:nil]; }

- (id)copyWithZone:(NSZone *)zone
{
	if (![self isKindOfClass:[NSMutableURLRequest class]])
		return self;
	NSURLRequest *r = [[NSURLRequest allocWithZone:zone] init];
	copyInto(r, self);
	return r;
}
- (id)mutableCopyWithZone:(NSZone *)zone
{
	NSMutableURLRequest *r = [[NSMutableURLRequest allocWithZone:zone] init];
	copyInto(r, self);
	return r;
}

- (void)_cfnSetPipelining:(BOOL)v { _pipelining = v; }
- (id)_cfnProperty:(NSString *)key { return _properties[key]; }
- (void)_cfnSetProperty:(id)value forKey:(NSString *)key
{
	NSMutableDictionary *d = [_properties mutableCopy] ?: [NSMutableDictionary dictionary];
	d[key] = value;
	_properties = d.count ? d : nil;
}

- (NSURL *)URL { return _url; }
- (NSURL *)mainDocumentURL { return _mainDocumentURL; }
- (NSURLRequestCachePolicy)cachePolicy { return _policy; }
- (NSTimeInterval)timeoutInterval { return _timeout; }
- (NSURLRequestNetworkServiceType)networkServiceType { return _service; }
- (BOOL)allowsCellularAccess { return _cellular; }
- (BOOL)allowsExpensiveNetworkAccess { return _expensive; }
- (BOOL)allowsConstrainedNetworkAccess { return _constrained; }
- (NSString *)HTTPMethod { return _method; }
- (NSDictionary *)allHTTPHeaderFields { return _headers ? [_headers copy] : nil; }
- (NSString *)valueForHTTPHeaderField:(NSString *)field { return CFNHeaderValue(_headers, field); }
- (NSData *)HTTPBody { return _body; }
- (NSInputStream *)HTTPBodyStream { return _stream; }
- (BOOL)HTTPShouldHandleCookies { return _cookies; }
- (BOOL)HTTPShouldUsePipelining { return _pipelining; }

- (BOOL)isEqual:(id)other
{
	if (other == self)
		return YES;
	if (![other isKindOfClass:[NSURLRequest class]])
		return NO;
	NSURLRequest *o = other;
	return (_url == o->_url || [_url isEqual:o->_url]) && (_method == o->_method || [_method isEqual:o->_method]) && (_body == o->_body || [_body isEqual:o->_body]) &&
		(_headers == o->_headers || [_headers isEqual:o->_headers]) && _policy == o->_policy && _timeout == o->_timeout && _cookies == o->_cookies &&
		(_properties == o->_properties || [_properties isEqual:o->_properties]);
}
- (NSUInteger)hash { return _url.hash ^ _method.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> { URL: %@ }", NSStringFromClass([self class]), (void *)self, _url]; }

- (void)encodeWithCoder:(NSCoder *)c
{
	[c encodeObject:_url forKey:@"NSURL"];
	[c encodeObject:_method forKey:@"NSHTTPMethod"];
	[c encodeObject:_headers forKey:@"NSHTTPHeaders"];
	[c encodeObject:_body forKey:@"NSHTTPBody"];
	[c encodeDouble:_timeout forKey:@"NSTimeout"];
	[c encodeInteger:_policy forKey:@"NSCachePolicy"];
}
- (instancetype)initWithCoder:(NSCoder *)c
{
	self = [self initWithURL:[c decodeObjectOfClass:[NSURL class] forKey:@"NSURL"] cachePolicy:[c decodeIntegerForKey:@"NSCachePolicy"] timeoutInterval:[c decodeDoubleForKey:@"NSTimeout"]];
	_method = [c decodeObjectOfClass:[NSString class] forKey:@"NSHTTPMethod"] ?: @"GET";
	_headers = [[c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"NSHTTPHeaders"] mutableCopy];
	_body = [c decodeObjectOfClass:[NSData class] forKey:@"NSHTTPBody"];
	return self;
}

@end

@implementation NSMutableURLRequest

- (id)copyWithZone:(NSZone *)zone { return [self mutableCopyWithZone:zone]; }	/* as macOS: a copy of a mutable request is mutable */
- (void)setURL:(NSURL *)url { _url = [url copy]; }
- (void)setMainDocumentURL:(NSURL *)url { _mainDocumentURL = [url copy]; }
- (void)setCachePolicy:(NSURLRequestCachePolicy)p { _policy = p; }
- (void)setTimeoutInterval:(NSTimeInterval)t { _timeout = t; }
- (void)setNetworkServiceType:(NSURLRequestNetworkServiceType)t { _service = t; }
- (void)setAllowsCellularAccess:(BOOL)v { _cellular = v; }
- (void)setAllowsExpensiveNetworkAccess:(BOOL)v { _expensive = v; }
- (void)setAllowsConstrainedNetworkAccess:(BOOL)v { _constrained = v; }
- (void)setHTTPMethod:(NSString *)m { _method = [m copy]; }
- (void)setHTTPBody:(NSData *)b { _body = [b copy]; _stream = nil; }
- (void)setHTTPBodyStream:(NSInputStream *)s { _stream = s; _body = nil; }
- (void)setHTTPShouldHandleCookies:(BOOL)v { _cookies = v; }
- (void)setHTTPShouldUsePipelining:(BOOL)v { _pipelining = v; }
- (void)setAllHTTPHeaderFields:(NSDictionary *)h
{
	for (NSString *k in h)
		[self setValue:h[k] forHTTPHeaderField:k];
}
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field
{
	NSString *k = CFNHeaderKey(_headers, field);
	if (value == nil) {
		if (k)
			[_headers removeObjectForKey:k];
		return;
	}
	if (!_headers)
		_headers = [NSMutableDictionary dictionary];
	if (k)
		[_headers removeObjectForKey:k];	/* the newest spelling of a name is kept */
	_headers[CFNCanonicalHeader(field)] = [value copy];
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field
{
	NSString *old = CFNHeaderValue(_headers, field);
	[self setValue:old ? [NSString stringWithFormat:@"%@,%@", old, value] : value forHTTPHeaderField:field];
}

@end
