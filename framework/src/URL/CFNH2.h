/*
 * One HTTP/2 connection (RFC 9113) over an open TLS stream pair, shared by the tasks of a session.  The framing and HPACK are nghttp2's, in
 * /usr/lib/libapple_nghttp2.dylib as on macOS.  BSD-2-Clause.
 */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

/* NO when the library is not there: then h2 is not offered */
extern BOOL CFNH2Available(void);

@interface CFNH2Stream : NSObject {
@public
	int32_t number;
	NSInteger status;			/* of the final headers; 0 before */
	NSMutableArray *headers;		/* [name, value] */
	NSMutableData *body;
	NSData *request;			/* the body to send */
	NSUInteger sent;
	BOOL answered, done;			/* the final headers are in; the stream is closed */
	uint32_t code;				/* HTTP/2 error code it closed with */
}
@end

@interface CFNH2 : NSObject
/* takes over the two streams (closes and releases them in the end); nil when the session cannot be made */
- (instancetype)initWithRead:(CFReadStreamRef)in write:(CFWriteStreamRef)out;
/* NO when no new request can go here (closed, broken or told to go away) */
- (BOOL)usable;
/* headers: [name, value] with the pseudo-headers first; nil when the request cannot be started */
- (CFNH2Stream *)open:(NSArray *)headers body:(NSData *)body;
/* sends and receives what it can without waiting; NO when the connection is over */
- (BOOL)work;
- (void)cancel:(CFNH2Stream *)stream;
/* the server said it did not take the stream up: it can be sent again elsewhere */
- (BOOL)refused:(CFNH2Stream *)stream;
@end
