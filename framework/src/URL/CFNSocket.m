/*
 * The WebSocket connection of one task.  Ours, BSD-2-Clause.  Behaviour (close codes, errors, order of callbacks): what macOS 26.7.2 does, compared by
 * framework/test/urltest.m, section "websocket".  One thread does all reading and writing: the link is not safe for two.
 */
#import "CFNSocket.h"
#import "URLInternal.h"
#include <CommonCrypto/CommonDigest.h>
#include <stdlib.h>
#include <unistd.h>
#include <zlib.h>

enum { OP_CONTINUE = 0, OP_TEXT = 1, OP_BINARY = 2, OP_CLOSE = 8, OP_PING = 9, OP_PONG = 10 };

NSString *CFNSocketKey(void)
{
	uint8_t raw[16];
	arc4random_buf(raw, sizeof(raw));
	return [[NSData dataWithBytes:raw length:sizeof(raw)] base64EncodedStringWithOptions:0];
}

NSString *CFNSocketAccept(NSString *key)
{
	const char *s = [key stringByAppendingString:@"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"].UTF8String;
	uint8_t digest[CC_SHA1_DIGEST_LENGTH];
	CC_SHA1(s, (CC_LONG)strlen(s), digest);
	return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
}

@implementation CFNSocket {
	NSMutableArray *_out;		/* @[opcode, payload, handler or NSNull] */
	NSMutableArray *_receivers, *_messages, *_pings;
	NSError *_ended;
	NSInteger _closeCode;
	NSData *_closeReason;
	NSInteger _wantCode;		/* the program's close */
	NSData *_wantReason;
	BOOL _closing;
	z_stream _in, _pack;
	BOOL _deflate, _inFresh, _packFresh;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_out = [NSMutableArray array];
		_receivers = [NSMutableArray array];
		_messages = [NSMutableArray array];
		_pings = [NSMutableArray array];
		_maximumMessageSize = 1 << 20;
	}
	return self;
}

- (NSInteger)closeCode { @synchronized (self) { return _closeCode; } }
- (NSData *)closeReason { @synchronized (self) { return _closeReason; } }

- (void)_call:(void (^)(void))block
{
	if (_deliver)
		_deliver(block);
	else
		block();
}

- (void)send:(id)message handler:(void (^)(NSError *))handler
{
	NSError *late;
	@synchronized (self) {
		late = _ended;
		if (!late) {
			BOOL text = [message isKindOfClass:[NSString class]];
			[_out addObject:@[@(text ? OP_TEXT : OP_BINARY), (text ? [message dataUsingEncoding:NSUTF8StringEncoding] : [message copy]) ?: [NSData data], [handler copy] ?: (id)NSNull.null]];
		}
	}
	if (late && handler)
		[self _call:^{ handler(late); }];
}

- (void)receive:(void (^)(id, NSError *))handler
{
	NSError *late = nil;
	id message = nil;
	@synchronized (self) {
		if (_messages.count && !_ended) {
			message = _messages[0];
			[_messages removeObjectAtIndex:0];
		} else if (_ended)
			late = _ended;
		else
			[_receivers addObject:[handler copy]];
	}
	if (message || late)
		[self _call:^{ handler(message, late); }];
}

- (void)ping:(void (^)(NSError *))handler
{
	NSError *late;
	@synchronized (self) {
		late = _ended;
		if (!late)
			[_out addObject:@[@(OP_PING), [NSMutableData dataWithLength:4], [handler copy] ?: (id)NSNull.null]];
	}
	if (late && handler)
		[self _call:^{ handler(late); }];
}

- (void)closeWithCode:(NSInteger)code reason:(NSData *)reason
{
	@synchronized (self) {
		if (!_wantCode && !_ended) {
			_wantCode = code;
			_wantReason = [reason copy];
		}
	}
}

