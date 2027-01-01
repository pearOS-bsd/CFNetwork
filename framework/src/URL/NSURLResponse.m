/* NSURLResponse and NSHTTPURLResponse.  Ours, BSD-2-Clause. */
#import "URLInternal.h"
#import <objc/runtime.h>

@interface NSURLResponse () {
@public
	NSURL *_url;
	NSString *_mime, *_encoding;
	long long _length;
}
@end

@interface NSHTTPURLResponse () {
@public
	NSInteger _status;
	NSDictionary *_fields;
}
@end

/* the parameters of "type/subtype; a=b; c="d"" */
static NSString *parameter(NSString *header, NSString *name)
{
	NSArray *parts = [header componentsSeparatedByString:@";"];
	for (NSUInteger i = 1; i < parts.count; i++) {
		NSString *p = [parts[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		NSRange eq = [p rangeOfString:@"="];
		if (eq.location == NSNotFound || [[p substringToIndex:eq.location] caseInsensitiveCompare:name] != NSOrderedSame)
			continue;
		NSString *v = [p substringFromIndex:eq.location + 1];
		return v;
	}
	return nil;
}

@implementation NSURLResponse

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithURL:(NSURL *)url MIMEType:(NSString *)mime expectedContentLength:(NSInteger)length textEncodingName:(NSString *)encoding
{
	if ((self = [super init])) {
		_url = [url copy];
		_mime = [mime copy];
		_length = length;
		_encoding = [encoding copy];
	}
	return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)_cfnSetExpectedContentLength:(long long)n { _length = n; }
- (void)_cfnSetMIMEType:(NSString *)m { _mime = [m copy]; }
- (NSURL *)URL { return _url; }
- (NSString *)MIMEType { return _mime; }
- (long long)expectedContentLength { return _length; }
- (NSString *)textEncodingName { return _encoding; }

/* the name of the Content-Disposition, else (when the type is known) the last part of the path or the host, with the extension of the type */
/* a program that asks a response that is not HTTP's for its status gets 200 from macOS, though the response does not say it responds to the question */
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s
{
	if (sel_isEqual(s, @selector(statusCode)))
		return [NSMethodSignature signatureWithObjCTypes:"q@:"];
	return [super methodSignatureForSelector:s];
}
- (void)forwardInvocation:(NSInvocation *)i
{
	if (!sel_isEqual(i.selector, @selector(statusCode)))
		return [super forwardInvocation:i];
	NSInteger status = 200;
	[i setReturnValue:&status];
}
- (NSString *)suggestedFilename
{
	NSString *name = nil;
	if ([self isKindOfClass:[NSHTTPURLResponse class]])
		name = parameter(CFNHeaderValue(((NSHTTPURLResponse *)self).allHeaderFields, @"Content-Disposition"), @"filename");
	if (name.length >= 2 && [name hasPrefix:@"\""] && [name hasSuffix:@"\""])
		name = [name substringWithRange:NSMakeRange(1, name.length - 2)];
	if (!name.length && _mime) {
		name = _url.path.lastPathComponent;
		if (!name.length || [name isEqualToString:@"/"])
			name = _url.host;
	}
	if (!name.length)
		return @"Unknown";	/* without an extension (macOS 27 adds one, 26.7.2 does not) */
	name = [[name stringByReplacingOccurrencesOfString:@"/" withString:@"_"] stringByReplacingOccurrencesOfString:@":" withString:@"_"];
	while ([name hasPrefix:@"."])
		name = [name substringFromIndex:1];
	static NSDictionary *extensions;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		extensions = @{@"text/html": @[@"html", @"htm"], @"text/plain": @[@"txt", @"text"], @"image/png": @[@"png"], @"image/jpeg": @[@"jpeg", @"jpg"], @"image/gif": @[@"gif"],
			@"application/json": @[@"json"], @"application/pdf": @[@"pdf"], @"application/zip": @[@"zip"], @"application/x-gzip": @[@"gz"], @"text/css": @[@"css"],
			@"text/xml": @[@"xml"], @"application/xml": @[@"xml"]};
	});
	/* a file keeps its name, but an archive is named as one */
	BOOL kept = _url.isFileURL && ![_mime isEqual:@"application/zip"] && ![_mime isEqual:@"application/x-gzip"];
	NSArray *ext = _mime && !kept ? extensions[_mime] : nil;
	if (ext && ![ext containsObject:name.pathExtension.lowercaseString])
		name = [name stringByAppendingPathExtension:ext[0]];
	return name;
}

