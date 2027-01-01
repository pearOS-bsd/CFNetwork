#import "CFNLink.h"
#import <Security/SecureTransport.h>
extern const CFStringRef kCFStreamPropertySSLContext;
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#import <Security/SecureTransport.h>
#include <dlfcn.h>

/* libssl of LibreSSL 3.3 as macOS has it: the calls used, declared here (the SDK has no headers for them) */
typedef struct ssl_st SSL;
typedef struct ssl_ctx_st SSL_CTX;
typedef struct bio_st BIO;
typedef struct x509_st X509;
#define SSL_CTRL_SET_TLSEXT_HOSTNAME 55
#define BIO_C_SET_BUF_MEM_EOF_RETURN 130
#define SSL_ERROR_WANT_READ 2
#define SSL_ERROR_WANT_WRITE 3
#define SSL_ERROR_WANT_X509_LOOKUP 4
#define SSL_ERROR_ZERO_RETURN 6
#define CALLS \
	X(const void *, TLS_client_method, (void)) X(SSL_CTX *, SSL_CTX_new, (const void *)) X(SSL *, SSL_new, (SSL_CTX *)) X(void, SSL_free, (SSL *)) \
	X(void, SSL_set_bio, (SSL *, BIO *, BIO *)) X(void, SSL_set_connect_state, (SSL *)) X(int, SSL_do_handshake, (SSL *)) X(int, SSL_read, (SSL *, void *, int)) \
	X(int, SSL_write, (SSL *, const void *, int)) X(int, SSL_get_error, (const SSL *, int)) X(long, SSL_ctrl, (SSL *, int, long, void *)) \
	X(int, SSL_set_alpn_protos, (SSL *, const unsigned char *, unsigned int)) X(void, SSL_get0_alpn_selected, (const SSL *, const unsigned char **, unsigned int *)) \
	X(int, SSL_version, (const SSL *)) X(const void *, SSL_get_current_cipher, (const SSL *)) X(uint16_t, SSL_CIPHER_get_value, (const void *)) \
	X(void *, SSL_get_peer_cert_chain, (const SSL *)) X(void, SSL_CTX_set_client_cert_cb, (SSL_CTX *, int (*)(SSL *, X509 **, void **))) \
	X(int, SSL_set_min_proto_version, (SSL *, uint16_t)) X(int, SSL_set_max_proto_version, (SSL *, uint16_t)) X(int, sk_num, (const void *)) \
	X(void *, sk_value, (const void *, int)) X(int, i2d_X509, (X509 *, unsigned char **)) X(BIO *, BIO_new, (const void *)) X(const void *, BIO_s_mem, (void)) \
	X(int, BIO_write, (BIO *, const void *, int)) X(int, BIO_read, (BIO *, void *, int)) X(long, BIO_ctrl, (BIO *, int, long, void *)) X(void, ERR_clear_error, (void))
#define X(r, n, a) static r (*p_##n) a;
CALLS
#undef X

static SSL_CTX *context;

/* a server that asks for a certificate: the connection is made again by the streams, which know how to show one */
static int asked(SSL *ssl, X509 **certificate, void **key)
{
	return -1;	/* SSL_ERROR_WANT_X509_LOOKUP */
}

BOOL CFNTLSAvailable(void)
{
	static BOOL there;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		void *ssl = dlopen("/usr/lib/libssl.48.dylib", RTLD_LAZY | RTLD_LOCAL);
		if (!ssl)
			return;
		BOOL all = YES;
#define X(r, n, a) p_##n = (r (*) a)dlsym(ssl, #n); all = all && p_##n;
		CALLS
#undef X
		if (!all || !(context = p_SSL_CTX_new(p_TLS_client_method())))
			return;
		p_SSL_CTX_set_client_cert_cb(context, asked);
		there = YES;
	});
	return there;
}

@implementation CFNLink {
	SSL *_ssl;
	BIO *_from, *_to;	/* what came from the server, what goes to it */
	NSMutableData *_clear, *_wire;	/* read and not yet taken; to be written to the stream */
	BOOL _shaken, _end, _failed, _certificate;
	CFStreamError _why;
}

- (instancetype)initWithRead:(CFReadStreamRef)r write:(CFWriteStreamRef)w
{
	if ((self = [super init])) {
		in = r;
		out = w;
	}
	return self;
}
- (void)dealloc
{
	if (_ssl)
		p_SSL_free(_ssl);	/* and its two buffers */
	if (in) {
		CFReadStreamClose(in);
		CFRelease(in);
	}
	if (out) {
		CFWriteStreamClose(out);
		CFRelease(out);
	}
}

