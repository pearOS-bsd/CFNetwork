/*
 * The URL loading classes as framework/src/URL defines them, for the build on FreeBSD: the open Foundation headers have no NSURLSession and older forms of the
 * others.  Names, types and values of the public API of macOS.  Ours, BSD-2-Clause.
 */
#ifndef CFN_URL_DECLARATIONS_H
#define CFN_URL_DECLARATIONS_H
#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSError.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSOperation.h>
#import <Foundation/NSOperationQueue.h>
#include <stdint.h>

@class NSInputStream, NSOperationQueue, NSURLCredentialStorage, NSURLSession, NSURLSessionTask, NSURLProtectionSpace, NSURLCredential, NSURLAuthenticationChallenge;

typedef NSUInteger NSURLRequestCachePolicy;
enum { NSURLRequestUseProtocolCachePolicy = 0, NSURLRequestReloadIgnoringLocalCacheData = 1, NSURLRequestReturnCacheDataElseLoad = 2, NSURLRequestReturnCacheDataDontLoad = 3,
	NSURLRequestReloadIgnoringLocalAndRemoteCacheData = 4 };
typedef NSUInteger NSURLRequestNetworkServiceType;
typedef NSUInteger NSURLCacheStoragePolicy;
enum { NSURLCacheStorageAllowed = 0, NSURLCacheStorageAllowedInMemoryOnly = 1, NSURLCacheStorageNotAllowed = 2 };
typedef NSUInteger NSHTTPCookieAcceptPolicy;
enum { NSHTTPCookieAcceptPolicyAlways = 0, NSHTTPCookieAcceptPolicyNever = 1, NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain = 2 };
typedef NSString *NSHTTPCookiePropertyKey;
typedef NSString *NSHTTPCookieStringPolicy;
typedef NSInteger NSURLSessionTaskState;
enum { NSURLSessionTaskStateRunning = 0, NSURLSessionTaskStateSuspended = 1, NSURLSessionTaskStateCanceling = 2, NSURLSessionTaskStateCompleted = 3 };
typedef NSInteger NSURLSessionResponseDisposition;
enum { NSURLSessionResponseCancel = 0, NSURLSessionResponseAllow = 1 };

extern NSHTTPCookiePropertyKey const NSHTTPCookieName, NSHTTPCookieValue, NSHTTPCookieOriginURL, NSHTTPCookieVersion, NSHTTPCookieDomain, NSHTTPCookiePath, NSHTTPCookieSecure,
	NSHTTPCookieExpires, NSHTTPCookieComment, NSHTTPCookieCommentURL, NSHTTPCookieDiscard, NSHTTPCookieMaximumAge, NSHTTPCookiePort, NSHTTPCookieSameSitePolicy;
extern NSHTTPCookieStringPolicy const NSHTTPCookieSameSiteLax, NSHTTPCookieSameSiteStrict;
extern NSString *const NSHTTPCookieManagerCookiesChangedNotification, *const NSHTTPCookieManagerAcceptPolicyChangedNotification;
extern const int64_t NSURLSessionTransferSizeUnknown;
extern const float NSURLSessionTaskPriorityDefault, NSURLSessionTaskPriorityLow, NSURLSessionTaskPriorityHigh;

@interface NSURLRequest : NSObject
+ (instancetype)requestWithURL:(NSURL *)url;
+ (instancetype)requestWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)t;
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)t;
- (NSURL *)URL;
- (NSURL *)mainDocumentURL;
- (NSURLRequestCachePolicy)cachePolicy;
- (NSTimeInterval)timeoutInterval;
- (NSString *)HTTPMethod;
- (NSDictionary *)allHTTPHeaderFields;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
- (NSData *)HTTPBody;
- (BOOL)HTTPShouldHandleCookies;
@end

@interface NSMutableURLRequest : NSURLRequest
- (void)setURL:(NSURL *)url;
- (void)setMainDocumentURL:(NSURL *)url;
- (void)setHTTPMethod:(NSString *)method;
- (void)setHTTPBody:(NSData *)body;
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
@end

@interface NSURLResponse : NSObject
- (instancetype)initWithURL:(NSURL *)url MIMEType:(NSString *)mime expectedContentLength:(NSInteger)length textEncodingName:(NSString *)encoding;
- (NSURL *)URL;
- (NSString *)MIMEType;
- (long long)expectedContentLength;
- (NSString *)textEncodingName;
- (NSString *)suggestedFilename;
@end

