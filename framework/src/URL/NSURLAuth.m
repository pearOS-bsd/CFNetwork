/*
 * NSURLProtectionSpace, NSURLCredential and NSURLAuthenticationChallenge.  Ours, BSD-2-Clause; behaviour as macOS 26.7.2 (framework/test/urltest.m).
 */
#import "URLInternal.h"

CFNKeychainCalls CFNKeychain = { 0, SecItemCopyMatching, SecItemAdd, SecItemUpdate, SecItemDelete };
#import <Security/Security.h>

#ifndef CFN_TEST
NSString *const NSURLAuthenticationMethodClientCertificate = @"NSURLAuthenticationMethodClientCertificate";
NSString *const NSURLAuthenticationMethodDefault = @"NSURLAuthenticationMethodDefault";
NSString *const NSURLAuthenticationMethodHTMLForm = @"NSURLAuthenticationMethodHTMLForm";
NSString *const NSURLAuthenticationMethodHTTPBasic = @"NSURLAuthenticationMethodHTTPBasic";
NSString *const NSURLAuthenticationMethodHTTPDigest = @"NSURLAuthenticationMethodHTTPDigest";
NSString *const NSURLAuthenticationMethodNTLM = @"NSURLAuthenticationMethodNTLM";
NSString *const NSURLAuthenticationMethodNegotiate = @"NSURLAuthenticationMethodNegotiate";
NSString *const NSURLAuthenticationMethodServerTrust = @"NSURLAuthenticationMethodServerTrust";
NSString *const NSURLAuthenticationMethodOAuth = @"NSURLAuthenticationMethodOAuth";
NSString *const NSURLAuthenticationMethodOAuthBearerToken = @"NSURLAuthenticationMethodOAuthBearerToken";
NSString *const NSURLAuthenticationMethodPrivateAccessToken = @"NSURLAuthenticationMethodPrivateAccessToken";
NSString *const NSURLAuthenticationMethodXMobileMeAuthToken = @"NSURLAuthenticationMethodXMobileMeAuthToken";
NSString *const NSURLProtectionSpaceFTP = @"ftp";
NSString *const NSURLProtectionSpaceFTPProxy = @"ftp";
NSString *const NSURLProtectionSpaceHTTP = @"http";
NSString *const NSURLProtectionSpaceHTTPProxy = @"http";
NSString *const NSURLProtectionSpaceHTTPS = @"https";
NSString *const NSURLProtectionSpaceHTTPSProxy = @"https";
NSString *const NSURLProtectionSpaceSOCKSProxy = @"SOCKS";
NSString *const NSURLCredentialStorageChangedNotification = @"NSURLCredentialStorageChangedNotification";
NSString *const NSURLCredentialStorageRemoveSynchronizableCredentials = @"NSURLCredentialStorageRemoveSynchronizableCredentials";
#endif

@interface NSURLProtectionSpace () {
	NSString *_host, *_protocol, *_realm, *_method, *_proxyType;
	NSInteger _port;
	NSArray *_names;
	SecTrustRef _trust;
}
@end

@implementation NSURLProtectionSpace
- (instancetype)initWithHost:(NSString *)host port:(NSInteger)port protocol:(NSString *)protocol realm:(NSString *)realm authenticationMethod:(NSString *)method
{
	if ((self = [super init])) {
		_host = [host copy];
		_port = port;
		_protocol = [protocol copy];
		_realm = [realm copy];
		_method = [(method ?: NSURLAuthenticationMethodDefault) copy];
	}
	return self;
}
- (instancetype)initWithProxyHost:(NSString *)host port:(NSInteger)port type:(NSString *)type realm:(NSString *)realm authenticationMethod:(NSString *)method
{
	if ((self = [self initWithHost:host port:port protocol:nil realm:realm authenticationMethod:method]))
		_proxyType = [type copy];
	if (self)
		_protocol = [type copy];
	return self;
}
- (void)dealloc
{
	if (_trust)
		CFRelease(_trust);
}
- (void)_cfnSetServerTrust:(SecTrustRef)trust
{
	if (trust)
		CFRetain(trust);
	if (_trust)
		CFRelease(_trust);
	_trust = trust;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)host { return _host; }
