/*
 * NSCachedURLResponse and NSURLCache.  On disk as macOS keeps it: ~/Library/Caches/<bundle id or program>/Cache.db (SQLite, user_version 203, the tables
 * cfurl_cache_response, _blob_data, _receiver_data; response and request are property lists), bodies over 16 KB in fsCachedData/<UUID>.
 * Ours, BSD-2-Clause.
 */
#import "URLInternal.h"
#include <sqlite3.h>

#define IN_DB_LIMIT 16384

@interface NSCachedURLResponse () {
@public
	NSURLResponse *_response;
	NSData *_data;
	NSDictionary *_info;
	NSURLCacheStoragePolicy _policy;
}
@end

@implementation NSCachedURLResponse
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithResponse:(NSURLResponse *)r data:(NSData *)d { return [self initWithResponse:r data:d userInfo:nil storagePolicy:NSURLCacheStorageAllowed]; }
- (instancetype)initWithResponse:(NSURLResponse *)r data:(NSData *)d userInfo:(NSDictionary *)info storagePolicy:(NSURLCacheStoragePolicy)p
{
	if ((self = [super init])) {
		_response = [r copy];
		_data = [d copy];
		_info = [info copy];
		_policy = p;
	}
	return self;
}
- (NSURLResponse *)response { return _response; }
- (NSData *)data { return _data; }
- (NSDictionary *)userInfo { return _info; }
- (NSURLCacheStoragePolicy)storagePolicy { return _policy; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_response forKey:@"response"]; [c encodeObject:_data forKey:@"data"]; [c encodeInteger:_policy forKey:@"policy"]; }
- (instancetype)initWithCoder:(NSCoder *)c
{
	return [self initWithResponse:[c decodeObjectOfClass:[NSURLResponse class] forKey:@"response"] data:[c decodeObjectOfClass:[NSData class] forKey:@"data"]
		userInfo:nil storagePolicy:[c decodeIntegerForKey:@"policy"]];
}
@end

@interface NSURLCache () {
@public
	NSUInteger _memoryCapacity, _diskCapacity, _memoryUsage;
	NSString *_folder;
	NSMutableDictionary *_memory;
	NSMutableArray *_order;
	sqlite3 *_db;
	dispatch_queue_t _queue;
}
@end

/* ---- the property lists of a row ---- */

static NSDictionary *urlPlist(NSURL *u) { return @{@"_CFURLString": u.absoluteString, @"_CFURLStringType": @15}; }

static NSData *plist(id o) { return [NSPropertyListSerialization dataWithPropertyList:o format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL]; }

static NSData *responseBlob(NSURLResponse *r)
{
	id status = @0, headers = @"__CFURLResponseNullTokenString__";
	if ([r isKindOfClass:[NSHTTPURLResponse class]]) {
		NSDictionary *h = ((NSHTTPURLResponse *)r).allHeaderFields;
		NSMutableDictionary *m = [h mutableCopy];
		NSMutableDictionary *values = [NSMutableDictionary dictionary];
		for (NSString *k in h)
			values[k] = @[h[k]];
		m[@"__hhaa__"] = [@"\r\n\r\n" stringByAppendingString:[plist(values) base64EncodedStringWithOptions:0]];
		headers = m;
		status = @(((NSHTTPURLResponse *)r).statusCode);
	}
	/* a response without a type has no sixth and seventh element */
	NSMutableArray *a = [NSMutableArray arrayWithObjects:urlPlist(r.URL), @(NSDate.timeIntervalSinceReferenceDate), @0, status, headers, nil];
	if (r.MIMEType) {
		[a addObject:@"__CFURLResponseNullTokenString__"];
		[a addObject:r.MIMEType];
	}
	return plist(@{@"Version": @1, @"Array": a});
}

static NSData *requestBlob(NSURLRequest *q)
{
	id null = @"__CFURLRequestNullTokenString__";
	return plist(@{@"Version": @9, @"Array": @[@NO, urlPlist(q.URL), @(q.timeoutInterval), @(q.cachePolicy), q.mainDocumentURL ? urlPlist(q.mainDocumentURL) : null,
		@(q.HTTPShouldHandleCookies), @0, null, null, @YES, @NO, @0, @0.0, @0.0, @0, @-1]});
}

static NSURLResponse *responseFromBlob(NSData *d)
{
	NSDictionary *p = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
	NSArray *a = [p isKindOfClass:[NSDictionary class]] ? p[@"Array"] : nil;
	if (a.count < 5 || ![a[0] isKindOfClass:[NSDictionary class]])
		return nil;
	NSURL *url = [NSURL URLWithString:a[0][@"_CFURLString"]];
	if (!url)
		return nil;
	if ([a[4] isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *h = [a[4] mutableCopy];
		[h removeObjectForKey:@"__hhaa__"];
		return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:[a[3] integerValue] HTTPVersion:@"HTTP/1.1" headerFields:h];
	}
	return [[NSURLResponse alloc] initWithURL:url MIMEType:a.count > 6 ? a[6] : nil expectedContentLength:-1 textEncodingName:nil];
}

