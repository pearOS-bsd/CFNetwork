/*
 * The store of HTTP alternative services (RFC 7838): _NSHTTPAlternativeServicesStorage, its entries and filters.  Ours, BSD-2-Clause.  Behaviour: what macOS
 * 26.7.2 does (urltest section "webkit"), also that a "persistent" store writes nothing there and starts empty.  The loader does not speak HTTP/3 and adds
 * no entries of its own.
 */
#import "URLInternal.h"

static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }

@implementation _NSHTTPAlternativeServiceEntry
@synthesize host = _host, alternateHost = _alternateHost, partition = _partition, port = _port, alternatePort = _alternatePort, serviceType = _serviceType, expirationDate = _expirationDate;

- (instancetype)init
{
	if ((self = [super init]))
		_expirationDate = [NSDate dateWithTimeIntervalSinceNow:24 * 60 * 60];
	return self;
}
- (id)copyWithZone:(NSZone *)zone
{
	_NSHTTPAlternativeServiceEntry *e = [[[self class] alloc] init];
	e.host = _host; e.alternateHost = _alternateHost; e.partition = _partition;
	e.port = _port; e.alternatePort = _alternatePort; e.serviceType = _serviceType; e.expirationDate = _expirationDate;
	return e;
}
/* one entry per origin, kind and partition */
- (BOOL)isEqual:(id)other
{
	if (![other isKindOfClass:[_NSHTTPAlternativeServiceEntry class]])
		return NO;
	_NSHTTPAlternativeServiceEntry *e = other;
	return same(_host, e.host) && _port == e.port && _serviceType == e.serviceType && same(_partition, e.partition);
}
- (NSUInteger)hash { return _host.hash ^ (NSUInteger)_port ^ (NSUInteger)_serviceType ^ _partition.hash; }
- (NSString *)description
{
	return [NSString stringWithFormat:@"<_NSHTTPAlternativeServiceEntry> {\n \t\t\tHost = %@ \n \t\t\tPort = %ld \n \t\t\tPartition = %@ \n \t\t\tAlternate-Host = %@ \n \t\t\tAlternate-Port = %ld \n \t\t\tExpiration = %@ \n} ",
		_host, (long)_port, _partition, _alternateHost, (long)_alternatePort, _expirationDate];
}
@end

@implementation _NSHTTPAlternativeServicesFilter
@synthesize host = _host, partition = _partition, port = _port;
+ (instancetype)emptyFilter { return [[self alloc] init]; }
- (id)copyWithZone:(NSZone *)zone
{
	_NSHTTPAlternativeServicesFilter *f = [[[self class] alloc] init];
	f.host = _host; f.partition = _partition; f.port = _port;
	return f;
}
@end

@implementation _NSHTTPAlternativeServicesStorage {
	NSMutableArray *_entries;
	NSMutableArray *_added;	/* when each entry came */
	NSURL *_path;
	BOOL _canSuspendLocked;
}
@synthesize path = _path, canSuspendLocked = _canSuspendLocked;

- (instancetype)initInMemoryStore
{
	if ((self = [super init])) {
		_entries = [NSMutableArray array];
		_added = [NSMutableArray array];
	}
	return self;
}
- (instancetype)initPersistentStoreWithURL:(NSURL *)url
{
	if ((self = [self initInMemoryStore]))
		_path = [url copy];
	return self;
}
+ (instancetype)sharedPersistentStore
{
	static _NSHTTPAlternativeServicesStorage *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [[_NSHTTPAlternativeServicesStorage alloc] initInMemoryStore]; });
	return shared;
}
- (id)underlyingStorage { return nil; }

- (NSArray *)entries { @synchronized (self) { return [_entries copy]; } }

- (void)storeHTTPServiceEntry:(_NSHTTPAlternativeServiceEntry *)entry
{
	if (!entry)
		return;
	@synchronized (self) {
		NSUInteger at = [_entries indexOfObject:entry];
		if (at != NSNotFound) {
			/* the one there stays unless the new one lives longer, or says the service is over (macOS 26.7.2, Zword) */
			NSDate *until = entry.expirationDate;
			if (until.timeIntervalSinceNow > 0 && [until timeIntervalSinceDate:[_entries[at] expirationDate]] < 0.001)
				return;
			[_entries removeObjectAtIndex:at];
			[_added removeObjectAtIndex:at];
		}
		[_entries addObject:[entry copy]];
		[_added addObject:[NSDate date]];
	}
}

/* a host goes with a port (one without the other finds nothing); without either every entry is found, whatever the partition says */
- (NSArray *)HTTPServiceEntriesWithFilter:(_NSHTTPAlternativeServicesFilter *)filter
{
	NSMutableArray *found = [NSMutableArray array];
	NSDate *now = [NSDate date];
	@synchronized (self) {
		for (_NSHTTPAlternativeServiceEntry *e in _entries) {
			if ([e.expirationDate compare:now] != NSOrderedDescending)
				continue;
			if ((filter.host || filter.port) && !(same(e.host, filter.host) && e.port == filter.port && same(e.partition, filter.partition)))
				continue;
			[found addObject:e];
		}
	}
	return found;
}

- (void)_cfnRemove:(BOOL (^)(_NSHTTPAlternativeServiceEntry *, NSDate *))match
{
	@synchronized (self) {
		for (NSUInteger i = _entries.count; i-- > 0;)
			if (match(_entries[i], _added[i])) {
				[_entries removeObjectAtIndex:i];
				[_added removeObjectAtIndex:i];
			}
	}
}
- (void)removeHTTPAlternativeServiceEntriesWithHost:(NSString *)host port:(NSInteger)port
{
	[self _cfnRemove:^BOOL(_NSHTTPAlternativeServiceEntry *e, NSDate *added) { return same(e.host, host) && e.port == port; }];
}
- (void)removeHTTPAlternativeServiceEntriesWithHost:(NSString *)host partition:(NSString *)partition port:(NSInteger)port serviceType:(NSInteger)type
{
	[self _cfnRemove:^BOOL(_NSHTTPAlternativeServiceEntry *e, NSDate *added) { return same(e.host, host) && e.port == port && e.serviceType == type && same(e.partition, partition); }];
}
- (void)removeHTTPAlternativeServiceEntriesWithRegistrableDomain:(NSString *)domain
{
	NSString *d = domain.lowercaseString, *below = [@"." stringByAppendingString:d ?: @""];
	[self _cfnRemove:^BOOL(_NSHTTPAlternativeServiceEntry *e, NSDate *added) { NSString *h = e.host.lowercaseString; return [h isEqual:d] || [h hasSuffix:below]; }];
}
- (void)removeHTTPAlternativeServiceEntriesCreatedAfterDate:(NSDate *)date
{
	[self _cfnRemove:^BOOL(_NSHTTPAlternativeServiceEntry *e, NSDate *added) { return [added compare:date] != NSOrderedAscending; }];
}

@end
