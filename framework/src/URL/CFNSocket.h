/* The WebSocket connection of one task (RFC 6455, permessage-deflate of RFC 7692).  BSD-2-Clause. */
#import <Foundation/Foundation.h>
#import "CFNLink.h"

@interface CFNSocket : NSObject
@property (copy) void (^deliver)(void (^block)(void));	/* runs a block on the delegate queue */
@property (copy) void (^closed)(NSInteger code, NSData *reason);	/* the delegate's didCloseWithCode */
@property (readonly) NSInteger closeCode;
@property (readonly, copy) NSData *closeReason;
@property NSInteger maximumMessageSize;
/* message: NSString or NSData.  Handlers wait until the connection is there. */
- (void)send:(id)message handler:(void (^)(NSError *))handler;
- (void)receive:(void (^)(id message, NSError *error))handler;
- (void)ping:(void (^)(NSError *))handler;
- (void)closeWithCode:(NSInteger)code reason:(NSData *)reason;
/* speaks over link until the connection ends; rest: what has already come; cancelled is asked now and then.  nil: closed by the closing handshake */
- (NSError *)run:(CFNLink *)link rest:(NSData *)rest extensions:(NSString *)extensions cancelled:(BOOL (^)(void))cancelled;
/* the task has ended with this error: every waiting handler, and every later one, gets it */
- (void)end:(NSError *)error;
@end

/* base64 of SHA-1 of the key and the protocol's constant: what the server has to answer */
NSString *CFNSocketAccept(NSString *key);
NSString *CFNSocketKey(void);