- (NSInteger)port { return _port; }
- (NSString *)protocol { return _protocol; }
- (NSString *)realm { return _realm; }
- (NSString *)authenticationMethod { return _method; }
- (NSString *)proxyType { return _proxyType; }
- (BOOL)isProxy { return _proxyType != nil; }
- (BOOL)receivesCredentialSecurely
{
	return (!_proxyType && [_protocol isEqual:NSURLProtectionSpaceHTTPS]) || [_method isEqual:NSURLAuthenticationMethodServerTrust] || [_method isEqual:NSURLAuthenticationMethodHTTPDigest]
		|| [_method isEqual:NSURLAuthenticationMethodNTLM] || [_method isEqual:NSURLAuthenticationMethodNegotiate];
}
- (SecTrustRef)serverTrust { return _trust; }
- (NSArray *)distinguishedNames { return _names; }
- (BOOL)isEqual:(id)other
{
	if (self == other)
		return YES;
	if (![other isKindOfClass:[NSURLProtectionSpace class]])
		return NO;
	NSURLProtectionSpace *o = other;
	BOOL (^same)(id, id) = ^BOOL(id a, id b) { return a == b || [a isEqual:b]; };
	return o.port == _port && same(o.host, _host) && same(o.protocol, _protocol) && same(o.realm, _realm) && same(o.authenticationMethod, _method) && same(o.proxyType, _proxyType);
}
- (NSUInteger)hash { return _host.hash ^ _realm.hash ^ (NSUInteger)_port; }
@end

@interface NSURLCredential () {
	NSString *_user, *_password;
	NSURLCredentialPersistence _persistence;
	SecIdentityRef _identity;
	NSArray *_certificates;
	SecTrustRef _trust;
}
@end

@implementation NSURLCredential
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password persistence:(NSURLCredentialPersistence)persistence
{
	if ((self = [super init])) {
		_user = [user copy];
		_password = [password copy];
		_persistence = persistence;
	}
	return self;
}
+ (NSURLCredential *)credentialWithUser:(NSString *)user password:(NSString *)password persistence:(NSURLCredentialPersistence)persistence
{
	return [[self alloc] initWithUser:user password:password persistence:persistence];
}
- (instancetype)initWithIdentity:(SecIdentityRef)identity certificates:(NSArray *)certificates persistence:(NSURLCredentialPersistence)persistence
{
	if ((self = [super init])) {
		if (identity)
			_identity = (SecIdentityRef)CFRetain(identity);
		_certificates = [certificates copy];
		_persistence = persistence;
	}
	return self;
}
+ (NSURLCredential *)credentialWithIdentity:(SecIdentityRef)identity certificates:(NSArray *)certificates persistence:(NSURLCredentialPersistence)persistence
{
	return [[self alloc] initWithIdentity:identity certificates:certificates persistence:persistence];
}
- (instancetype)initWithTrust:(SecTrustRef)trust
{
	if (!trust)
		return nil;
	if ((self = [super init])) {
		_trust = (SecTrustRef)CFRetain(trust);
		_persistence = NSURLCredentialPersistenceForSession;
	}
	return self;
}
+ (NSURLCredential *)credentialForTrust:(SecTrustRef)trust { return [[self alloc] initWithTrust:trust]; }
- (void)dealloc
{
	if (_identity)
		CFRelease(_identity);
	if (_trust)
		CFRelease(_trust);
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)user { return _user; }
- (NSString *)password { return _password; }
- (BOOL)hasPassword { return _password != nil; }
- (NSURLCredentialPersistence)persistence { return _persistence; }
- (SecIdentityRef)identity { return _identity; }
- (NSArray *)certificates { return _certificates; }
@end

@interface NSURLAuthenticationChallenge () {
	NSURLProtectionSpace *_space;
	NSURLCredential *_proposed;
	NSInteger _failures;
	NSURLResponse *_failureResponse;
	NSError *_error;
	id<NSURLAuthenticationChallengeSender> _sender;
}
@end

