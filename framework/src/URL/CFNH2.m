/*
 * One HTTP/2 connection for NSURLSession, see CFNH2.h.  Every method takes the connection's lock: the threads of the tasks that share it take turns moving the
 * bytes, there is no thread of its own.  BSD-2-Clause.
 */
#import "CFNH2.h"
#include <dlfcn.h>
#include <sys/types.h>
#include <nghttp2/nghttp2.h>

#define EACH(F) F(session_callbacks_new) F(session_callbacks_del) F(session_callbacks_set_on_begin_headers_callback) F(session_callbacks_set_on_header_callback) \
	F(session_callbacks_set_on_frame_recv_callback) F(session_callbacks_set_on_data_chunk_recv_callback) F(session_callbacks_set_on_stream_close_callback) \
	F(session_client_new) F(session_del) F(submit_settings) F(submit_window_update) F(submit_request) F(submit_rst_stream) F(session_mem_send) F(session_mem_recv) \
	F(session_get_stream_user_data) F(session_want_read) F(session_want_write)
#define DECLARE(n) static __typeof__(&nghttp2_##n) p_##n;
EACH(DECLARE)

BOOL CFNH2Available(void)
{
	static BOOL all;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		void *h = dlopen("/usr/lib/libapple_nghttp2.dylib", RTLD_NOW | RTLD_LOCAL);
		if (!h)
			return;
		all = YES;
#define FIND(n) if (!(p_##n = (__typeof__(p_##n))dlsym(h, "nghttp2_" #n))) all = NO;
		EACH(FIND)
	});
	return all;
}

@implementation CFNH2Stream
@end

@interface CFNH2 () {
@public
	CFReadStreamRef _in;
	CFWriteStreamRef _out;
	nghttp2_session *_session;
	NSMutableData *_pending;		/* bytes not yet taken by the socket */
	NSMutableDictionary *_streams;		/* number -> CFNH2Stream, while open */
	int32_t _last;				/* the highest stream the server will handle, after GOAWAY */
	BOOL _going, _dead;
}
@end

static CFNH2Stream *streamOf(nghttp2_session *s, int32_t number)
{
	return (__bridge CFNH2Stream *)p_session_get_stream_user_data(s, number);
}

static int onBeginHeaders(nghttp2_session *s, const nghttp2_frame *frame, void *me)
{
	CFNH2Stream *st = streamOf(s, frame->hd.stream_id);
	if (st && !st->answered)
		[st->headers removeAllObjects];
	return 0;
}

static int onHeader(nghttp2_session *s, const nghttp2_frame *frame, const uint8_t *name, size_t namelen, const uint8_t *value, size_t valuelen, uint8_t flags, void *me)
{
	CFNH2Stream *st = streamOf(s, frame->hd.stream_id);
	if (!st || st->answered)	/* trailers are not reported */
		return 0;
	NSString *n = [[NSString alloc] initWithBytes:name length:namelen encoding:NSISOLatin1StringEncoding];
	NSString *v = [[NSString alloc] initWithBytes:value length:valuelen encoding:NSISOLatin1StringEncoding];
	if ([n isEqual:@":status"])
		st->status = v.integerValue;
	else
		[st->headers addObject:@[n, v]];
	return 0;
}

static int onFrame(nghttp2_session *s, const nghttp2_frame *frame, void *me)
{
	CFNH2 *c = (__bridge CFNH2 *)me;
	if (frame->hd.type == NGHTTP2_GOAWAY) {
		c->_going = YES;
		c->_last = frame->goaway.last_stream_id;
	} else if (frame->hd.type == NGHTTP2_HEADERS) {
		CFNH2Stream *st = streamOf(s, frame->hd.stream_id);
		if (st && st->status >= 200)	/* 100 Continue and the like are not the answer */
			st->answered = YES;
	}
	return 0;
}

static int onData(nghttp2_session *s, uint8_t flags, int32_t number, const uint8_t *data, size_t len, void *me)
{
	CFNH2Stream *st = streamOf(s, number);
	if (st)
		[st->body appendBytes:data length:len];
	return 0;
}

static int onClose(nghttp2_session *s, int32_t number, uint32_t code, void *me)
{
	CFNH2 *c = (__bridge CFNH2 *)me;
	CFNH2Stream *st = streamOf(s, number);
	if (st) {
		st->done = YES;
		st->code = code;
		[c->_streams removeObjectForKey:@(number)];
	}
	return 0;
}

static ssize_t readBody(nghttp2_session *s, int32_t number, uint8_t *buf, size_t length, uint32_t *flags, nghttp2_data_source *source, void *me)
{
	CFNH2Stream *st = (__bridge CFNH2Stream *)source->ptr;
	size_t n = MIN(length, st->request.length - st->sent);
	memcpy(buf, (const uint8_t *)st->request.bytes + st->sent, n);
	st->sent += n;
	if (st->sent == st->request.length)
		*flags |= NGHTTP2_DATA_FLAG_EOF;
	return n;
}