- (NSDictionary *)_cfnArchive
{
	return @{@"url": _url.absoluteString ?: @"", @"mime": _mime ?: @"", @"length": @(_length), @"encoding": _encoding ?: @""};
}
+ (NSURLResponse *)_cfnResponseFromArchive:(NSDictionary *)a
{
	NSURL *url = [NSURL URLWithString:a[@"url"]];
	if (a[@"status"])
		return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:[a[@"status"] integerValue] HTTPVersion:@"HTTP/1.1" headerFields:a[@"headers"]];
	return [[NSURLResponse alloc] initWithURL:url MIMEType:[a[@"mime"] length] ? a[@"mime"] : nil expectedContentLength:[a[@"length"] integerValue]
		textEncodingName:[a[@"encoding"] length] ? a[@"encoding"] : nil];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[self _cfnArchive] forKey:@"response"]; }
- (instancetype)initWithCoder:(NSCoder *)c
{
	NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil];
	return (id)[NSURLResponse _cfnResponseFromArchive:[c decodeObjectOfClasses:classes forKey:@"response"]];
}

@end

@implementation NSHTTPURLResponse

- (instancetype)initWithURL:(NSURL *)url statusCode:(NSInteger)status HTTPVersion:(NSString *)version headerFields:(NSDictionary *)fields
{
	NSString *type = CFNHeaderValue(fields, @"Content-Type");
	NSString *mime = nil, *encoding = nil, *len = CFNHeaderValue(fields, @"Content-Length");
	if (type) {
		mime = [[[type componentsSeparatedByString:@";"].firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
		encoding = [parameter(type, @"charset") lowercaseString];
	}
	long long length = len ? len.longLongValue : -1;	/* "abc" is 0, as macOS */
	if ((self = [super initWithURL:url MIMEType:mime expectedContentLength:length textEncodingName:encoding])) {
		_status = status;
		NSMutableDictionary *h = [NSMutableDictionary dictionary];
		for (NSString *k in fields)
			h[CFNCanonicalHeader(k)] = fields[k];
		_fields = h;
	}
	return self;
}
- (NSInteger)statusCode { return _status; }
- (NSDictionary *)allHeaderFields { return _fields; }
- (NSString *)valueForHTTPHeaderField:(NSString *)field { return CFNHeaderValue(_fields, field); }

- (NSDictionary *)_cfnArchive
{
	NSMutableDictionary *d = [[super _cfnArchive] mutableCopy];
	d[@"status"] = @(_status);
	d[@"headers"] = _fields;
	return d;
}

+ (NSString *)localizedStringForStatusCode:(NSInteger)code
{
	static NSDictionary *names;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = @{@100: @"continue", @101: @"switching protocols", @200: @"no error", @201: @"created", @202: @"accepted", @203: @"non-authoritative information",
			@204: @"no content", @205: @"reset content", @206: @"partial content", @300: @"multiple choices", @301: @"moved permanently", @302: @"found", @303: @"see other",
			@304: @"not modified", @305: @"needs proxy", @307: @"temporarily redirected", @400: @"bad request", @401: @"unauthorized", @402: @"payment required",
			@403: @"forbidden", @404: @"not found", @405: @"method not allowed", @406: @"unacceptable", @407: @"proxy authentication required", @408: @"request timed out",
			@409: @"conflict", @410: @"no longer exists", @411: @"length required", @412: @"precondition failed", @413: @"request too large", @414: @"requested URL too long",
			@415: @"unsupported media type", @416: @"requested range not satisfiable", @417: @"expectation failed", @500: @"internal server error", @501: @"unimplemented",
			@502: @"bad gateway", @503: @"service unavailable", @504: @"gateway timed out", @505: @"unsupported version"};
	});
	NSString *s = names[@(code)];
	if (s)
		return s;
	if (code < 100 || code >= 600)
		return @"server error";
	return @[@"informational", @"success", @"redirected", @"client error", @"server error"][code / 100 - 1];
}

@end
