/* pearOS: the private Secure Transport calls CFSocketStream makes, all exported by Security.framework */
#ifndef _SECURETRANSPORTPRIV_H_
#define _SECURETRANSPORTPRIV_H_
#include <Security/SecureTransport.h>
OSStatus SSLSetAllowsAnyRoot(SSLContextRef ctx, Boolean anyRoot);
OSStatus SSLSetAllowsExpiredCerts(SSLContextRef ctx, Boolean allowsExpired);
OSStatus SSLSetAllowsExpiredRoots(SSLContextRef ctx, Boolean allowsExpired);
OSStatus SSLSetProtocolVersion(SSLContextRef ctx, SSLProtocol version);
OSStatus SSLSetProtocolVersionEnabled(SSLContextRef ctx, SSLProtocol protocol, Boolean enable);
OSStatus SSLSetEnableCertVerify(SSLContextRef ctx, Boolean enableVerify);
OSStatus SSLSetCertificate(SSLContextRef ctx, CFArrayRef certRefs);
OSStatus SSLGetPeerCertificates(SSLContextRef ctx, CFArrayRef *certs);
OSStatus SSLGetCertificate(SSLContextRef ctx, CFArrayRef *certRefs);
#endif