- (BOOL)startTLS:(NSString *)host h2:(BOOL)h2 lowest:(int)lowest highest:(int)highest
{
	if (!CFNTLSAvailable() || !(_ssl = p_SSL_new(context)))
		return NO;
	_from = p_BIO_new(p_BIO_s_mem());
	_to = p_BIO_new(p_BIO_s_mem());
	p_BIO_ctrl(_from, BIO_C_SET_BUF_MEM_EOF_RETURN, -1, NULL);	/* empty is "not yet", not the end */
	p_SSL_set_bio(_ssl, _from, _to);
	p_SSL_set_connect_state(_ssl);
	const char *name = host.UTF8String;
	/* no server name for an address */
	if ([host rangeOfString:@":"].location == NSNotFound && [host rangeOfCharacterFromSet:[(NSCharacterSet *)[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet]].location != NSNotFound)
		p_SSL_ctrl(_ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, 0, (void *)name);
	static const unsigned char both[] = "\2h2\10http/1.1";
	p_SSL_set_alpn_protos(_ssl, h2 ? both : both + 3, h2 ? sizeof(both) - 1 : sizeof(both) - 4);
	if (lowest)
		p_SSL_set_min_proto_version(_ssl, (uint16_t)lowest);
	if (highest)
		p_SSL_set_max_proto_version(_ssl, (uint16_t)highest);
	_clear = [NSMutableData data];
	_wire = [NSMutableData data];
	return YES;
}
- (BOOL)usesTLS { return _ssl != NULL; }

- (void)_fail:(int)code
{
	if (_failed)
		return;
	_failed = YES;
	_why = (CFStreamError){ kCFStreamErrorDomainSSL, code };
}

/* what waits to go out, as far as the stream takes it */
- (void)_send
{
	uint8_t buf[16384];
	int n;
	while ((n = p_BIO_read(_to, buf, sizeof(buf))) > 0)
		[_wire appendBytes:buf length:n];
	while (_wire.length && CFWriteStreamCanAcceptBytes(out)) {
		CFIndex w = CFWriteStreamWrite(out, _wire.bytes, _wire.length);
		if (w <= 0) {
			_failed = YES;
			_why = CFWriteStreamGetError(out);
			return;
		}
		[_wire replaceBytesInRange:NSMakeRange(0, w) withBytes:NULL length:0];
	}
}

/* The proxy refused the tunnel.  The stream then stays halted and says it can be read and written, but a read or a write of it blocks
   until the time-out; only the answer it keeps tells.  So: ask the stream what it can do first, then this, and only then read or write. */
- (BOOL)_refused
{
	CFHTTPMessageRef answer = (CFHTTPMessageRef)CFReadStreamCopyProperty(in, kCFStreamPropertyCONNECTResponse);
	if (!answer)
		return NO;
	BOOL refused = CFHTTPMessageIsHeaderComplete(answer) && CFHTTPMessageGetResponseStatusCode(answer) / 100 != 2;
	CFRelease(answer);
	if (refused)
		[self _fail:errSSLClosedAbort];
	return refused;
}

/* everything that can be done without waiting */
- (void)_move
{
	if (_failed)
		return;
	[self _send];
	BOOL closed = NO;
	for (int i = 0; i < 8 && !_failed; i++) {
		CFStreamStatus s = CFReadStreamGetStatus(in);
		if (s == kCFStreamStatusError) {
			_failed = YES;
			_why = CFReadStreamGetError(in);
			return;
		}
		if (s == kCFStreamStatusAtEnd || s == kCFStreamStatusClosed) {
			closed = YES;
			break;
		}
		BOOL has = CFReadStreamHasBytesAvailable(in);
		if (!_shaken && [self _refused])
			return;
		if (!has || _clear.length > 1 << 18)
			break;
		uint8_t buf[32768];
		CFIndex r = CFReadStreamRead(in, buf, sizeof(buf));
		if (r < 0) {
			_failed = YES;
			_why = CFReadStreamGetError(in);
			return;
		}
		if (!r) {
			closed = YES;
			break;
		}
		p_BIO_write(_from, buf, (int)r);
	}
	if (!_shaken && [self _refused])
		return;
	/* the handshake starts once the socket is there */
	CFStreamStatus o = CFWriteStreamGetStatus(out);
	if (o == kCFStreamStatusError) {
		_failed = YES;
		_why = CFWriteStreamGetError(out);
		return;
	}
	if (o == kCFStreamStatusNotOpen || o == kCFStreamStatusOpening) {
		if (closed)
			[self _fail:errSSLClosedAbort];
		return;
	}
	if (!_shaken) {
		p_ERR_clear_error();
		int r = p_SSL_do_handshake(_ssl);
		if (r == 1)
			_shaken = YES;
		else {
			int e = p_SSL_get_error(_ssl, r);
			if (e == SSL_ERROR_WANT_X509_LOOKUP) {
				_certificate = YES;
				[self _fail:errSSLPeerHandshakeFail];
			} else if (e != SSL_ERROR_WANT_READ && e != SSL_ERROR_WANT_WRITE) {
				[self _send];	/* the alert */
				[self _fail:errSSLPeerHandshakeFail];
			} else if (closed)
				[self _fail:errSSLClosedAbort];
		}
		[self _send];
	}
	if (_shaken && !_end) {
		uint8_t buf[32768];
		while (_clear.length <= 1 << 18) {
			p_ERR_clear_error();
			int r = p_SSL_read(_ssl, buf, sizeof(buf));
			if (r > 0) {
				[_clear appendBytes:buf length:r];
				continue;
			}
			int e = p_SSL_get_error(_ssl, r);
			if (e == SSL_ERROR_ZERO_RETURN || (closed && e == SSL_ERROR_WANT_READ))
				_end = YES;
			else if (e != SSL_ERROR_WANT_READ && e != SSL_ERROR_WANT_WRITE) {
				if (closed)
					_end = YES;
				else
					[self _fail:errSSLProtocol];
			}
			break;
		}
		[self _send];
	}
}

- (BOOL)canWrite
{
	if (!_ssl) {
		BOOL can = CFWriteStreamCanAcceptBytes(out);
		return ![self _refused] && can;
	}
	[self _move];
	return _shaken && !_failed && !_wire.length && CFWriteStreamCanAcceptBytes(out);
}
- (CFIndex)write:(const uint8_t *)bytes length:(CFIndex)length
{
	if (!_ssl)
		return CFWriteStreamWrite(out, bytes, length);
	p_ERR_clear_error();
	int w = p_SSL_write(_ssl, bytes, (int)MIN(length, 16384));
	if (w <= 0) {
		[self _fail:errSSLProtocol];
		return -1;
	}
	[self _send];
	return w;
}
- (BOOL)hasBytes
{
	if (!_ssl) {
		BOOL has = CFReadStreamHasBytesAvailable(in);
		return ![self _refused] && has;
	}
	[self _move];
	return _clear.length || _end;
}
- (CFIndex)read:(uint8_t *)buffer length:(CFIndex)length
{
	if (!_ssl)
		return CFReadStreamRead(in, buffer, length);
	CFIndex n = MIN(length, (CFIndex)_clear.length);
	memcpy(buffer, _clear.bytes, n);
	[_clear replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0];
	return n || _end ? n : -1;
}
- (CFStreamStatus)status
{
	if (!_ssl) {
		if (_failed)
			return kCFStreamStatusError;
		CFStreamStatus r = CFReadStreamGetStatus(in), w = CFWriteStreamGetStatus(out);
		if (r == kCFStreamStatusError || w == kCFStreamStatusError)
			return kCFStreamStatusError;
		if (r == kCFStreamStatusAtEnd || r == kCFStreamStatusClosed)
			return r;
		return w;
	}
	[self _move];
	if (_failed)
		return kCFStreamStatusError;
	if (_end && !_clear.length)
		return kCFStreamStatusAtEnd;
	CFStreamStatus w = CFWriteStreamGetStatus(out);
	return w == kCFStreamStatusAtEnd || w == kCFStreamStatusClosed ? kCFStreamStatusOpen : w;
}
- (CFStreamError)error
{
	if (_failed)
		return _why;
	if (CFWriteStreamGetStatus(out) == kCFStreamStatusError)
		return CFWriteStreamGetError(out);
	return CFReadStreamGetError(in);
}

- (BOOL)wantsCertificate { return _certificate; }
- (SecTrustRef)copyTrust:(NSString *)host
{
	void *chain = _ssl ? p_SSL_get_peer_cert_chain(_ssl) : NULL;
	if (!chain)
		return NULL;
	NSMutableArray *certificates = [NSMutableArray array];
	for (int i = 0; i < p_sk_num(chain); i++) {
		unsigned char *der = NULL;
		int n = p_i2d_X509(p_sk_value(chain, i), &der);
		if (n <= 0)
			return NULL;
		SecCertificateRef c = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)[NSData dataWithBytesNoCopy:der length:n freeWhenDone:YES]);
		if (c)
			[certificates addObject:CFBridgingRelease(c)];
	}
	SecPolicyRef policy = SecPolicyCreateSSL(true, (__bridge CFStringRef)host);
	SecTrustRef trust = NULL;
	SecTrustCreateWithCertificates((__bridge CFArrayRef)certificates, policy, &trust);
	CFRelease(policy);
	return trust;
}
- (BOOL)tlsVersion:(uint16_t *)version cipher:(uint16_t *)cipher
{
	if (_ssl) {
		const void *suite = p_SSL_get_current_cipher(_ssl);
		if (!suite)
			return NO;
		*version = (uint16_t)p_SSL_version(_ssl);
		*cipher = p_SSL_CIPHER_get_value(suite);
		return YES;
	}
	SSLContextRef context = (SSLContextRef)CFReadStreamCopyProperty(in, kCFStreamPropertySSLContext);
	if (!context)
		return NO;
	SSLProtocol protocol = 0;
	SSLCipherSuite suite = 0;
	BOOL there = !SSLGetNegotiatedProtocolVersion(context, &protocol) && !SSLGetNegotiatedCipher(context, &suite) && suite;
	CFRelease(context);
	*version = (uint16_t)(0x0301 + (protocol == kTLSProtocol11) + 2 * (protocol == kTLSProtocol12));
	*cipher = (uint16_t)suite;
	return there;
}
- (BOOL)speaksH2
{
	const unsigned char *p = NULL;
	unsigned int n = 0;
	if (_ssl)
		p_SSL_get0_alpn_selected(_ssl, &p, &n);
	return n == 2 && !memcmp(p, "h2", 2);
}

@end
