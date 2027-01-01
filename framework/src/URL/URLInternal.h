/*
 * URL loading (NSURLRequest, NSURLResponse, NSHTTPCookie, NSURLCache, NSURLSession) as CFNetwork has it on macOS.
 * Ours, BSD-2-Clause.  Behaviour and file formats: what macOS 26.7.2 does, compared by framework/test/urltest.m.
 */
#import <Foundation/Foundation.h>
#if __has_include(<CFNFoundationAdditions.h>)	/* the build on FreeBSD */
#import <CFNFoundationAdditions.h>
#endif

/* the run of the test builds these classes beside the system's */
#if CFN_TEST
#define _NSURLAppSSOProtocol PEAR_NSURLAppSSOProtocol
#define _NSURLHTTPProtocol PEAR_NSURLHTTPProtocol
#define _NSURLDataProtocol PEAR_NSURLDataProtocol
#define _NSURLFTPProtocol PEAR_NSURLFTPProtocol
#define _NSURLFileProtocol PEAR_NSURLFileProtocol
#define NSAboutURLProtocol PEARNSAboutURLProtocol
#define _NSHSTSStorage PEAR_NSHSTSStorage
#define _NSHTTPAlternativeServicesStorage PEAR_NSHTTPAlternativeServicesStorage
#define _NSHTTPAlternativeServiceEntry PEAR_NSHTTPAlternativeServiceEntry
#define _NSHTTPAlternativeServicesFilter PEAR_NSHTTPAlternativeServicesFilter
#define CFNProtocolLoad PEARProtocolLoad
#endif

/* the file the process's cookies are kept in, and the folder of its cache: named after the bundle, or the program */
NSString *CFNProcessName(void);
/* lower-cased keys, the value of a header whatever the case of its name */
NSString *CFNHeaderValue(NSDictionary *headers, NSString *name);
NSString *CFNHeaderKey(NSDictionary *headers, NSString *name);
NSString *CFNCanonicalHeader(NSString *name);

/* a response made from what the server sent */
@interface NSURLResponse (CFNInternal)
- (NSDictionary *)_cfnArchive;
- (void)_cfnSetExpectedContentLength:(long long)length;
- (void)_cfnSetMIMEType:(NSString *)mime;
+ (NSURLResponse *)_cfnResponseFromArchive:(NSDictionary *)archive;
@end

/* the smallest disk capacity a cache takes, 20 MiB */
#define CFN_MIN_DISK (20u << 20)
@interface NSURLCache (CFNInternal)
- (void)_cfnFlush;
+ (NSURLCache *)_cfnSharedForCFURLCache;
@end

/* the properties NSURLProtocol keeps with a request */
@interface NSURLRequest (CFNInternal)
- (id)_cfnProperty:(NSString *)key;
- (void)_cfnSetProperty:(id)value forKey:(NSString *)key;
- (void)_cfnSetPipelining:(BOOL)v;
@end

@interface _NSHSTSStorage : NSObject
+ (instancetype)sharedPersistentStore;
- (instancetype)initInMemoryStore;
- (instancetype)initPersistentStoreWithURL:(NSURL *)folder;
- (void)handleSTSHeader:(NSString *)header forURL:(NSURL *)url;
- (BOOL)shouldPromoteHostToHTTPS:(NSString *)host;
- (void)resetHSTSForHost:(NSString *)host;
- (NSDictionary *)_cfnPolicies;
@end

@interface NSHTTPCookieStorage (CFNIdentifying)
- (NSData *)_cfnIdentifyingData;
+ (NSHTTPCookieStorage *)_cfnFromIdentifyingData:(NSData *)data;
@end

@interface NSURLCache (CFNPurge)
- (NSString *)_cfnDirectory;
- (void)_cfnPurgeMemory;
@end

@interface NSURLConnection (CFNRunLoops)
- (void)_cfnSchedule:(CFRunLoopRef)loop mode:(CFStringRef)mode add:(BOOL)add;
@end

@interface NSURLSession (CFNConnections)
- (void)_cfnCloseIdle;
@end

@interface NSURLConnection (CFNConnections)
+ (void)_cfnCloseConnections;
@end

