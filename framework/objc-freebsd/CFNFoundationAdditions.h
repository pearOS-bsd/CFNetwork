/* What framework/src/URL uses of Foundation and the open headers do not declare.  Included after Foundation.h on FreeBSD.  Ours, BSD-2-Clause. */
#import <Foundation/Foundation.h>

extern NSString *const NSURLErrorFailingURLErrorKey, *const NSURLErrorFailingURLStringErrorKey;

@interface NSURLComponents : NSObject
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
- (NSString *)percentEncodedPath;
- (NSString *)percentEncodedQuery;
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
- (BOOL)isAbsolutePath;
@property (readonly, getter=isAbsolutePath) BOOL absolutePath;
@end
@interface NSData (CFNAdditions)
- (NSRange)rangeOfData:(NSData *)data options:(NSUInteger)mask range:(NSRange)range;
- (NSString *)base64EncodedStringWithOptions:(NSUInteger)options;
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
