/*
 * Private functions of CFNetwork that programs of macOS import (sharingd, nsurlsessiond, nscurl, findmydeviced).  A CFURLRequestRef, CFURLResponseRef or
 * CFHTTPCookieStorageRef is the Objective-C object, as on macOS.  Ours, BSD-2-Clause.  Behaviour: what macOS 26.7.2 does (read with Zword; compared by
 * framework/test/urltest.m, section "private").
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#include <CommonCrypto/CommonDigest.h>
#include <objc/runtime.h>

/* ---- responses */
static char peerKey, messageKey;

void CFNSetPeerAddress(NSURLResponse *response, NSData *peer)
{
	if (response && peer)
		objc_setAssociatedObject(response, &peerKey, peer, OBJC_ASSOCIATION_RETAIN);
}

CFDataRef CFURLResponseCopyPeerAddress(CFTypeRef response)
{
	NSData *peer = objc_getAssociatedObject((__bridge id)response, &peerKey);
	return peer ? (CFDataRef)CFBridgingRetain(peer) : NULL;
}

/* the message is the response's own: the caller does not release it */
CFHTTPMessageRef CFURLResponseGetHTTPResponse(CFTypeRef response)
{
	id r = (__bridge id)response;
	if (![r respondsToSelector:@selector(statusCode)])
		return NULL;
	@synchronized (r) {
		id message = objc_getAssociatedObject(r, &messageKey);
		if (!message) {
			NSHTTPURLResponse *h = r;
			CFHTTPMessageRef m = CFHTTPMessageCreateResponse(NULL, h.statusCode, NULL, kCFHTTPVersion1_1);
			for (NSString *k in h.allHeaderFields)
				CFHTTPMessageSetHeaderFieldValue(m, (__bridge CFStringRef)k, (__bridge CFStringRef)[h.allHeaderFields[k] description]);
			message = CFBridgingRelease(m);
			objc_setAssociatedObject(r, &messageKey, message, OBJC_ASSOCIATION_RETAIN);
		}
		return (__bridge CFHTTPMessageRef)message;
	}
}

/* the request classes keep the flag in the common class */
/* ---- requests: the loader does not pipeline, so what is said about pipelining is only kept */
void CFURLRequestSetShouldPipelineHTTP(CFTypeRef request, Boolean pipeline, Boolean immutable)
{
	/* HTTPShouldUsePipelining tells what was set, also on a request that does not change otherwise */
	[(__bridge NSURLRequest *)request _cfnSetPipelining:pipeline];
}

void _CFURLRequestSetShouldPipelineNonIdempotentHTTP(CFTypeRef request, Boolean pipeline)
{
	[(__bridge NSURLRequest *)request _cfnSetProperty:@(pipeline) forKey:@"_CFNPipelineNonIdempotent"];
}

void _CFURLRequestSetShouldSkipPipelineProbe(CFTypeRef request, Boolean skip)
{
	[(__bridge NSURLRequest *)request _cfnSetProperty:@(skip) forKey:@"_CFNSkipPipelineProbe"];
}

void _CFURLRequestSetProtocolProperty(CFTypeRef request, CFStringRef key, CFTypeRef value)
{
	id v = (__bridge id)value;
	if (CFEqual(key, CFSTR("_kCFHTTPCookiePolicyPropertySiteForCookies")) && v) {
		if (![v isKindOfClass:[NSURL class]])
			return;
		v = [v absoluteString];
	}
	[(__bridge NSURLRequest *)request _cfnSetProperty:v forKey:(__bridge NSString *)key];
}

void _CFURLRequestSetAllowedProtocolTypes(CFTypeRef request, uint64_t types)
{
	[(__bridge NSURLRequest *)request _cfnSetProperty:@(types) forKey:@"_CFNAllowedProtocolTypes"];
}

Boolean _CFN_isSafeRequestForBackgroundDownload(NSURLRequest *request)
{
	NSString *scheme = request.URL.scheme.lowercaseString;
	return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
}