/* the program's own dictionary in place of the system's proxy settings, or nil */
NSDictionary *CFNOverrideProxySettings(void);
NSString *CFNUserAgentString(void);
NSString *CFNAcceptLanguage(void);
/* the keychain calls of the loader, which a program may replace (_CFURLConnectionSetFrameworkStubs) */
typedef struct {
	CFIndex version;
	OSStatus (*copyMatching)(CFDictionaryRef, CFTypeRef *);
	OSStatus (*add)(CFDictionaryRef, CFTypeRef *);
	OSStatus (*update)(CFDictionaryRef, CFDictionaryRef);
	OSStatus (*remove)(CFDictionaryRef);
} CFNKeychainCalls;
extern CFNKeychainCalls CFNKeychain;

@interface _NSHTTPAlternativeServiceEntry : NSObject <NSCopying>
@property (strong) NSString *host, *alternateHost, *partition;
@property NSInteger port, alternatePort, serviceType;
@property (strong) NSDate *expirationDate;
@end

@interface _NSHTTPAlternativeServicesFilter : NSObject <NSCopying>
+ (instancetype)emptyFilter;
@property (strong) NSString *host, *partition;
@property NSInteger port;
@end

@interface _NSHTTPAlternativeServicesStorage : NSObject
+ (instancetype)sharedPersistentStore;
- (instancetype)initInMemoryStore;
- (instancetype)initPersistentStoreWithURL:(NSURL *)url;
@property (readonly) NSURL *path;
@property BOOL canSuspendLocked;
@end

@interface _NSURLAppSSOProtocol : NSURLProtocol
@end
@interface _NSURLHTTPProtocol : NSURLProtocol
@end
@interface _NSURLDataProtocol : NSURLProtocol
@end
@interface _NSURLFTPProtocol : NSURLProtocol
@end
@interface _NSURLFileProtocol : NSURLProtocol
@end
@interface NSAboutURLProtocol : NSURLProtocol
@end
@interface NSURLProtocol (CFNInternal)
+ (NSArray *)_cfnRegistered;
@end
NSArray *CFNDefaultProtocols(void);
/* the class, registered or of the system, that takes a request of NSURLConnection */
Class CFNRegisteredClassFor(NSURLRequest *request);
/* a property of a request: it has been made canonical */
#define CFN_CANONICAL @"_CFNCanonical"

/* one load by a protocol class: it is its client; read the results after done */
@interface CFNProtocolLoad : NSObject <NSURLProtocolClient> {
@public
	NSURLProtocol *_protocol;
	NSURLResponse *_response;
	NSURLRequest *_redirect;
	NSMutableData *_data;
	NSError *_error;
	NSURLCacheStoragePolicy _policy;
	dispatch_semaphore_t _done;
	BOOL _over;
	void (^_ask)(NSURLAuthenticationChallenge *);
}
- (void)start:(Class)cls task:(NSURLSessionTask *)task request:(NSURLRequest *)request;
- (void)stop;
@end

@interface NSURLSession (CFNConnection)
- (void)_cfnUseRegistered;
@end

/* the cookie storage a request of the C interface is tied to */
#define CFN_NO_CREDENTIAL_STORAGE @"_cfnNoCredentialStorage"
#define CFN_COOKIE_STORAGE @"_CFNCookieStorage"
@interface NSHTTPCookieStorage (CFNPrivate)
- (instancetype)_initCFNFile:(NSString *)file;
@end

/* the certificate check of a server's challenge */
@interface NSURLProtectionSpace (CFNInternal)
- (void)_cfnSetServerTrust:(SecTrustRef)trust;
@end

/* CFStreamPriv: the HTTP CONNECT tunnel of a socket stream */
extern const CFStringRef kCFStreamPropertyCONNECTProxy, kCFStreamPropertyCONNECTProxyHost, kCFStreamPropertyCONNECTProxyPort, kCFStreamPropertyCONNECTAdditionalHeaders,
	kCFStreamPropertyCONNECTResponse;
extern const CFStringRef kCFStreamPropertySSLPeerTrust;
extern const CFStringRef kCFStreamPropertySSLContext;
/* kCFErrorHTTPProxyConnectionFailure and kCFErrorHTTPSProxyConnectionFailure of CFNetworkErrors.h */
enum { CFN_HTTP_PROXY_FAILURE = 306, CFN_HTTPS_PROXY_FAILURE = 310 };
/* -_cfnExchange: connect again, with the certificate the server asked for */
enum { CFN_AGAIN = -2000000 };

/* CFNPrivate.m */
void CFNSetPeerAddress(NSURLResponse *response, NSData *peer);
