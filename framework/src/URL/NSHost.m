/*
 * NSHost, which on macOS is a class of CFNetwork.  Names and addresses come from the resolver (getaddrinfo, getnameinfo).
 * Ours, BSD-2-Clause.  Behaviour: what macOS 26.7.2 does, compared by framework/test/urltest.m (section nshost).
 */
#import <Foundation/Foundation.h>
#import <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <unistd.h>

@interface NSHost () {
@public
	NSString *_cfnKey;
	int _cfnKind;	/* 0 this computer, 1 a name, 2 an address */
	NSArray<NSString *> *_cfnNames, *_cfnAddresses;
}
@end

static NSString *numeric(const struct sockaddr *a)
{
	char b[NI_MAXHOST];
	return getnameinfo(a, a->sa_len, b, sizeof(b), NULL, 0, NI_NUMERICHOST) ? nil : @(b);
}

static NSString *nameOf(const struct sockaddr *a)
{
	char b[NI_MAXHOST];
	return getnameinfo(a, a->sa_len, b, sizeof(b), NULL, 0, NI_NAMEREQD) ? nil : @(b);
}

static void add(NSMutableArray *list, NSString *s)
{
	if (s && ![list containsObject:s])
		[list addObject:s];
}

@implementation NSHost

- (instancetype)initWithCFNKey:(NSString *)key kind:(int)kind
{
	if ((self = [super init])) {
		_cfnKey = [key copy];
		_cfnKind = kind;
	}
	return self;
}

+ (NSHost *)currentHost { return [[NSHost alloc] initWithCFNKey:nil kind:0]; }
+ (NSHost *)hostWithName:(NSString *)name { return [[NSHost alloc] initWithCFNKey:name kind:1]; }
+ (NSHost *)hostWithAddress:(NSString *)address { return [[NSHost alloc] initWithCFNKey:address kind:2]; }
+ (void)setHostCacheEnabled:(BOOL)flag {}
+ (BOOL)isHostCacheEnabled { return NO; }
+ (void)flushHostCache {}

- (void)_cfnResolve
{
	@synchronized (self) {
		if (_cfnAddresses)
			return;
		NSMutableArray *names = [NSMutableArray new], *addresses = [NSMutableArray new];
		if (_cfnKind == 0) {
			struct ifaddrs *all = NULL;
			char own[256] = "";
			gethostname(own, sizeof(own) - 1);
			if (own[0])
				add(names, @(own));
			NSString *local = CFBridgingRelease(SCDynamicStoreCopyLocalHostName(NULL));
			if (local)
				add(names, [local stringByAppendingString:@".local"]);
			if (!getifaddrs(&all)) {
				/* the loopback interface's addresses come last */
				for (int loopback = 0; loopback < 2; loopback++)
					for (struct ifaddrs *i = all; i; i = i->ifa_next)
						if (i->ifa_addr && (i->ifa_addr->sa_family == AF_INET || i->ifa_addr->sa_family == AF_INET6) && !(i->ifa_flags & IFF_LOOPBACK) == !loopback) {
							add(addresses, numeric(i->ifa_addr));
							if (loopback)
								add(names, nameOf(i->ifa_addr));
						}
				freeifaddrs(all);
			}
			/* a machine with no address has no name, whatever its host name (macOS 26.7.2's NSHost on pearOS without interfaces) */
			if (!addresses.count)
				[names removeAllObjects];
		} else if (_cfnKey) {
			struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_flags = _cfnKind == 2 ? AI_NUMERICHOST : 0 }, *found = NULL;
			if (!getaddrinfo(_cfnKey.UTF8String, NULL, &hints, &found)) {
				for (struct addrinfo *i = found; i; i = i->ai_next) {
					add(addresses, numeric(i->ai_addr));
					add(names, nameOf(i->ai_addr));
				}
				freeaddrinfo(found);
				if (_cfnKind == 1)
					add(names, _cfnKey);
			}
		}
		_cfnNames = names;
		_cfnAddresses = addresses;
	}
}

- (NSArray<NSString *> *)names { [self _cfnResolve]; return _cfnNames; }
- (NSArray<NSString *> *)addresses { [self _cfnResolve]; return _cfnAddresses; }
- (NSString *)name { return self.names.firstObject; }
- (NSString *)address { return self.addresses.firstObject; }
- (NSString *)localizedName
{
	if (_cfnKind != 0)
		return nil;
	NSString *computer = CFBridgingRelease(SCDynamicStoreCopyComputerName(NULL, NULL));
	char own[256] = "";
	/* with no computer name, the host name (read from -[NSHost localizedName] of macOS 26.7.2) */
	return computer ?: gethostname(own, sizeof(own) - 1) ? nil : @(own);
}

/* hosts that share an address are the same host */
- (BOOL)isEqualToHost:(NSHost *)other
{
	if (other == self)
		return YES;
	for (NSString *a in other.addresses)
		if ([self.addresses containsObject:a])
			return YES;
	return NO;
}
- (NSString *)description
{
	return [NSString stringWithFormat:@"NSHost %p <%@ %@>", self, self.names, self.addresses];
}

@end