@interface NSHTTPURLResponse : NSURLResponse
- (instancetype)initWithURL:(NSURL *)url statusCode:(NSInteger)status HTTPVersion:(NSString *)version headerFields:(NSDictionary *)fields;
- (NSInteger)statusCode;
- (NSDictionary *)allHeaderFields;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
+ (NSString *)localizedStringForStatusCode:(NSInteger)code;
@end

@interface NSHTTPCookie : NSObject
+ (NSHTTPCookie *)cookieWithProperties:(NSDictionary *)properties;
+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies;
+ (NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)fields forURL:(NSURL *)url;
- (instancetype)initWithProperties:(NSDictionary *)properties;
- (NSDictionary *)properties;
- (NSUInteger)version;
- (NSString *)name;
- (NSString *)value;
- (NSDate *)expiresDate;
@property (readonly, getter=isSessionOnly) BOOL sessionOnly;
- (NSString *)domain;
- (NSString *)path;
@property (readonly, getter=isSecure) BOOL secure;
@property (readonly, getter=isHTTPOnly) BOOL HTTPOnly;
@end

@interface NSHTTPCookieStorage : NSObject
+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage;
- (NSArray *)cookies;
- (void)setCookie:(NSHTTPCookie *)cookie;
- (void)deleteCookie:(NSHTTPCookie *)cookie;
- (void)removeCookiesSinceDate:(NSDate *)date;
- (NSArray *)cookiesForURL:(NSURL *)url;
- (void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main;
- (NSHTTPCookieAcceptPolicy)cookieAcceptPolicy;
- (void)setCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)policy;
@end

@interface NSCachedURLResponse : NSObject
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data;
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data userInfo:(NSDictionary *)info storagePolicy:(NSURLCacheStoragePolicy)policy;
- (NSURLResponse *)response;
- (NSData *)data;
- (NSDictionary *)userInfo;
- (NSURLCacheStoragePolicy)storagePolicy;
@end

@interface NSURLCache : NSObject
+ (NSURLCache *)sharedURLCache;
@property NSUInteger memoryCapacity, diskCapacity;
- (void)removeAllCachedResponses;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memory diskCapacity:(NSUInteger)disk diskPath:(NSString *)path;
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request;
- (void)storeCachedResponse:(NSCachedURLResponse *)cached forRequest:(NSURLRequest *)request;
- (void)removeCachedResponseForRequest:(NSURLRequest *)request;
- (void)removeAllCachedResponses;
@end

@interface NSURLSessionConfiguration : NSObject
+ (NSURLSessionConfiguration *)defaultSessionConfiguration;
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration;
@end

@interface NSURLSessionTask : NSObject
- (NSURLRequest *)currentRequest;
- (void)resume;
- (void)cancel;
@end
@interface NSURLSessionDataTask : NSURLSessionTask
@end
@interface NSURLSessionUploadTask : NSURLSessionDataTask
@end
@interface NSURLSessionDownloadTask : NSURLSessionTask
@end

#include <Security/Security.h>

typedef NSUInteger NSURLCredentialPersistence;
enum { NSURLCredentialPersistenceNone = 0, NSURLCredentialPersistenceForSession = 1, NSURLCredentialPersistencePermanent = 2, NSURLCredentialPersistenceSynchronizable = 3 };
typedef NSInteger NSURLSessionAuthChallengeDisposition;
enum { NSURLSessionAuthChallengeUseCredential = 0, NSURLSessionAuthChallengePerformDefaultHandling = 1, NSURLSessionAuthChallengeCancelAuthenticationChallenge = 2,
	NSURLSessionAuthChallengeRejectProtectionSpace = 3 };
extern NSString *const NSURLAuthenticationMethodClientCertificate, *const NSURLAuthenticationMethodDefault, *const NSURLAuthenticationMethodHTMLForm,
	*const NSURLAuthenticationMethodHTTPBasic, *const NSURLAuthenticationMethodHTTPDigest, *const NSURLAuthenticationMethodNTLM, *const NSURLAuthenticationMethodNegotiate,
	*const NSURLAuthenticationMethodServerTrust;