- (void)end:(NSError *)error
{
	NSArray *waiting, *unsent, *pings;
	@synchronized (self) {
		if (_ended)
			return;
		_ended = error;
		waiting = [_receivers copy];
		unsent = [_out copy];
		pings = [_pings copy];
		[_receivers removeAllObjects];
		[_out removeAllObjects];
		[_pings removeAllObjects];
	}
	for (NSArray *o in unsent)
		if (o[2] != NSNull.null) {
			void (^h)(NSError *) = o[2];
			[self _call:^{ h(error); }];
		}
	for (void (^h)(NSError *) in pings)
		[self _call:^{ h(error); }];
	for (void (^h)(id, NSError *) in waiting)
		[self _call:^{ h(nil, error); }];
}

static NSError *posix(int code) { return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil]; }

- (NSData *)_deflated:(NSData *)data
{
	NSMutableData *out = [NSMutableData data];
	uint8_t buf[16384];
	_pack.next_in = (Bytef *)data.bytes;
	_pack.avail_in = (uInt)data.length;
	do {
		_pack.next_out = buf;
		_pack.avail_out = sizeof(buf);
		deflate(&_pack, Z_SYNC_FLUSH);
		[out appendBytes:buf length:sizeof(buf) - _pack.avail_out];
	} while (!_pack.avail_out);
	if (out.length >= 4)
		out.length -= 4;	/* the empty block the flush ends with */
	if (_packFresh)
		deflateReset(&_pack);
	return out;
}

/* nil: broken, or longer than the program takes (*big) */
- (NSData *)_inflated:(NSMutableData *)data big:(BOOL *)big
{
	static const uint8_t tail[] = { 0, 0, 0xff, 0xff };
	[data appendBytes:tail length:sizeof(tail)];
	NSMutableData *out = [NSMutableData data];
	uint8_t buf[16384];
	_in.next_in = data.mutableBytes;
	_in.avail_in = (uInt)data.length;
	do {
		_in.next_out = buf;
		_in.avail_out = sizeof(buf);
		int r = inflate(&_in, Z_SYNC_FLUSH);
		if (r != Z_OK && r != Z_STREAM_END && r != Z_BUF_ERROR)
			return nil;
		[out appendBytes:buf length:sizeof(buf) - _in.avail_out];
		if ((NSInteger)out.length > _maximumMessageSize) {
			*big = YES;
			return nil;
		}
		if (r != Z_OK)
			break;
	} while (_in.avail_in || !_in.avail_out);
	if (_inFresh)
		inflateReset(&_in);
	return out;
}

- (BOOL)_write:(CFNLink *)link bytes:(NSData *)data cancelled:(BOOL (^)(void))cancelled
{
	const uint8_t *p = data.bytes;
	NSUInteger n = data.length;
	while (n) {
		CFStreamStatus s = [link status];
		if (s == kCFStreamStatusError || s == kCFStreamStatusClosed)
			return NO;
		if (![link canWrite]) {
			if (cancelled())
				return NO;
			usleep(2000);
			continue;
		}
		CFIndex w = [link write:p length:n];
		if (w <= 0)
			return NO;
		p += w;
		n -= w;
	}
	return YES;
}

/* one frame of ours: always whole, always masked */
- (BOOL)_frame:(CFNLink *)link op:(int)op data:(NSData *)data cancelled:(BOOL (^)(void))cancelled
{
	BOOL packed = _deflate && (op == OP_TEXT || op == OP_BINARY) && data.length;
	if (packed)
		data = [self _deflated:data];
	uint8_t head[14];
	size_t h = 0;
	head[h++] = (uint8_t)(0x80 | (packed ? 0x40 : 0) | op);
	uint64_t n = data.length;
	if (n < 126)
		head[h++] = (uint8_t)(0x80 | n);
	else {
		int bytes = n < 65536 ? 2 : 8;
		head[h++] = 0x80 | (bytes == 2 ? 126 : 127);
		for (int i = bytes - 1; i >= 0; i--)
			head[h++] = (uint8_t)(n >> (8 * i));
	}
	uint8_t mask[4];
	arc4random_buf(mask, sizeof(mask));
	memcpy(head + h, mask, 4);
	h += 4;
	NSMutableData *all = [NSMutableData dataWithBytes:head length:h];
	[all appendData:data];
	uint8_t *p = (uint8_t *)all.mutableBytes + h;
	for (NSUInteger i = 0; i < n; i++)
		p[i] ^= mask[i & 3];
	return [self _write:link bytes:all cancelled:cancelled];
}