@implementation CFNH2
- (instancetype)initWithRead:(CFReadStreamRef)in write:(CFWriteStreamRef)out
{
	if (!(self = [super init]) || !CFNH2Available())
		return nil;
	nghttp2_session_callbacks *cb;
	if (p_session_callbacks_new(&cb))
		return nil;
	p_session_callbacks_set_on_begin_headers_callback(cb, onBeginHeaders);
	p_session_callbacks_set_on_header_callback(cb, onHeader);
	p_session_callbacks_set_on_frame_recv_callback(cb, onFrame);
	p_session_callbacks_set_on_data_chunk_recv_callback(cb, onData);
	p_session_callbacks_set_on_stream_close_callback(cb, onClose);
	int failed = p_session_client_new(&_session, cb, (__bridge void *)self);
	p_session_callbacks_del(cb);
	if (failed)
		return nil;
	_pending = [NSMutableData data];
	_streams = [NSMutableDictionary dictionary];
	/* no pushed streams; wide windows, so that a large answer does not wait for this side */
	nghttp2_settings_entry settings[] = { { NGHTTP2_SETTINGS_ENABLE_PUSH, 0 }, { NGHTTP2_SETTINGS_INITIAL_WINDOW_SIZE, 1 << 21 } };
	p_submit_settings(_session, NGHTTP2_FLAG_NONE, settings, 2);
	p_submit_window_update(_session, NGHTTP2_FLAG_NONE, 0, (1 << 24) - 65535);
	_in = in;
	_out = out;
	return self;
}

- (void)dealloc
{
	if (_session)
		p_session_del(_session);
	if (_in) {
		CFReadStreamClose(_in);
		CFRelease(_in);
	}
	if (_out) {
		CFWriteStreamClose(_out);
		CFRelease(_out);
	}
}

- (BOOL)usable
{
	@synchronized (self) {
		[self _move];	/* a server that has closed while nothing ran is noticed here */
		return !_dead && !_going;
	}
}

- (CFNH2Stream *)open:(NSArray *)headers body:(NSData *)body
{
	@synchronized (self) {
		if (_dead || _going)
			return nil;
		nghttp2_nv nv[headers.count];
		NSMutableArray *keep = [NSMutableArray array];
		NSUInteger i = 0;
		for (NSArray *h in headers) {
			NSData *n = [h[0] dataUsingEncoding:NSUTF8StringEncoding], *v = [h[1] dataUsingEncoding:NSUTF8StringEncoding];
			[keep addObject:n];
			[keep addObject:v];
			nv[i++] = (nghttp2_nv){ (uint8_t *)n.bytes, (uint8_t *)v.bytes, n.length, v.length, NGHTTP2_NV_FLAG_NONE };
		}
		CFNH2Stream *st = [CFNH2Stream new];
		st->headers = [NSMutableArray array];
		st->body = [NSMutableData data];
		st->request = body;
		nghttp2_data_provider provider = { .source.ptr = (__bridge void *)st, .read_callback = readBody };
		int32_t number = p_submit_request(_session, NULL, nv, i, body.length ? &provider : NULL, (__bridge void *)st);
		if (number < 0)
			return nil;
		st->number = number;
		_streams[@(number)] = st;
		return st;
	}
}

/* with the lock held */
- (void)_move
{
	while (!_dead) {
		if (!_pending.length) {
			const uint8_t *p;
			ssize_t n = p_session_mem_send(_session, &p);
			if (n < 0)
				_dead = YES;
			else if (n)
				[_pending appendBytes:p length:n];
		}
		if (!_pending.length || !CFWriteStreamCanAcceptBytes(_out))
			break;
		CFIndex w = CFWriteStreamWrite(_out, _pending.bytes, _pending.length);
		if (w <= 0) {
			_dead = YES;
			break;
		}
		[_pending replaceBytesInRange:NSMakeRange(0, w) withBytes:NULL length:0];
	}
	for (int i = 0; i < 32 && !_dead; i++) {
		CFStreamStatus s = CFReadStreamGetStatus(_in);
		if (s == kCFStreamStatusError || s == kCFStreamStatusAtEnd || s == kCFStreamStatusClosed) {
			_dead = YES;
			break;
		}
		if (!CFReadStreamHasBytesAvailable(_in))
			break;
		uint8_t buf[32768];
		CFIndex r = CFReadStreamRead(_in, buf, sizeof(buf));
		if (r <= 0 || p_session_mem_recv(_session, buf, r) != r) {
			_dead = YES;
			break;
		}
	}
	if (_going && !p_session_want_read(_session) && !p_session_want_write(_session))
		_dead = YES;
}

- (BOOL)work
{
	@synchronized (self) {
		[self _move];
		return !_dead;
	}
}

- (void)cancel:(CFNH2Stream *)st
{
	@synchronized (self) {
		if (!st->done && !_dead) {
			p_submit_rst_stream(_session, NGHTTP2_FLAG_NONE, st->number, NGHTTP2_CANCEL);
			[self _move];
		}
	}
}

- (BOOL)refused:(CFNH2Stream *)st
{
	@synchronized (self) {
		return (_going && st->number > _last) || (st->done && st->code == NGHTTP2_REFUSED_STREAM);
	}
}
@end
