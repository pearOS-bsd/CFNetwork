/*
 * One connection to a server: a CFStream socket pair, and over it, where libssl is there, TLS 1.2 and 1.3.  SecureTransport, which the streams have, ends at
 * TLS 1.2; macOS loads URLs with a TLS stack of its own (BoringSSL).  Here that is LibreSSL's /usr/lib/libssl.48.dylib, a library of macOS.  BSD-2-Clause.
 */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>

/* NO when libssl is not there: then TLS is the streams' own */
extern BOOL CFNTLSAvailable(void);

@interface CFNLink : NSObject {
@public
	CFReadStreamRef in;
	CFWriteStreamRef out;
	CFAbsoluteTime since;	/* kept open since */
}
/* takes the two streams over: closes and releases them in the end */
- (instancetype)initWithRead:(CFReadStreamRef)in write:(CFWriteStreamRef)out;
/* TLS over the streams, to the server of that name; h2: HTTP/2 is offered too.  The certificate is not checked here. */
- (BOOL)startTLS:(NSString *)host h2:(BOOL)h2 lowest:(int)lowest highest:(int)highest;
- (BOOL)usesTLS;
/* the streams are open, TLS has had its handshake, and bytes can be written */
- (BOOL)canWrite;
- (CFIndex)write:(const uint8_t *)bytes length:(CFIndex)length;
- (BOOL)hasBytes;
- (CFIndex)read:(uint8_t *)buffer length:(CFIndex)length;
- (CFStreamStatus)status;
- (CFStreamError)error;
/* TLS of this class: the server asked for a client certificate (the handshake is given up), what it showed, and whether h2 was agreed */
- (BOOL)wantsCertificate;
- (SecTrustRef)copyTrust:(NSString *)host CF_RETURNS_RETAINED;
- (BOOL)speaksH2;
@end

@interface CFNLink (CFNMetrics)
/* the version and cipher suite agreed, by this class or by the streams; NO without TLS */
- (BOOL)tlsVersion:(uint16_t *)version cipher:(uint16_t *)cipher;
@end