- (BOOL)_close:(CFNLink *)link code:(NSInteger)code reason:(NSData *)reason cancelled:(BOOL (^)(void))cancelled
{
	NSMutableData *d = [NSMutableData data];
	if (code && code != 1005) {
		uint8_t two[2] = { (uint8_t)(code >> 8), (uint8_t)code };
		[d appendBytes:two length:2];
		if (reason)
			[d appendBytes:reason.bytes length:MIN(reason.length, 123u)];
	}
	return [self _frame:link op:OP_CLOSE data:d cancelled:cancelled];
}

- (void)_message:(id)message
{
	void (^h)(id, NSError *) = nil;
	@synchronized (self) {
		if (_receivers.count) {
			h = _receivers[0];
			[_receivers removeObjectAtIndex:0];
		} else
			[_messages addObject:message];
	}
	if (h)
		[self _call:^{ h(message, nil); }];
}

- (NSError *)run:(CFNLink *)link rest:(NSData *)rest extensions:(NSString *)extensions cancelled:(BOOL (^)(void))cancelled
{
	if ([extensions.lowercaseString containsString:@"permessage-deflate"]) {
		_deflate = inflateInit2(&_in, -15) == Z_OK && deflateInit2(&_pack, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) == Z_OK;
		_inFresh = [extensions.lowercaseString containsString:@"server_no_context_takeover"];
		_packFresh = [extensions.lowercaseString containsString:@"client_no_context_takeover"];
	}
	NSError *result = [self _talk:link rest:rest cancelled:cancelled];
	if (_deflate) {
		inflateEnd(&_in);
		deflateEnd(&_pack);
	}
	return result;
}