/* ---- the cache ---- */

@implementation NSURLCache

- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk diskPath:(NSString *)path
{
	if ((self = [super init])) {
		_memoryCapacity = memory;
		_diskCapacity = disk && disk < CFN_MIN_DISK ? CFN_MIN_DISK : disk;
		NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
		_folder = path.absolutePath ? [path copy] : [[caches stringByAppendingPathComponent:CFNProcessName()] stringByAppendingPathComponent:path ?: @""];
		_memory = [NSMutableDictionary dictionary];
		_order = [NSMutableArray array];
		_queue = dispatch_queue_create("com.apple.CFNetwork.Cache", NULL);
	}
	return self;
}
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk directoryURL:(NSURL *)url
{
	return [self initWithMemoryCapacity:memory diskCapacity:disk diskPath:url.path];
}
- (instancetype)init { return [self initWithMemoryCapacity:512000 diskCapacity:10000000 diskPath:nil]; }

static NSURLCache *shared;

/* made on first use; its capacities are those of the interface that asked first */
static NSURLCache *sharedCache(NSUInteger memory, NSUInteger disk)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		if (!shared) {
			shared = [[NSURLCache alloc] initWithMemoryCapacity:memory diskCapacity:disk diskPath:nil];
			shared->_diskCapacity = disk;
		}
	});
	return shared;
}
+ (NSURLCache *)sharedURLCache { return sharedCache(512000, 20000000); }
+ (NSURLCache *)_cfnSharedForCFURLCache { return sharedCache(4 << 20, CFN_MIN_DISK); }
+ (void)setSharedURLCache:(NSURLCache *)c { shared = c; }