extern NSString *const NSURLProtectionSpaceFTP, *const NSURLProtectionSpaceFTPProxy, *const NSURLProtectionSpaceHTTP, *const NSURLProtectionSpaceHTTPProxy,
	*const NSURLProtectionSpaceHTTPS, *const NSURLProtectionSpaceHTTPSProxy, *const NSURLProtectionSpaceSOCKSProxy;

@protocol NSURLAuthenticationChallengeSender <NSObject>
- (void)useCredential:(NSURLCredential *)credential forAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
@optional
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)challenge;
@end

@interface NSURLProtectionSpace : NSObject
- (instancetype)initWithHost:(NSString *)host port:(NSInteger)port protocol:(NSString *)protocol realm:(NSString *)realm authenticationMethod:(NSString *)method;
- (instancetype)initWithProxyHost:(NSString *)host port:(NSInteger)port type:(NSString *)type realm:(NSString *)realm authenticationMethod:(NSString *)method;
- (NSString *)host;
- (NSInteger)port;
- (NSString *)protocol;
- (NSString *)realm;
- (NSString *)authenticationMethod;
- (NSString *)proxyType;
- (SecTrustRef)serverTrust;
@end

@interface NSURLCredential : NSObject
+ (NSURLCredential *)credentialForTrust:(SecTrustRef)trust;
- (SecIdentityRef)identity;
- (NSArray *)certificates;
+ (NSURLCredential *)credentialWithUser:(NSString *)user password:(NSString *)password persistence:(NSURLCredentialPersistence)persistence;
- (NSURLCredentialPersistence)persistence;
- (NSString *)user;
- (NSString *)password;
@end

extern NSString *const NSURLCredentialStorageChangedNotification;

@interface NSURLCredentialStorage : NSObject
+ (NSURLCredentialStorage *)sharedCredentialStorage;
- (NSDictionary *)allCredentials;
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space;
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space;
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
@end

@interface NSURLAuthenticationChallenge : NSObject
- (id<NSURLAuthenticationChallengeSender>)sender;
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space proposedCredential:(NSURLCredential *)credential previousFailureCount:(NSInteger)count
	failureResponse:(NSURLResponse *)response error:(NSError *)error sender:(id<NSURLAuthenticationChallengeSender>)sender;
- (instancetype)initWithAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge sender:(id<NSURLAuthenticationChallengeSender>)sender;
- (NSURLProtectionSpace *)protectionSpace;
- (NSURLCredential *)proposedCredential;
- (NSInteger)previousFailureCount;
- (NSURLResponse *)failureResponse;
- (NSError *)error;
@end

@class NSURLSessionTaskMetrics, NSDateInterval;
@protocol NSURLSessionDelegate <NSObject>
@optional
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
	completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler;
- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)error;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
	completionHandler:(void (^)(NSURLRequest *))handler;
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
	completionHandler:(void (^)(NSURLSessionResponseDisposition))handler;
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics;
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location;
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)written totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didSendBodyData:(int64_t)sent totalBytesSent:(int64_t)total totalBytesExpectedToSend:(int64_t)expected;
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task willCacheResponse:(NSCachedURLResponse *)response
	completionHandler:(void (^)(NSCachedURLResponse *))handler;
@end

typedef NSInteger NSURLSessionWebSocketMessageType;
enum { NSURLSessionWebSocketMessageTypeData = 0, NSURLSessionWebSocketMessageTypeString = 1 };
typedef NSInteger NSURLSessionWebSocketCloseCode;
@interface NSURLSessionWebSocketMessage : NSObject
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithString:(NSString *)string;
@property (readonly) NSURLSessionWebSocketMessageType type;
@property (readonly) NSData *data;
@property (readonly) NSString *string;
@end
@interface NSURLSessionWebSocketTask : NSURLSessionTask
- (void)sendMessage:(NSURLSessionWebSocketMessage *)message completionHandler:(void (^)(NSError *))handler;
- (void)receiveMessageWithCompletionHandler:(void (^)(NSURLSessionWebSocketMessage *, NSError *))handler;
- (void)sendPingWithPongReceiveHandler:(void (^)(NSError *))handler;
- (void)cancelWithCloseCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason;
@property NSInteger maximumMessageSize;
@property (readonly) NSURLSessionWebSocketCloseCode closeCode;
@property (readonly) NSData *closeReason;
@end
@protocol NSURLSessionWebSocketDelegate <NSURLSessionDelegate>
@optional
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task didOpenWithProtocol:(NSString *)protocol;
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason;
@end
typedef NSInteger NSURLSessionTaskMetricsResourceFetchType;
enum { NSURLSessionTaskMetricsResourceFetchTypeUnknown, NSURLSessionTaskMetricsResourceFetchTypeNetworkLoad, NSURLSessionTaskMetricsResourceFetchTypeServerPush,
	NSURLSessionTaskMetricsResourceFetchTypeLocalCache };