- (NSError *)_talk:(CFNLink *)link rest:(NSData *)rest cancelled:(BOOL (^)(void))cancelled
{
	NSMutableData *in = [NSMutableData dataWithData:rest ?: [NSData data]], *message = nil;
	int type = 0;
	BOOL packed = NO, end = NO;
	CFAbsoluteTime closeSent = 0;
	for (;;) {
		BOOL idle = YES;
		if (cancelled()) {
			if (!_closing)
				[self _close:link code:0 reason:nil cancelled:^BOOL { return NO; }];
			return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
		}
		/* out */
		NSArray *next = nil;
		NSInteger want = 0;
		NSData *why = nil;
		@synchronized (self) {
			if (_out.count && !_closing) {
				next = _out[0];
				[_out removeObjectAtIndex:0];
				if ([next[0] intValue] == OP_PING && next[2] != NSNull.null)
					[_pings addObject:next[2]];
			} else if (_wantCode && !_closing) {
				want = _wantCode;
				why = _wantReason;
			}
		}
		if (next) {
			idle = NO;
			int op = [next[0] intValue];
			BOOL sent = [self _frame:link op:op data:next[1] cancelled:cancelled];
			if (op != OP_PING && next[2] != NSNull.null) {
				void (^h)(NSError *) = next[2];
				NSError *e = sent ? nil : posix(ENOTCONN);
				[self _call:^{ h(e); }];
			}
			if (!sent)
				return posix(ENOTCONN);
		}
		if (want) {
			_closing = YES;
			closeSent = CFAbsoluteTimeGetCurrent();
			if (![self _close:link code:want reason:why cancelled:cancelled])
				return posix(ENOTCONN);
		}
		/* in */
		CFStreamStatus s = [link status];
		if (s == kCFStreamStatusError || s == kCFStreamStatusAtEnd || s == kCFStreamStatusClosed)
			end = YES;
		else if ([link hasBytes]) {
			uint8_t buf[32768];
			CFIndex r = [link read:buf length:sizeof(buf)];
			if (r <= 0)
				end = YES;
			else {
				[in appendBytes:buf length:r];
				idle = NO;
			}
		}
		while (in.length >= 2) {
			const uint8_t *p = in.bytes;
			int fin = p[0] >> 7, compressed = p[0] & 0x40, op = p[0] & 15, masked = p[1] >> 7;
			uint64_t n = p[1] & 127;
			size_t h = 2;
			if (n >= 126) {
				int bytes = n == 126 ? 2 : 8;
				if (in.length < h + bytes)
					break;
				n = 0;
				for (int i = 0; i < bytes; i++)
					n = n << 8 | p[h++];
			}
			if ((p[0] & 0x30) || (compressed && !_deflate) || (op >= 8 && (!fin || n > 125))) {
				[self _close:link code:1002 reason:nil cancelled:cancelled];
				return posix(EPROTO);
			}
			if (op < 8 && (n > (uint64_t)_maximumMessageSize || message.length + n > (uint64_t)_maximumMessageSize)) {
				[self _close:link code:1009 reason:nil cancelled:cancelled];
				return posix(EMSGSIZE);
			}
			size_t m = masked ? 4 : 0;
			if (in.length < h + m + n)
				break;
			NSMutableData *data = [NSMutableData dataWithBytes:p + h + m length:(NSUInteger)n];
			if (masked) {
				uint8_t *d = data.mutableBytes;
				for (uint64_t i = 0; i < n; i++)
					d[i] ^= p[h + (i & 3)];
			}
			[in replaceBytesInRange:NSMakeRange(0, h + m + (NSUInteger)n) withBytes:NULL length:0];
			idle = NO;
			if (op == OP_PING) {
				if (!_closing)
					[self _frame:link op:OP_PONG data:data cancelled:cancelled];
			} else if (op == OP_PONG) {
				void (^handler)(NSError *) = nil;
				@synchronized (self) {
					if (_pings.count) {
						handler = _pings[0];
						[_pings removeObjectAtIndex:0];
					}
				}
				if (handler)
					[self _call:^{ handler(nil); }];
			} else if (op == OP_CLOSE) {
				const uint8_t *d = data.bytes;
				NSInteger code = n >= 2 ? d[0] << 8 | d[1] : 1005;
				NSData *reason = n > 2 ? [data subdataWithRange:NSMakeRange(2, (NSUInteger)n - 2)] : n == 2 ? nil : [NSData data];
				@synchronized (self) {
					_closeCode = code;
					_closeReason = reason;
				}
				BOOL ours = _closing;
				if (!ours)
					[self _close:link code:code reason:nil cancelled:cancelled];
				/* what waits for a message learns of the end before the delegate does; after a close of our own the task is cancelled for them */
				[self end:ours ? [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil] : posix(ENOTCONN)];
				void (^tell)(NSInteger, NSData *) = _closed;
				if (tell)
					[self _call:^{ tell(code, reason); }];
				return nil;
			} else {
				if ((op == OP_CONTINUE) != (message != nil) || (op != OP_CONTINUE && op != OP_TEXT && op != OP_BINARY)) {
					[self _close:link code:1002 reason:nil cancelled:cancelled];
					return posix(EPROTO);
				}
				if (op != OP_CONTINUE) {
					message = [NSMutableData data];
					type = op;
					packed = compressed != 0;
				}
				[message appendData:data];
				if (!fin)
					continue;
				BOOL big = NO;
				NSData *whole = packed ? [self _inflated:message big:&big] : message;
				message = nil;
				id value = !whole ? nil : type == OP_TEXT ? (id)[[NSString alloc] initWithData:whole encoding:NSUTF8StringEncoding] : (id)[whole copy];
				if (!value) {
					[self _close:link code:big ? 1009 : 1002 reason:nil cancelled:cancelled];
					return posix(big ? EMSGSIZE : EPROTO);
				}
				[self _message:value];
			}
		}
		if (end)
			return posix(ENOTCONN);
		if (closeSent && CFAbsoluteTimeGetCurrent() - closeSent > 10)
			return nil;
		if (idle)
			usleep(5000);
	}
}

@end
