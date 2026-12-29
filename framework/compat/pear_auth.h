/*
 * pearOS: base64 for Basic/Digest (our code, BSD-2-Clause), and the NTLM and Negotiate generators, which are NOT built yet (they need the CDSA
 * digests and Kerberos): they answer with an error, so those schemes are reported as not usable.
 */
#ifndef _PEAR_AUTH_H_
#define _PEAR_AUTH_H_
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>

static const char _pear64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static inline unsigned char *cuEnc64(const unsigned char *in, unsigned long len, unsigned *outLen) {
	unsigned char *out = malloc(len / 3 * 4 + 6), *p = out;
	for (unsigned long i = 0; i < len; i += 3) {
		unsigned v = in[i] << 16 | (i + 1 < len ? in[i + 1] << 8 : 0) | (i + 2 < len ? in[i + 2] : 0);
		*p++ = _pear64[v >> 18]; *p++ = _pear64[(v >> 12) & 63];
		*p++ = i + 1 < len ? _pear64[(v >> 6) & 63] : '='; *p++ = i + 2 < len ? _pear64[v & 63] : '=';
	}
	*p = 0;
	*outLen = (unsigned)(p - out);
	return out;
}
static inline unsigned char *cuDec64(const unsigned char *in, unsigned long len, unsigned *outLen) {
	unsigned char *out = malloc(len / 4 * 3 + 4);
	unsigned v = 0, bits = 0, n = 0;
	for (unsigned long i = 0; i < len && in[i] != '='; i++) {
		const char *c = in[i] ? strchr(_pear64, in[i]) : NULL;
		if (!c) continue;
		v = v << 6 | (unsigned)(c - _pear64);
		if ((bits += 6) >= 8) out[n++] = v >> (bits -= 8);
	}
	*outLen = n;
	return out;
}

static inline OSStatus NtlmGeneratePasswordHashes(CFAllocatorRef alloc, CFStringRef password, CFDataRef *ntlmHash, CFDataRef *lmHash) { *ntlmHash = *lmHash = NULL; return -4; }
static inline int GetSvcTicketForHost(const char *host, const char *service, unsigned *len, unsigned char **ticket) { *len = 0; *ticket = NULL; return -1; }
typedef struct NtlmGenerator *NtlmGeneratorRef;
enum { NW_Any = 7 };
#define _PEAR_NO_NTLM (-4)	/* unimpErr */
static inline OSStatus NtlmGeneratorCreate(uint32_t which, NtlmGeneratorRef *gen) { *gen = NULL; return _PEAR_NO_NTLM; }
static inline void NtlmGeneratorRelease(NtlmGeneratorRef gen) {}
static inline OSStatus NtlmCreateClientRequest(NtlmGeneratorRef gen, CFDataRef *out) { *out = NULL; return _PEAR_NO_NTLM; }
static inline OSStatus NtlmCreateClientResponse(NtlmGeneratorRef gen, CFDataRef challenge, CFStringRef domain, CFStringRef user, CFStringRef password, CFDataRef *out) { *out = NULL; return _PEAR_NO_NTLM; }
static inline OSStatus _NtlmCreateClientResponse(NtlmGeneratorRef gen, CFDataRef challenge, CFStringRef domain, CFStringRef user, CFDataRef ntlmHash, CFDataRef lmHash, CFDataRef *out) { *out = NULL; return _PEAR_NO_NTLM; }
static inline int spnegoTokenInitFromPrincipal(const char *host, const char *service, char **blob, unsigned *len) { *blob = NULL; *len = 0; return -1; }
#endif