typedef NSInteger NSURLSessionTaskMetricsDomainResolutionProtocol;
enum { NSURLSessionTaskMetricsDomainResolutionProtocolUnknown };
@interface NSURLSessionTaskTransactionMetrics : NSObject
@end
@interface NSURLSessionTaskMetrics : NSObject
@end
@protocol NSURLSessionDataDelegate <NSURLSessionDelegate>
@end

@interface NSURLSession : NSObject
+ (NSURLSession *)sharedSession;
- (NSURLSessionWebSocketTask *)webSocketTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionWebSocketTask *)webSocketTaskWithRequest:(NSURLRequest *)request protocols:(NSArray *)protocols;
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)url;
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)url protocols:(NSArray *)protocols;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration delegate:(id<NSURLSessionDelegate>)delegate delegateQueue:(NSOperationQueue *)queue;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromData:(NSData *)data completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromFile:(NSURL *)file;
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request fromFile:(NSURL *)file completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler;
@end

@interface NSURLConnection : NSObject
+ (BOOL)canHandleRequest:(NSURLRequest *)request;
+ (NSURLConnection *)connectionWithRequest:(NSURLRequest *)request delegate:(id)delegate;
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate startImmediately:(BOOL)start;
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate;
- (NSURLRequest *)originalRequest;
- (NSURLRequest *)currentRequest;
- (void)start;
- (void)cancel;
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)unscheduleFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)setDelegateQueue:(NSOperationQueue *)queue;
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request returningResponse:(NSURLResponse **)response error:(NSError **)error;
+ (void)sendAsynchronousRequest:(NSURLRequest *)request queue:(NSOperationQueue *)queue completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler;
@end

@interface NSObject (NSURLConnectionDelegate)
- (NSURLRequest *)connection:(NSURLConnection *)c willSendRequest:(NSURLRequest *)q redirectResponse:(NSURLResponse *)r;
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)r;
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d;
- (void)connection:(NSURLConnection *)c didSendBodyData:(NSInteger)n totalBytesWritten:(NSInteger)t totalBytesExpectedToWrite:(NSInteger)e;
- (NSCachedURLResponse *)connection:(NSURLConnection *)c willCacheResponse:(NSCachedURLResponse *)r;
- (void)connectionDidFinishLoading:(NSURLConnection *)c;
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e;
- (void)connection:(NSURLConnection *)c willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch;
- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space;
- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch;
@end

/* NSURLProtocol.h */
@class NSURLProtocol, NSURLRequest, NSMutableURLRequest, NSCachedURLResponse;
@protocol NSURLProtocolClient <NSObject>
- (void)URLProtocol:(NSURLProtocol *)protocol wasRedirectedToRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)redirect;
- (void)URLProtocol:(NSURLProtocol *)protocol cachedResponseIsValid:(NSCachedURLResponse *)response;
- (void)URLProtocol:(NSURLProtocol *)protocol didReceiveResponse:(NSURLResponse *)response cacheStoragePolicy:(NSURLCacheStoragePolicy)policy;
- (void)URLProtocol:(NSURLProtocol *)protocol didLoadData:(NSData *)data;
- (void)URLProtocolDidFinishLoading:(NSURLProtocol *)protocol;
- (void)URLProtocol:(NSURLProtocol *)protocol didFailWithError:(NSError *)error;
- (void)URLProtocol:(NSURLProtocol *)protocol didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)URLProtocol:(NSURLProtocol *)protocol didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
@end

