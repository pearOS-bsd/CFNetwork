/*
 * URL loading (NSURLRequest, NSURLResponse, NSHTTPCookie, NSURLCache, NSURLSession) as CFNetwork has it on macOS.
 * Ours, BSD-2-Clause.  Behaviour and file formats: what macOS 26.7.2 does, compared by framework/test/urltest.m.
 */
#import <Foundation/Foundation.h>
#if __has_include(<CFNFoundationAdditions.h>)	/* the build on FreeBSD */
#import <CFNFoundationAdditions.h>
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
+ (NSURLResponse *)_cfnResponseFromArchive:(NSDictionary *)archive;
@end

@interface NSURLCache (CFNInternal)
- (void)_cfnFlush;
@end
