/*
 * _NSHSTSStorage: the hosts that said they are only to be spoken to over TLS (RFC 6797).  Ours, BSD-2-Clause.  Behaviour and the file HSTS.plist: what
 * macOS 26.7.2 does (urltest section "hsts").
 */
#import "URLInternal.h"

#define SESSION @"com.apple.CFNetwork.defaultStorageSession"

/* whole top levels whose registry asks for TLS, as macOS has them built in */
static NSArray *preloaded(void)
{
	return [@"android app bank boo channel chrome dad day dev esq fly foo gle gmail google hangout ing insurance meet meme mov new nexus page phd play prof rsvp search youtube zip"
		componentsSeparatedByString:@" "];
}

static NSString *normalHost(NSString *host)
{
	host = host.lowercaseString;
	while ([host hasSuffix:@"."])
		host = [host substringToIndex:host.length - 1];
	return host;
}

static BOOL address(NSString *host)
{
	return [host rangeOfString:@":"].location != NSNotFound || [host rangeOfCharacterFromSet:[(NSCharacterSet *)[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet]].location == NSNotFound;
}

@implementation _NSHSTSStorage {
	NSMutableDictionary *_hosts;
	NSURL *_path;
}

- (instancetype)initInMemoryStore
{
	if ((self = [super init]))
		_hosts = [NSMutableDictionary dictionary];
	return self;
}
- (instancetype)initPersistentStoreWithURL:(NSURL *)folder
{
	if ((self = [self initInMemoryStore])) {
		_path = [folder URLByAppendingPathComponent:@"HSTS.plist"];
		NSData *d = [NSData dataWithContentsOfURL:_path];
		NSDictionary *all = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
		NSDictionary *mine = [all isKindOfClass:[NSDictionary class]] ? all[SESSION] : nil;
		if ([mine isKindOfClass:[NSDictionary class]])
			[_hosts addEntriesFromDictionary:mine];
	}
	return self;
}
+ (instancetype)sharedPersistentStore
{
	static _NSHSTSStorage *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:CFNProcessName()];
		[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
		shared = [[_NSHSTSStorage alloc] initPersistentStoreWithURL:[NSURL fileURLWithPath:dir]];
	});
	return shared;
}
- (NSURL *)path { return _path; }

/* with the lock held */
- (void)_save
{
	if (_path)
		[[NSPropertyListSerialization dataWithPropertyList:@{SESSION: _hosts} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] writeToURL:_path atomically:YES];
}

- (void)handleSTSHeader:(NSString *)header forURL:(NSURL *)url
{
	NSString *host = url.host;
	while ([host hasSuffix:@"."])
		host = [host substringToIndex:host.length - 1];
	if (!host.length || address(host))
		return;
	/* of several headers joined by commas the first counts; a directive named twice spoils the header */
	NSString *first = [header componentsSeparatedByString:@","].firstObject;
	NSMutableDictionary *said = [NSMutableDictionary dictionary];
	for (NSString *part in [first componentsSeparatedByString:@";"]) {
		NSArray *two = [part componentsSeparatedByString:@"="];
		NSString *name = [[two[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
		if (!name.length)
			continue;
		if (said[name])
			return;
		NSString *value = two.count > 1 ? [two[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";
		said[name] = [value stringByReplacingOccurrencesOfString:@"\"" withString:@""];
	}
	NSString *age = said[@"max-age"];
	if (!age.length || [age rangeOfCharacterFromSet:[(NSCharacterSet *)[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound)
		return;
	NSTimeInterval now = CFAbsoluteTimeGetCurrent(), seconds = age.doubleValue;
	@synchronized (self) {
		if (seconds == 0)
			[_hosts removeObjectForKey:host];
		else {
			NSMutableDictionary *entry = [@{@"Create Time": @(now), @"Expiry": @(now + seconds), @"HSTS Host": @YES} mutableCopy];
			if (said[@"includesubdomains"])
				entry[@"Include Subdomains"] = @YES;
			_hosts[host] = entry;
		}
		[self _save];
	}
}

- (BOOL)shouldPromoteHostToHTTPS:(NSString *)host isPreload:(BOOL *)preload
{
	if (preload)
		*preload = NO;
	host = normalHost(host);
	if (!host.length || address(host))
		return NO;
	NSString *name = host;
	@synchronized (self) {
		while (name.length) {
			NSDictionary *entry = _hosts[name];
			if (entry && [entry[@"Expiry"] doubleValue] > CFAbsoluteTimeGetCurrent() && (name == host || [entry[@"Include Subdomains"] boolValue]))
				return YES;
			NSRange dot = [name rangeOfString:@"."];
			if (dot.location == NSNotFound)
				break;
			name = [name substringFromIndex:NSMaxRange(dot)];
		}
	}
	if ([preloaded() containsObject:[host componentsSeparatedByString:@"."].lastObject]) {
		if (preload)
			*preload = YES;
		return YES;
	}
	return NO;
}
- (BOOL)shouldPromoteHostToHTTPS:(NSString *)host { return [self shouldPromoteHostToHTTPS:host isPreload:NULL]; }

- (NSArray *)nonPreloadedHosts { @synchronized (self) { return _hosts.allKeys; } }

/* as _CFNetworkCopyHSTSPolicies gives them: the expiry is a string */
- (NSDictionary *)_cfnPolicies
{
	NSMutableDictionary *out = [NSMutableDictionary dictionary];
	@synchronized (self) {
		for (NSString *host in _hosts) {
			NSMutableDictionary *p = [@{@"_kCFNetworkHSTSExpiry": [NSString stringWithFormat:@"%f", [_hosts[host][@"Expiry"] doubleValue]]} mutableCopy];
			if ([_hosts[host][@"Include Subdomains"] boolValue])
				p[@"_kCFNetworkHSTSIncludeSubDomains"] = @YES;
			out[host] = p;
		}
	}
	return out;
}

- (void)resetHSTSForHost:(NSString *)host
{
	@synchronized (self) {
		[_hosts removeObjectForKey:host];
		[self _save];
	}
}
- (void)resetHSTSHostsSinceDate:(NSDate *)date
{
	@synchronized (self) {
		for (NSString *host in _hosts.allKeys)
			if ([_hosts[host][@"Create Time"] doubleValue] >= date.timeIntervalSinceReferenceDate)
				[_hosts removeObjectForKey:host];
		[self _save];
	}
}

@end
