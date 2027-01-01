/* What framework/src/URL uses of Foundation and the open headers do not declare.  Included after Foundation.h on FreeBSD.  Ours, BSD-2-Clause. */
#import <Foundation/Foundation.h>

extern NSString *const NSURLErrorDomain, *const NSURLErrorFailingURLErrorKey, *const NSURLErrorFailingURLStringErrorKey;

/* NSURLError.h, printed by a program on macOS 26.7.2 (the open header declares few of them) */
#define NSURLErrorCannotCreateFile (-3000L)
#define NSURLErrorUnknown (-1L)
#define NSURLErrorCancelled (-999L)
#define NSURLErrorUserCancelledAuthentication (-1012L)
#define NSURLErrorBadURL (-1000L)
#define NSURLErrorTimedOut (-1001L)
#define NSURLErrorUnsupportedURL (-1002L)
#define NSURLErrorCannotFindHost (-1003L)
#define NSURLErrorCannotConnectToHost (-1004L)
#define NSURLErrorNetworkConnectionLost (-1005L)
#define NSURLErrorHTTPTooManyRedirects (-1007L)
#define NSURLErrorResourceUnavailable (-1008L)
#define NSURLErrorRedirectToNonExistentLocation (-1010L)
#define NSURLErrorBadServerResponse (-1011L)
#define NSURLErrorZeroByteResource (-1014L)
#define NSURLErrorCannotDecodeRawData (-1015L)
#define NSURLErrorCannotDecodeContentData (-1016L)
#define NSURLErrorCannotParseResponse (-1017L)
#define NSURLErrorFileDoesNotExist (-1100L)
#define NSURLErrorFileIsDirectory (-1101L)
#define NSURLErrorNoPermissionsToReadFile (-1102L)
#define NSURLErrorSecureConnectionFailed (-1200L)
#define NSURLErrorServerCertificateUntrusted (-1202L)
extern NSString *const NSLocalizedRecoverySuggestionErrorKey, *const NSURLErrorFailingURLPeerTrustErrorKey;

@interface NSURLComponents : NSObject
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
- (NSString *)percentEncodedPath;
- (NSString *)percentEncodedQuery;
@property (copy) NSString *scheme;
@property (copy) NSNumber *port;
@property (readonly) NSURL *URL;
@end

@interface NSDateInterval : NSObject
- (instancetype)initWithStartDate:(NSDate *)start endDate:(NSDate *)end;
@property (readonly) NSTimeInterval duration;
@end

@interface NSMutableURLRequest (CFNSetters)
- (void)setAllHTTPHeaderFields:(NSDictionary *)fields;
- (void)setHTTPBodyStream:(NSInputStream *)stream;
- (void)setTimeoutInterval:(NSTimeInterval)seconds;
@end

@interface NSOperationQueue (CFNDispatch)
@property (assign) dispatch_queue_t underlyingQueue;
@end

#ifndef NSUUID_DECLARED
@interface NSUUID : NSObject
+ (instancetype)UUID;
- (NSString *)UUIDString;
@end
#endif

@interface NSDictionary (CFNSubscript)
- (id)objectForKeyedSubscript:(id)key;
@end
@interface NSMutableDictionary (CFNSubscript)
- (void)setObject:(id)object forKeyedSubscript:(id)key;
@end
@interface NSArray (CFNSubscript)
- (id)objectAtIndexedSubscript:(NSUInteger)index;
@end
@interface NSMutableArray (CFNSubscript)
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index;
- (void)sortWithOptions:(NSUInteger)options usingComparator:(NSComparisonResult (^)(id, id))comparator;
@end
@interface NSArray (CFNAdditions)
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test;
@end
@interface NSString (CFNAdditions)
- (BOOL)containsString:(NSString *)s;
@property (readonly) NSString *stringByRemovingPercentEncoding;
- (BOOL)isAbsolutePath;
@property (readonly, getter=isAbsolutePath) BOOL absolutePath;
@end
@interface NSData (CFNAdditions)
- (NSRange)rangeOfData:(NSData *)data options:(NSUInteger)mask range:(NSRange)range;
- (NSString *)base64EncodedStringWithOptions:(NSUInteger)options;
- (instancetype)initWithBase64EncodedData:(NSData *)data options:(NSUInteger)options;
@end
@interface NSPropertyListSerialization (CFNAdditions)
+ (NSData *)dataWithPropertyList:(id)plist format:(NSPropertyListFormat)format options:(NSUInteger)options error:(NSError **)error;
+ (id)propertyListWithData:(NSData *)data options:(NSUInteger)options format:(NSPropertyListFormat *)format error:(NSError **)error;
@end
@interface NSCoder (CFNAdditions)
- (id)decodeObjectOfClass:(Class)c forKey:(NSString *)key;
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key;
@end
@interface NSOperationQueue (CFNAdditions)
- (void)addOperationWithBlock:(void (^)(void))block;
@end

#ifndef NSSortStable
enum { NSSortStable = 1UL << 4 };
#endif
@interface NSLocale (CFNAdditions)
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier;
@end
@interface NSDateFormatter (CFNAdditions)
- (void)setLocale:(NSLocale *)locale;
- (void)setTimeZone:(NSTimeZone *)zone;
- (void)setDateFormat:(NSString *)format;
@end

typedef NSString *NSRunLoopMode;
@interface NSBlockOperation : NSOperation
+ (instancetype)blockOperationWithBlock:(void (^)(void))block;
@end