@implementation NSURLAuthenticationChallenge
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space proposedCredential:(NSURLCredential *)credential previousFailureCount:(NSInteger)count
	failureResponse:(NSURLResponse *)response error:(NSError *)error sender:(id<NSURLAuthenticationChallengeSender>)sender
{
	if ((self = [super init])) {
		_space = space;
		_proposed = credential;
		_failures = count;
		_failureResponse = response;
		_error = error;
		_sender = sender;
	}
	return self;
}
- (instancetype)initWithAuthenticationChallenge:(NSURLAuthenticationChallenge *)c sender:(id<NSURLAuthenticationChallengeSender>)sender
{
	return [self initWithProtectionSpace:c.protectionSpace proposedCredential:c.proposedCredential previousFailureCount:c.previousFailureCount failureResponse:c.failureResponse error:c.error sender:sender];
}
- (NSURLProtectionSpace *)protectionSpace { return _space; }
- (NSURLCredential *)proposedCredential { return _proposed; }
- (NSInteger)previousFailureCount { return _failures; }
- (NSURLResponse *)failureResponse { return _failureResponse; }
- (NSError *)error { return _error; }
- (id<NSURLAuthenticationChallengeSender>)sender { return _sender; }
@end

/*
 * The shared storage keeps permanent and synchronizable passwords as internet passwords in the keychain, as macOS 26.7.2 does (section "keychain" of the
 * test); the others, and the storages of ephemeral sessions, are in memory.
 */
/* ---- the keychain's internet passwords ---- */

static BOOL isProxy(NSURLProtectionSpace *s) { return s.proxyType != nil; }

static NSString *keyProtocol(NSURLProtectionSpace *s)
{
	if (isProxy(s))
		return [s.proxyType isEqual:NSURLProtectionSpaceHTTPSProxy] ? @"htsx" : [s.proxyType isEqual:NSURLProtectionSpaceSOCKSProxy] ? @"sox "
			: [s.proxyType isEqual:NSURLProtectionSpaceFTPProxy] ? @"ftpx" : @"htpx";
	return [s.protocol isEqual:NSURLProtectionSpaceHTTPS] ? @"htps" : [s.protocol isEqual:NSURLProtectionSpaceFTP] ? @"ftp " : @"http";
}

/* nil for the default method, which any item answers */
static NSString *keyType(NSString *method)
{
	if (!method || [method isEqual:NSURLAuthenticationMethodDefault])
		return nil;
	return [method isEqual:NSURLAuthenticationMethodHTTPBasic] ? @"http" : [method isEqual:NSURLAuthenticationMethodHTMLForm] ? @"form"
		: [method isEqual:NSURLAuthenticationMethodNTLM] ? @"ntlm" : @"dflt";
}

