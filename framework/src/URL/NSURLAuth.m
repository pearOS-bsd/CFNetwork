/*
 * NSURLProtectionSpace, NSURLCredential and NSURLAuthenticationChallenge.  Ours, BSD-2-Clause; behaviour as macOS 26.7.2 (framework/test/urltest.m).
 */
#import "URLInternal.h"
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
 * Kept in memory, for the life of the process.  Permanent credentials are not written to the keychain yet.
 */
@interface NSURLCredentialStorage () {
	NSMutableDictionary *_credentials;	/* space -> user -> credential */
	NSMutableDictionary *_defaults;		/* space -> credential */
}
@end

@implementation NSURLCredentialStorage
+ (NSURLCredentialStorage *)sharedCredentialStorage
{
	static NSURLCredentialStorage *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [NSURLCredentialStorage new]; });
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
		for (NSURLProtectionSpace *k in _credentials)
			all[k] = [_credentials[k] copy];
		return all;
	}
}
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space
{
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space];
		return k ? [_credentials[k] copy] : nil;
	}
}
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space
{
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space];
		return k ? _defaults[k] : nil;
	}
}
- (void)_cfnChanged
{
	[NSNotificationCenter.defaultCenter postNotificationName:NSURLCredentialStorageChangedNotification object:self];
}
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	if (!credential.user || credential.persistence == NSURLCredentialPersistenceNone)
		return;
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space] ?: space;
		NSMutableDictionary *users = _credentials[k] ?: [NSMutableDictionary dictionary];
		users[credential.user] = credential;
		_credentials[k] = users;
		if ([_defaults[k] user] && [[_defaults[k] user] isEqual:credential.user])
			_defaults[k] = credential;
	}
	[self _cfnChanged];
}
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	if (!credential.user || credential.persistence == NSURLCredentialPersistenceNone)
		return;
	[self setCredential:credential forProtectionSpace:space];
	@synchronized (self) {
		_defaults[[self _cfnKey:space] ?: space] = credential;
	}
}
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space
{
	if (!credential.user)
		return;
	@synchronized (self) {
		NSURLProtectionSpace *k = [self _cfnKey:space];
		if (!k)
			return;
		NSMutableDictionary *users = _credentials[k];
		[users removeObjectForKey:credential.user];
		if ([[_defaults[k] user] isEqual:credential.user])
			[_defaults removeObjectForKey:k];
		if (!users.count)
			[_credentials removeObjectForKey:k];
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