@interface NSURLProtocol : NSObject
+ (BOOL)registerClass:(Class)c;
+ (void)unregisterClass:(Class)c;
- (instancetype)initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client;
- (instancetype)initWithTask:(NSURLSessionTask *)task cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client;
- (NSURLRequest *)request;
- (NSCachedURLResponse *)cachedResponse;
- (id<NSURLProtocolClient>)client;
- (NSURLSessionTask *)task;
+ (BOOL)canInitWithRequest:(NSURLRequest *)request;
+ (BOOL)canInitWithTask:(NSURLSessionTask *)task;
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request;
+ (BOOL)requestIsCacheEquivalent:(NSURLRequest *)a toRequest:(NSURLRequest *)b;
- (void)startLoading;
- (void)stopLoading;
+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request;
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request;
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request;
@end

/* NSURLDownload.h */
@interface NSURLDownload : NSObject
+ (BOOL)canResumeDownloadDecodedWithEncodingMIMEType:(NSString *)type;
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate;
- (instancetype)initWithResumeData:(NSData *)data delegate:(id)delegate path:(NSString *)path;
- (NSURLRequest *)request;
- (NSData *)resumeData;
- (BOOL)deletesFileUponFailure;
- (void)setDeletesFileUponFailure:(BOOL)deletes;
- (void)setDestination:(NSString *)path allowOverwrite:(BOOL)overwrite;
- (void)cancel;
@end

@interface NSObject (NSURLDownloadDelegate)
- (void)downloadDidBegin:(NSURLDownload *)download;
- (NSURLRequest *)download:(NSURLDownload *)download willSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response;
- (void)download:(NSURLDownload *)download didReceiveResponse:(NSURLResponse *)response;
- (void)download:(NSURLDownload *)download didReceiveDataOfLength:(NSUInteger)length;
- (void)download:(NSURLDownload *)download decideDestinationWithSuggestedFilename:(NSString *)name;
- (void)download:(NSURLDownload *)download didCreateDestination:(NSString *)path;
- (void)downloadDidFinish:(NSURLDownload *)download;
- (void)download:(NSURLDownload *)download didFailWithError:(NSError *)error;
- (void)download:(NSURLDownload *)download willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)download:(NSURLDownload *)download didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (BOOL)download:(NSURLDownload *)download canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space;
@end

/* NSHost, NSNetService, NSNetServiceBrowser */
#import <Foundation/NSTimer.h>
@class NSHost, NSNetService, NSNetServiceBrowser, NSInputStream, NSOutputStream, NSRunLoop;
typedef NSUInteger NSNetServiceOptions;
enum { NSNetServiceNoAutoRename = 1, NSNetServiceListenForConnections = 2 };
enum { NSNetServicesUnknownError = -72000, NSNetServicesActivityInProgress = -72003, NSNetServicesTimeoutError = -72007 };

@interface NSTimer (CFNBlocks)
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval repeats:(BOOL)repeats block:(void (^)(NSTimer *))block;
@end

@interface NSHost : NSObject
+ (NSHost *)currentHost;
+ (NSHost *)hostWithName:(NSString *)name;
+ (NSHost *)hostWithAddress:(NSString *)address;
- (BOOL)isEqualToHost:(NSHost *)host;
- (NSString *)name;
- (NSArray *)names;
- (NSString *)address;
- (NSArray *)addresses;
- (NSString *)localizedName;
@end

@protocol NSNetServiceDelegate <NSObject>
@optional
- (void)netServiceWillPublish:(NSNetService *)sender;
- (void)netServiceDidPublish:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary *)error;
- (void)netServiceWillResolve:(NSNetService *)sender;
- (void)netServiceDidResolveAddress:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didNotResolve:(NSDictionary *)error;
- (void)netServiceDidStop:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didUpdateTXTRecordData:(NSData *)data;
- (void)netService:(NSNetService *)sender didAcceptConnectionWithInputStream:(NSInputStream *)input outputStream:(NSOutputStream *)output;
@end

@protocol NSNetServiceBrowserDelegate <NSObject>
@optional
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)error;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindDomain:(NSString *)domain moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveDomain:(NSString *)domain moreComing:(BOOL)more;
@end

@interface NSNetService : NSObject
@end
@interface NSNetServiceBrowser : NSObject
@end

#endif