/* what names the item of one user of a space */
static NSMutableDictionary *keyOf(NSURLProtectionSpace *s, NSString *user)
{
	NSMutableDictionary *q = [@{(__bridge id)kSecClass: (__bridge id)kSecClassInternetPassword, (__bridge id)kSecAttrServer: s.host ?: @"", (__bridge id)kSecAttrPort: @(s.port),
		(__bridge id)kSecAttrProtocol: keyProtocol(s), (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny} mutableCopy];
	if (user)
		q[(__bridge id)kSecAttrAccount] = user;
	return q;
}

static NSArray *keyAttributes(NSDictionary *query)
{
	NSMutableDictionary *q = [query mutableCopy];
	q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
	q[(__bridge id)kSecReturnAttributes] = @YES;
	CFTypeRef found = NULL;
	if (CFNKeychain.copyMatching((__bridge CFDictionaryRef)q, &found) || !found)
		return @[];
	return CFBridgingRelease(found);
}

/* the items of a space: the realm is the security domain (a proxy's is not kept) */
static NSArray *keyItems(NSURLProtectionSpace *s)
{
	NSMutableArray *a = [NSMutableArray array];
	NSString *type = keyType(s.authenticationMethod);
	for (NSDictionary *item in keyAttributes(keyOf(s, nil))) {
		if (!isProxy(s) && ![item[(__bridge id)kSecAttrSecurityDomain] ?: @"" isEqual:s.realm ?: @""])
			continue;
		if (type && ![item[(__bridge id)kSecAttrAuthenticationType] isEqual:type])
			continue;
		if (item[(__bridge id)kSecAttrAccount])
			[a addObject:item];
	}
	return a;
}

static NSURLCredential *keyCredential(NSURLProtectionSpace *s, NSDictionary *item)
{
	NSString *user = item[(__bridge id)kSecAttrAccount];
	NSMutableDictionary *q = keyOf(s, user);
	if (item[(__bridge id)kSecAttrSecurityDomain])
		q[(__bridge id)kSecAttrSecurityDomain] = item[(__bridge id)kSecAttrSecurityDomain];
	q[(__bridge id)kSecReturnData] = @YES;
	CFTypeRef data = NULL;
	if (CFNKeychain.copyMatching((__bridge CFDictionaryRef)q, &data) || !data)
		return nil;
	NSString *password = [[NSString alloc] initWithData:CFBridgingRelease(data) encoding:NSUTF8StringEncoding];
	return [NSURLCredential credentialWithUser:user password:password
		persistence:[item[(__bridge id)kSecAttrSynchronizable] boolValue] ? NSURLCredentialPersistenceSynchronizable : NSURLCredentialPersistencePermanent];
}

/* the user marked "default", else the only one there is */
static NSDictionary *keyDefault(NSArray *items)
{
	for (NSDictionary *item in items)
		if ([item[(__bridge id)kSecAttrComment] isEqual:@"default"])
			return item;
	return items.count == 1 ? items[0] : nil;
}

static BOOL keyStore(NSURLProtectionSpace *s, NSURLCredential *c, BOOL isDefault)
{
	NSMutableDictionary *q = keyOf(s, c.user);
	if (!isProxy(s) && s.realm)
		q[(__bridge id)kSecAttrSecurityDomain] = s.realm;
	q[(__bridge id)kSecAttrAuthenticationType] = keyType(s.authenticationMethod) ?: @"dflt";
	NSData *password = [c.password ?: @"" dataUsingEncoding:NSUTF8StringEncoding];
	NSMutableDictionary *add = [q mutableCopy];
	add[(__bridge id)kSecAttrSynchronizable] = @(c.persistence == NSURLCredentialPersistenceSynchronizable);
	add[(__bridge id)kSecAttrLabel] = [NSString stringWithFormat:@"%@ (%@)", s.host, c.user];
	add[(__bridge id)kSecValueData] = password;
	if (isDefault)
		add[(__bridge id)kSecAttrComment] = @"default";
	OSStatus e = CFNKeychain.add((__bridge CFDictionaryRef)add, NULL);
	if (e == errSecDuplicateItem) {
		NSMutableDictionary *change = [@{(__bridge id)kSecValueData: password} mutableCopy];
		if (isDefault)
			change[(__bridge id)kSecAttrComment] = @"default";
		e = CFNKeychain.update((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)change);
	}
	if (e)
		return NO;
	if (isDefault)
		for (NSDictionary *item in keyItems(s))
			if ([item[(__bridge id)kSecAttrComment] isEqual:@"default"] && ![item[(__bridge id)kSecAttrAccount] isEqual:c.user])
				CFNKeychain.update((__bridge CFDictionaryRef)keyOf(s, item[(__bridge id)kSecAttrAccount]), (__bridge CFDictionaryRef)@{(__bridge id)kSecAttrComment: @""});
	return YES;
}

/* the space an item is for, when all are listed */
static NSURLProtectionSpace *keySpace(NSDictionary *item)
{
	NSString *ptcl = item[(__bridge id)kSecAttrProtocol], *atyp = item[(__bridge id)kSecAttrAuthenticationType];
	NSString *host = item[(__bridge id)kSecAttrServer], *realm = item[(__bridge id)kSecAttrSecurityDomain];
	NSInteger port = [item[(__bridge id)kSecAttrPort] integerValue];
	NSString *method = [atyp isEqual:@"http"] ? NSURLAuthenticationMethodHTTPBasic : [atyp isEqual:@"httd"] ? NSURLAuthenticationMethodHTTPDigest
		: [atyp isEqual:@"form"] ? NSURLAuthenticationMethodHTMLForm : [atyp isEqual:@"ntlm"] ? NSURLAuthenticationMethodNTLM : NSURLAuthenticationMethodDefault;
	if (!host.length)
		return nil;
	if (!realm.length)
		realm = nil;
	NSString *proxy = [ptcl isEqual:@"htpx"] ? NSURLProtectionSpaceHTTPProxy : [ptcl isEqual:@"htsx"] ? NSURLProtectionSpaceHTTPSProxy
		: [ptcl isEqual:@"sox "] ? NSURLProtectionSpaceSOCKSProxy : [ptcl isEqual:@"ftpx"] ? NSURLProtectionSpaceFTPProxy : nil;
	if (proxy)
		return [[NSURLProtectionSpace alloc] initWithProxyHost:host port:port type:proxy realm:realm authenticationMethod:method];
	NSString *protocol = [ptcl isEqual:@"http"] ? NSURLProtectionSpaceHTTP : [ptcl isEqual:@"htps"] ? NSURLProtectionSpaceHTTPS : [ptcl isEqual:@"ftp "] ? NSURLProtectionSpaceFTP : nil;
	return protocol ? [[NSURLProtectionSpace alloc] initWithHost:host port:port protocol:protocol realm:realm authenticationMethod:method] : nil;
}

@interface NSURLCredentialStorage () {
	NSMutableDictionary *_credentials;	/* space -> user -> credential */
	NSMutableDictionary *_defaults;		/* space -> credential */
	BOOL _keychain;
}
@end

@implementation NSURLCredentialStorage
+ (NSURLCredentialStorage *)sharedCredentialStorage
{
	static NSURLCredentialStorage *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		shared = [NSURLCredentialStorage new];
		shared->_keychain = YES;
	});
	return shared;
}
- (instancetype)init
{
	if ((self = [super init])) {
		_credentials = [NSMutableDictionary dictionary];
		_defaults = [NSMutableDictionary dictionary];
	}
	return self;
}
/* the kept space that stands for this one: the default method stands for any method of the same place */
- (NSURLProtectionSpace *)_cfnKey:(NSURLProtectionSpace *)space
{
	if (_credentials[space])
		return space;
	BOOL (^same)(id, id) = ^BOOL(id a, id b) { return a == b || [a isEqual:b]; };
	for (NSURLProtectionSpace *k in _credentials)
		if (k.port == space.port && same(k.host, space.host) && same(k.protocol, space.protocol) && same(k.realm, space.realm) && same(k.proxyType, space.proxyType)
			&& ([k.authenticationMethod isEqual:NSURLAuthenticationMethodDefault] || [space.authenticationMethod isEqual:NSURLAuthenticationMethodDefault]))
			return k;
	return nil;
}
- (NSDictionary *)allCredentials
{
	@synchronized (self) {
		NSMutableDictionary *all = [NSMutableDictionary dictionary];
		if (_keychain)
			for (NSDictionary *item in keyAttributes(@{(__bridge id)kSecClass: (__bridge id)kSecClassInternetPassword})) {
				NSURLProtectionSpace *space = keySpace(item);
				NSURLCredential *c = space ? keyCredential(space, item) : nil;
				if (!c)
					continue;
				NSMutableDictionary *users = all[space] ?: [NSMutableDictionary dictionary];
				users[c.user] = c;
				all[space] = users;
			}
		for (NSURLProtectionSpace *k in _credentials) {
			if (_keychain && keyItems(k).count)
				continue;
			NSMutableDictionary *users = [_credentials[k] mutableCopy];
			/* a synchronizable password is not listed, also one the keychain would not take */
			if (_keychain)
				for (NSString *user in [users allKeys])
					if ([users[user] persistence] == NSURLCredentialPersistenceSynchronizable)
						[users removeObjectForKey:user];
			if (users.count)
				all[k] = users;
		}
		return all;
	}
}
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space
{
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space];
		NSMutableDictionary *users = k ? [_credentials[k] mutableCopy] : [NSMutableDictionary dictionary];
		if (_keychain)
			for (NSDictionary *item in keyItems(space)) {
				NSURLCredential *c = keyCredential(space, item);
				if (c)
					users[c.user] = c;
			}
		return users.count ? [users copy] : nil;
	}
}
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space
{
	@synchronized (self) {
		if (_keychain) {
			NSDictionary *item = keyDefault(keyItems(space));
			NSURLCredential *c = item ? keyCredential(space, item) : nil;
			if (c)
				return c;
		}
		NSURLProtectionSpace *k = [self _cfnKey:space];
		if (!k)
			return nil;
		/* in the shared storage the only user of a space is its default */
		return _defaults[k] ?: _keychain && [_credentials[k] count] == 1 ? [[_credentials[k] allValues] firstObject] : _defaults[k];
	}
}
- (void)_cfnChanged
{
	[NSNotificationCenter.defaultCenter postNotificationName:NSURLCredentialStorageChangedNotification object:self];
}
- (void)_cfnSet:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space asDefault:(BOOL)isDefault
{
	if (!credential.user || credential.persistence == NSURLCredentialPersistenceNone)
		return;
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space];
		/* in the keychain: not in memory as well, so that a removed item stays removed */
		if (_keychain && credential.persistence >= NSURLCredentialPersistencePermanent && keyStore(space, credential, isDefault)) {
			if (k) {
				[_credentials[k] removeObjectForKey:credential.user];
				if (isDefault || [[_defaults[k] user] isEqual:credential.user])
					[_defaults removeObjectForKey:k];
				if (![_credentials[k] count])
					[_credentials removeObjectForKey:k];
			}
		} else {
			k = k ?: space;
			NSMutableDictionary *users = _credentials[k] ?: [NSMutableDictionary dictionary];
			users[credential.user] = credential;
			_credentials[k] = users;
			if (isDefault || [[_defaults[k] user] isEqual:credential.user])
				_defaults[k] = credential;
		}
	}
	[self _cfnChanged];
}
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	[self _cfnSet:credential forProtectionSpace:space asDefault:NO];
}
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	[self _cfnSet:credential forProtectionSpace:space asDefault:YES];
}
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	if (!credential.user)
		return;
	@synchronized (self) {
		if (_keychain && credential.persistence >= NSURLCredentialPersistencePermanent)
			for (NSDictionary *item in keyItems(space))
				if ([item[(__bridge id)kSecAttrAccount] isEqual:credential.user]) {
					NSMutableDictionary *q = keyOf(space, credential.user);
					if (item[(__bridge id)kSecAttrSecurityDomain])
						q[(__bridge id)kSecAttrSecurityDomain] = item[(__bridge id)kSecAttrSecurityDomain];
					CFNKeychain.remove((__bridge CFDictionaryRef)q);
				}
		NSURLProtectionSpace *k = [self _cfnKey:space];
		if (k) {
			NSMutableDictionary *users = _credentials[k];
			[users removeObjectForKey:credential.user];
			if ([[_defaults[k] user] isEqual:credential.user])
				[_defaults removeObjectForKey:k];
			if (!users.count)
				[_credentials removeObjectForKey:k];
		}
	}
	[self _cfnChanged];
}
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space options:(NSDictionary *)options
{
	[self removeCredential:credential forProtectionSpace:space];
}
- (void)getCredentialsForProtectionSpace:(NSURLProtectionSpace *)space task:(NSURLSessionTask *)task completionHandler:(void (^)(NSDictionary *))handler
{
	handler([self credentialsForProtectionSpace:space]);
}
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space task:(NSURLSessionTask *)task
{
	[self setCredential:credential forProtectionSpace:space];
}
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space options:(NSDictionary *)options task:(NSURLSessionTask *)task
{
	[self removeCredential:credential forProtectionSpace:space];
}
- (void)getDefaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space task:(NSURLSessionTask *)task completionHandler:(void (^)(NSURLCredential *))handler
{
	handler([self defaultCredentialForProtectionSpace:space]);
}
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space task:(NSURLSessionTask *)task
{
	[self setDefaultCredential:credential forProtectionSpace:space];
}
@end
