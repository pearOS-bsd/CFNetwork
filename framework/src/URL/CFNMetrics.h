/* What a task collects for URLSession:task:didFinishCollectingMetrics:.  BSD-2-Clause. */
#import "URLInternal.h"

@interface NSURLSessionTaskTransactionMetrics () {
@public
	NSURLRequest *_request;
	NSURLResponse *_response;
	NSDate *_fetch, *_lookup, *_connect, *_secure, *_secured, *_connected, *_requestStart, *_requestEnd, *_responseStart, *_responseEnd;
	NSString *_protocol, *_local, *_remote;
	NSNumber *_localPort, *_remotePort, *_tlsVersion, *_tlsCipher;
	BOOL _proxy, _reused;
	NSURLSessionTaskMetricsResourceFetchType _fetchType;
	int64_t _requestHeader, _requestBody, _requestRaw, _responseHeader, _responseBody, _responseDecoded;
}
/* the addresses of the connection under this socket */
- (void)_cfnSocket:(CFReadStreamRef)stream;
@end

/* a task that has just ended: what the delegate is given */
NSURLSessionTaskMetrics *CFNTaskMetrics(NSArray *transactions, NSDate *start, NSUInteger redirects);