/* on the queue */
- (sqlite3 *)_cfnDatabase
{
	if (_db || !_diskCapacity)
		return _db;
	[NSFileManager.defaultManager createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
	if (sqlite3_open([_folder stringByAppendingPathComponent:@"Cache.db"].fileSystemRepresentation, &_db) != SQLITE_OK) {
		sqlite3_close(_db);
		_db = NULL;
		return NULL;
	}
	sqlite3_busy_timeout(_db, 2000);
	sqlite3_exec(_db,
		"PRAGMA auto_vacuum=2; PRAGMA journal_mode=WAL;"
		"CREATE TABLE IF NOT EXISTS cfurl_cache_response(entry_ID INTEGER PRIMARY KEY AUTOINCREMENT UNIQUE, version INTEGER, hash_value INTEGER, storage_policy INTEGER, request_key TEXT UNIQUE, time_stamp NOT NULL DEFAULT CURRENT_TIMESTAMP, partition TEXT);"
		"CREATE TABLE IF NOT EXISTS cfurl_cache_blob_data(entry_ID INTEGER PRIMARY KEY, response_object BLOB, request_object BLOB, proto_props BLOB, user_info BLOB);"
		"CREATE TABLE IF NOT EXISTS cfurl_cache_receiver_data(entry_ID INTEGER PRIMARY KEY, isDataOnFS INTEGER, receiver_data BLOB);"
		"CREATE INDEX IF NOT EXISTS request_key_index ON cfurl_cache_response(request_key);"
		"CREATE INDEX IF NOT EXISTS time_stamp_index ON cfurl_cache_response(time_stamp);"
		"CREATE INDEX IF NOT EXISTS proto_props_index ON cfurl_cache_blob_data(entry_ID);"
		"CREATE INDEX IF NOT EXISTS receiver_data_index ON cfurl_cache_receiver_data(entry_ID);"
		"PRAGMA user_version=203;", NULL, NULL, NULL);
	return _db;
}

static void run(sqlite3 *db, const char *sql, NSArray *args, void (^row)(sqlite3_stmt *))
{
	sqlite3_stmt *s = NULL;
	if (!db || sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK)
		return;
	int i = 1;
	for (id a in args) {
		if ([a isKindOfClass:[NSData class]])
			sqlite3_bind_blob(s, i, [a bytes], (int)[a length], SQLITE_TRANSIENT);
		else if ([a isKindOfClass:[NSString class]])
			sqlite3_bind_text(s, i, [a UTF8String], -1, SQLITE_TRANSIENT);
		else if ([a isKindOfClass:[NSNumber class]])
			sqlite3_bind_int64(s, i, [a longLongValue]);
		i++;
	}
	while (sqlite3_step(s) == SQLITE_ROW)
		if (row)
			row(s);
	sqlite3_finalize(s);
}

static NSData *column(sqlite3_stmt *s, int i)
{
	const void *b = sqlite3_column_blob(s, i);
	return [NSData dataWithBytes:b length:sqlite3_column_bytes(s, i)];
}

/* on the queue: the rows that match, and their files */
- (void)_cfnDelete:(const char *)where args:(NSArray *)args
{
	sqlite3 *db = [self _cfnDatabase];
	NSMutableArray *ids = [NSMutableArray array];
	NSString *select = [NSString stringWithFormat:@"SELECT entry_ID FROM cfurl_cache_response WHERE %s", where];
	run(db, select.UTF8String, args, ^(sqlite3_stmt *s) { [ids addObject:@(sqlite3_column_int64(s, 0))]; });
	for (NSNumber *n in ids) {
		run(db, "SELECT receiver_data FROM cfurl_cache_receiver_data WHERE entry_ID=? AND isDataOnFS=1", @[n], ^(sqlite3_stmt *s) {
			NSString *name = [[NSString alloc] initWithData:column(s, 0) encoding:NSUTF8StringEncoding];
			if (name.length && [name rangeOfString:@"/"].location == NSNotFound)
				[NSFileManager.defaultManager removeItemAtPath:[[self->_folder stringByAppendingPathComponent:@"fsCachedData"] stringByAppendingPathComponent:name] error:NULL];
		});
		run(db, "DELETE FROM cfurl_cache_receiver_data WHERE entry_ID=?", @[n], NULL);
		run(db, "DELETE FROM cfurl_cache_blob_data WHERE entry_ID=?", @[n], NULL);
		run(db, "DELETE FROM cfurl_cache_response WHERE entry_ID=?", @[n], NULL);
	}
}

/* on the queue */
- (void)_cfnRemember:(NSCachedURLResponse *)c key:(NSString *)key
{
	NSCachedURLResponse *old = _memory[key];
	if (old) {
		_memoryUsage -= old.data.length;
		[_order removeObject:key];
		[_memory removeObjectForKey:key];
	}
	if (!c || c.data.length > _memoryCapacity)
		return;
	_memory[key] = c;
	[_order addObject:key];
	_memoryUsage += c.data.length;
	while (_memoryUsage > _memoryCapacity && _order.count) {
		NSString *k = _order[0];
		_memoryUsage -= [_memory[k] data].length;
		[_memory removeObjectForKey:k];
		[_order removeObjectAtIndex:0];
	}
}

- (void)storeCachedResponse:(NSCachedURLResponse *)c forRequest:(NSURLRequest *)q
{
	NSString *key = q.URL.absoluteString;
	if (!key || !c.response || !c.data || c.storagePolicy == NSURLCacheStorageNotAllowed)
		return;
	dispatch_sync(_queue, ^{
		[self _cfnRemember:c key:key];
		sqlite3 *db = [self _cfnDatabase];
		/* a body larger than a twentieth of the disk capacity is not kept */
		if (!db || c.storagePolicy != NSURLCacheStorageAllowed || c.data.length > self->_diskCapacity / 20)
			return;
		sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
		[self _cfnDelete:"request_key=?" args:@[key]];
		long long hash = (long long)CFHash((__bridge CFStringRef)key);
		run(db, "INSERT INTO cfurl_cache_response(version,hash_value,storage_policy,request_key) VALUES(0,?,0,?)", @[@(hash), key], NULL);
		NSNumber *row = @(sqlite3_last_insert_rowid(db));
		run(db, "INSERT INTO cfurl_cache_blob_data(entry_ID,response_object,request_object) VALUES(?,?,?)", @[row, responseBlob(c.response), requestBlob(q)], NULL);
		NSData *body = c.data;
		int onFS = 0;
		if (body.length > IN_DB_LIMIT) {
			NSString *name = NSUUID.UUID.UUIDString, *dir = [self->_folder stringByAppendingPathComponent:@"fsCachedData"];
			[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
			if ([body writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]) {
				body = [name dataUsingEncoding:NSUTF8StringEncoding];
				onFS = 1;
			}
		}
		if (onFS)	/* the name is kept as text */
			run(db, "INSERT INTO cfurl_cache_receiver_data(entry_ID,isDataOnFS,receiver_data) VALUES(?,1,?)", @[row, [[NSString alloc] initWithData:body encoding:4]], NULL);
		else
			run(db, "INSERT INTO cfurl_cache_receiver_data(entry_ID,isDataOnFS,receiver_data) VALUES(?,0,?)", @[row, body], NULL);
		/* the oldest go when the cache is over its size */
		__block long long used = 0;
		for (;;) {
			run(db, "SELECT (SELECT page_count FROM pragma_page_count) * (SELECT page_size FROM pragma_page_size)", @[], ^(sqlite3_stmt *s) { used = sqlite3_column_int64(s, 0); });
			__block long long count = 0;
			run(db, "SELECT count(*) FROM cfurl_cache_response", @[], ^(sqlite3_stmt *s) { count = sqlite3_column_int64(s, 0); });
			if (used <= (long long)self->_diskCapacity || count <= 1)
				break;
			[self _cfnDelete:"entry_ID=(SELECT min(entry_ID) FROM cfurl_cache_response)" args:@[]];
			sqlite3_exec(db, "PRAGMA incremental_vacuum", NULL, NULL, NULL);
		}
		sqlite3_exec(db, "COMMIT", NULL, NULL, NULL);
	});
}

- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)q
{
	NSString *key = q.URL.absoluteString;
	if (!key)
		return nil;
	__block NSCachedURLResponse *found = nil;
	dispatch_sync(_queue, ^{
		found = self->_memory[key];
		if (found || !self->_diskCapacity)
			return;
		run([self _cfnDatabase], "SELECT b.response_object, d.isDataOnFS, d.receiver_data FROM cfurl_cache_response r JOIN cfurl_cache_blob_data b ON b.entry_ID=r.entry_ID "
			"JOIN cfurl_cache_receiver_data d ON d.entry_ID=r.entry_ID WHERE r.request_key=?", @[key], ^(sqlite3_stmt *s) {
			NSURLResponse *r = responseFromBlob(column(s, 0));
			NSData *body = column(s, 2);
			if (sqlite3_column_int(s, 1)) {
				NSString *name = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
				body = name.length && [name rangeOfString:@"/"].location == NSNotFound ?
					[NSData dataWithContentsOfFile:[[self->_folder stringByAppendingPathComponent:@"fsCachedData"] stringByAppendingPathComponent:name]] : nil;
			}
			if (r && body)
				found = [[NSCachedURLResponse alloc] initWithResponse:r data:body];
		});
		if (found)
			[self _cfnRemember:found key:key];
	});
	return found;
}

- (void)removeCachedResponseForRequest:(NSURLRequest *)q
{
	NSString *key = q.URL.absoluteString;
	if (!key)
		return;
	dispatch_sync(_queue, ^{
		[self _cfnRemember:nil key:key];
		[self _cfnDelete:"request_key=?" args:@[key]];
	});
}
- (void)removeAllCachedResponses
{
	dispatch_sync(_queue, ^{
		[self->_memory removeAllObjects];
		[self->_order removeAllObjects];
		self->_memoryUsage = 0;
		[self _cfnDelete:"1" args:@[]];
	});
}
- (void)removeCachedResponsesSinceDate:(NSDate *)date
{
	dispatch_sync(_queue, ^{
		[self->_memory removeAllObjects];
		[self->_order removeAllObjects];
		self->_memoryUsage = 0;
		[self _cfnDelete:"time_stamp >= datetime(?, 'unixepoch')" args:@[@((long long)date.timeIntervalSince1970)]];
	});
}

- (NSUInteger)memoryCapacity { return _memoryCapacity; }
- (NSUInteger)diskCapacity { return _diskCapacity; }
- (void)setMemoryCapacity:(NSUInteger)c { dispatch_sync(_queue, ^{ self->_memoryCapacity = c; }); }
/* 0, or at least the smallest size a disk cache has: other values are not taken */
- (void)setDiskCapacity:(NSUInteger)c
{
	if (!c || c >= CFN_MIN_DISK)
		dispatch_sync(_queue, ^{ self->_diskCapacity = c; });
}
- (NSUInteger)currentMemoryUsage { __block NSUInteger u; dispatch_sync(_queue, ^{ u = self->_memoryUsage; }); return u; }
- (NSUInteger)currentDiskUsage
{
	__block long long used = 0;
	dispatch_sync(_queue, ^{
		run([self _cfnDatabase], "SELECT (SELECT page_count FROM pragma_page_count) * (SELECT page_size FROM pragma_page_size)", @[], ^(sqlite3_stmt *s) { used = sqlite3_column_int64(s, 0); });
	});
	return (NSUInteger)used;
}
- (NSString *)_cfnDirectory { return _diskCapacity ? _folder : nil; }
- (void)_cfnPurgeMemory
{
	dispatch_sync(_queue, ^{
		[self->_memory removeAllObjects];
		[self->_order removeAllObjects];
		self->_memoryUsage = 0;
	});
}
- (void)_cfnFlush {}

@end