/* the first 8 bytes of the SHA-1 of the two, in hex: the name nsurlsessiond gives a download's file */
NSString *destinationURLFragment(NSURLRequest *request, NSString *prefix)
{
	NSString *both = [NSString stringWithFormat:@"%@%@", prefix, request.URL];
	const char *s = both.UTF8String;
	unsigned char digest[CC_SHA1_DIGEST_LENGTH];
	CC_SHA1(s, (CC_LONG)strlen(s), digest);
	NSMutableString *hex = [NSMutableString stringWithCapacity:40];
	for (int i = 0; i < 8; i++)
		[hex appendFormat:@"%02X", digest[i]];
	return hex;
}

long long estimatedPropertyListSize(id object)
{
	if ([object isKindOfClass:[NSString class]] || [object isKindOfClass:[NSData class]])
		return [object length];
	if ([object isKindOfClass:[NSNumber class]] || [object isKindOfClass:[NSDate class]])
		return 8;
	long long size = 0;
	if ([object isKindOfClass:[NSDictionary class]])
		for (id key in object)
			size += estimatedPropertyListSize(key) + estimatedPropertyListSize([object objectForKey:key]);
	else if ([object isKindOfClass:[NSArray class]])
		for (id item in object)
			size += estimatedPropertyListSize(item);
	return size;
}

/* ---- cookie storages */
@interface NSHTTPCookieStorage (CFNPrivate)
- (instancetype)_initCFNFile:(NSString *)file;
@end

CFTypeRef CFHTTPCookieStorageCreateFromFile(CFAllocatorRef allocator, CFURLRef file, CFTypeRef parent)
{
	NSString *path = [(__bridge NSURL *)file absoluteURL].path;
	return CFBridgingRetain([[NSHTTPCookieStorage alloc] _initCFNFile:path]);
}

/* a storage of this process tells of its changes by notification: there is nothing to put on a run loop */
void CFHTTPCookieStorageScheduleWithRunLoop(CFTypeRef storage, CFRunLoopRef runLoop, CFStringRef mode)
{
}

/* ---- Bonjour names: "instance._type._tcp.domain", with "\." and "\ddd" in the instance */
CFNetServiceRef _CFNetServiceCreateFromServiceName(CFAllocatorRef allocator, CFStringRef name)
{
	char full[1009];
	if (!name || !CFStringGetCString(name, full, sizeof(full), kCFStringEncodingUTF8))
		return NULL;
	NSMutableArray<NSString *> *labels = [NSMutableArray array];
	NSMutableData *label = [NSMutableData data];
	for (const char *p = full; ; p++) {
		if (*p == '\\' && p[1]) {
			if (p[1] >= '0' && p[1] <= '9' && p[2] >= '0' && p[2] <= '9' && p[3] >= '0' && p[3] <= '9') {
				char c = (char)((p[1] - '0') * 100 + (p[2] - '0') * 10 + (p[3] - '0'));
				[label appendBytes:&c length:1];
				p += 3;
			} else
				[label appendBytes:++p length:1];
		} else if (*p == '.' || !*p) {
			if (label.length) {
				NSString *s = [[NSString alloc] initWithData:label encoding:NSUTF8StringEncoding];
				if (!s)
					return NULL;
				[labels addObject:s];
			}
			label = [NSMutableData data];
			if (!*p)
				break;
		} else
			[label appendBytes:p length:1];
	}
	if (labels.count < 3 || ![labels[1] hasPrefix:@"_"] || ![labels[2] hasPrefix:@"_"])
		return NULL;
	NSString *type = [NSString stringWithFormat:@"%@.%@.", labels[1], labels[2]];
	NSString *domain = labels.count > 3 ? [[[labels subarrayWithRange:NSMakeRange(3, labels.count - 3)] componentsJoinedByString:@"."] stringByAppendingString:@"."] : @".";
	return CFNetServiceCreate(allocator, (__bridge CFStringRef)domain, (__bridge CFStringRef)type, (__bridge CFStringRef)labels[0], -1);
}

CFNetServiceRef _CFNetServiceCreateFromURL(CFAllocatorRef allocator, CFURLRef url)
{
	NSString *host = url ? CFBridgingRelease(CFURLCopyHostName(url)) : nil;
	return host ? _CFNetServiceCreateFromServiceName(allocator, (__bridge CFStringRef)host) : NULL;
}
