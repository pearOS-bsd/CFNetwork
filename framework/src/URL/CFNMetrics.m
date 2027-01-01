/*
 * NSURLSessionTaskMetrics and NSURLSessionTaskTransactionMetrics.  Ours, BSD-2-Clause.  Which values there are for a new connection, a kept one, a
 * cached answer and a failure: as macOS 26.7.2 (urltest section "metrics").
 */
#import "CFNMetrics.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>

@implementation NSURLSessionTaskTransactionMetrics

static void endpoint(int s, BOOL peer, NSString *__strong *address, NSNumber *__strong *port)
{
	struct sockaddr_storage a;
	socklen_t n = sizeof(a);
	char text[INET6_ADDRSTRLEN];
	if (peer ? getpeername(s, (struct sockaddr *)&a, &n) : getsockname(s, (struct sockaddr *)&a, &n))
		return;
	const void *raw;
	uint16_t number;
	if (a.ss_family == AF_INET) {
		raw = &((struct sockaddr_in *)&a)->sin_addr;
		number = ((struct sockaddr_in *)&a)->sin_port;
	} else if (a.ss_family == AF_INET6) {
		raw = &((struct sockaddr_in6 *)&a)->sin6_addr;
		number = ((struct sockaddr_in6 *)&a)->sin6_port;
	} else
		return;
	if (inet_ntop(a.ss_family, raw, text, sizeof(text))) {
		*address = @(text);
		*port = @(ntohs(number));
	}
}

- (void)_cfnSocket:(CFReadStreamRef)stream
{
	CFDataRef handle = stream ? CFReadStreamCopyProperty(stream, kCFStreamPropertySocketNativeHandle) : NULL;
	if (!handle)
		return;
	int s = *(const CFSocketNativeHandle *)CFDataGetBytePtr(handle);
	CFRelease(handle);
	endpoint(s, NO, &_local, &_localPort);
	endpoint(s, YES, &_remote, &_remotePort);
}

- (NSURLRequest *)request { return _request; }
- (NSURLResponse *)response { return _response; }
- (NSDate *)fetchStartDate { return _fetch; }
- (NSDate *)domainLookupStartDate { return _lookup; }
- (NSDate *)domainLookupEndDate { return _lookup; }	/* the stream looks up and connects in one step */
- (NSDate *)connectStartDate { return _connect; }
- (NSDate *)secureConnectionStartDate { return _secure; }
- (NSDate *)secureConnectionEndDate { return _secured; }
- (NSDate *)connectEndDate { return _connected; }
- (NSDate *)requestStartDate { return _requestStart; }
- (NSDate *)requestEndDate { return _requestEnd; }
- (NSDate *)responseStartDate { return _responseStart; }
- (NSDate *)responseEndDate { return _responseEnd; }
- (NSString *)networkProtocolName { return _protocol; }
- (BOOL)isProxyConnection { return _proxy; }
- (BOOL)isReusedConnection { return _reused; }
- (NSURLSessionTaskMetricsResourceFetchType)resourceFetchType { return _fetchType; }
- (int64_t)countOfRequestHeaderBytesSent { return _requestHeader; }
- (int64_t)countOfRequestBodyBytesSent { return _requestBody; }
- (int64_t)countOfRequestBodyBytesBeforeEncoding { return _requestRaw; }
- (int64_t)countOfResponseHeaderBytesReceived { return _responseHeader; }
- (int64_t)countOfResponseBodyBytesReceived { return _responseBody; }
- (int64_t)countOfResponseBodyBytesAfterDecoding { return _responseDecoded; }
- (NSString *)localAddress { return _local; }
- (NSNumber *)localPort { return _localPort; }
- (NSString *)remoteAddress { return _remote; }
- (NSNumber *)remotePort { return _remotePort; }
- (NSNumber *)negotiatedTLSProtocolVersion { return _tlsVersion; }
- (NSNumber *)negotiatedTLSCipherSuite { return _tlsCipher; }
- (BOOL)isCellular { return NO; }
- (BOOL)isExpensive { return NO; }
- (BOOL)isConstrained { return NO; }
- (BOOL)isMultipath { return NO; }
- (NSURLSessionTaskMetricsDomainResolutionProtocol)domainResolutionProtocol { return NSURLSessionTaskMetricsDomainResolutionProtocolUnknown; }

@end

@implementation NSURLSessionTaskMetrics {
@public
	NSArray *_transactions;
	NSDateInterval *_interval;
	NSUInteger _redirects;
}
- (NSArray *)transactionMetrics { return _transactions; }
- (NSDateInterval *)taskInterval { return _interval; }
- (NSUInteger)redirectCount { return _redirects; }
@end

NSURLSessionTaskMetrics *CFNTaskMetrics(NSArray *transactions, NSDate *start, NSUInteger redirects)
{
	NSURLSessionTaskMetrics *m = [NSURLSessionTaskMetrics new];
	m->_transactions = [transactions copy] ?: @[];
	NSDate *now = [NSDate date];
	m->_interval = [[NSDateInterval alloc] initWithStartDate:start ?: now endDate:now];
	m->_redirects = redirects;
	return m;
}
