/* The texts of CFNetwork's and NSURL's errors, as macOS 26.7.2 gives them in English.  BSD-2-Clause. */
#include <CoreFoundation/CoreFoundation.h>

#define S(t) CFStringCreateWithCString(NULL, t, kCFStringEncodingUTF8)
static const struct { long code; const char *text, *named; } errors[] = {
	{ -3007, "Download decoding failed", NULL },
	{ -3006, "Download decoding failed", NULL },
	{ -3005, "Cannot move file", NULL },
	{ -3004, "Cannot remove file", NULL },
	{ -3003, "Cannot write file", NULL },
	{ -3002, "Failure occurred while closing file", NULL },
	{ -3001, "Cannot open file", NULL },
	{ -3000, "Cannot create file", NULL },
	{ -2000, "can\xe2\x80\x99t load from network", NULL },
	{ -1206, "The server requires a client certificate.", "The server \xe2\x80\x9c%@\xe2\x80\x9d requires a client certificate." },
	{ -1205, "The server did not accept the certificate.", "The server \xe2\x80\x9c%@\xe2\x80\x9d did not accept the certificate." },
	{ -1204, "The certificate for this server is not yet valid.", "The certificate for this server is not yet valid. You might be connecting to a server that is pretending to be \xe2\x80\x9c%@\xe2\x80\x9d which could put your confidential information at risk." },
	{ -1203, "The certificate for this server was signed by an unknown certifying authority.", "The certificate for this server was signed by an unknown certifying authority. You might be connecting to a server that is pretending to be \xe2\x80\x9c%@\xe2\x80\x9d which could put your confidential information at risk." },
	{ -1202, "The certificate for this server is invalid.", "The certificate for this server is invalid. You might be connecting to a server that is pretending to be \xe2\x80\x9c%@\xe2\x80\x9d which could put your confidential information at risk." },
	{ -1201, "The certificate for this server has expired.", "The certificate for this server has expired. You might be connecting to a server that is pretending to be \xe2\x80\x9c%@\xe2\x80\x9d which could put your confidential information at risk." },
	{ -1200, "A TLS error caused the secure connection to fail.", NULL },
	{ -1104, "file is outside of the safe area", NULL },
	{ -1103, "resource exceeds maximum size", NULL },
	{ -1102, "You do not have permission to access the requested resource.", NULL },
	{ -1101, "file is directory", NULL },
	{ -1100, "The requested URL was not found on this server.", NULL },
	{ -1022, "The resource could not be loaded because the App Transport Security policy requires the use of a secure connection.", NULL },
	{ -1021, "request body stream exhausted", NULL },
	{ -1020, "A data connection is not currently allowed.", NULL },
	{ -1019, "A data connection cannot be established since a call is currently active.", NULL },
	{ -1018, "International roaming is currently off.", NULL },
	{ -1017, "cannot parse response", NULL },
	{ -1016, "cannot decode content data", NULL },
	{ -1015, "cannot decode raw data", NULL },
	{ -1014, "zero byte resource", NULL },
	{ -1011, "There was a bad response from the server.", NULL },
	{ -1010, "redirected to nowhere", NULL },
	{ -1009, "The Internet connection appears to be offline.", NULL },
	{ -1008, "resource unavailable", NULL },
	{ -1007, "too many HTTP redirects", NULL },
	{ -1006, "DNS lookup error", NULL },
	{ -1005, "The network connection was lost.", NULL },
	{ -1004, "Could not connect to the server.", NULL },
	{ -1003, "A server with the specified hostname could not be found.", NULL },
	{ -1002, "unsupported URL", NULL },
	{ -1001, "The request timed out.", NULL },
	{ -1000, "bad URL", NULL },
	{ -999, "cancelled", NULL },
	{ -997, "Lost connection to background transfer service", NULL },
	{ -996, "Could not communicate with background transfer service", NULL },
	{ -998, "unknown error", NULL },
	{ 306, "There was a problem communicating with the web proxy server (HTTP).", NULL },
	{ 310, "There was a problem communicating with the secure web proxy server (HTTPS).", NULL },
	{ 311, "There was a problem establishing a secure tunnel through the web proxy server.", NULL },
};

/* the strings are made once and kept: callers of the Get functions do not release them */
static CFStringRef kept(const char *text)
{
	static CFMutableDictionaryRef made;
	if (!made)
		made = CFDictionaryCreateMutable(NULL, 0, NULL, &kCFTypeDictionaryValueCallBacks);
	CFStringRef s = CFDictionaryGetValue(made, text);
	if (!s) {
		s = S(text);
		CFDictionarySetValue(made, text, s);
		CFRelease(s);
	}
	return s;
}

static long row(long code)
{
	for (unsigned long i = 0; i < sizeof(errors) / sizeof(errors[0]); i++)
		if (errors[i].code == code)
			return (long)i;
	return -1;
}

CFStringRef _CFNetworkErrorCopyLocalizedDescriptionWithHostname(long code, CFStringRef host)
{
	long i = row(code);
	if (i < 0)
		return code == -1 ? S("unknown error") : NULL;
	if (!host || !errors[i].named)
		return S(errors[i].text);
	CFStringRef format = S(errors[i].named);
	CFStringRef s = CFStringCreateWithFormat(NULL, NULL, format, host);
	CFRelease(format);
	return s;
}

CFStringRef _CFNetworkErrorGetLocalizedFailureReason(long code)
{
	return NULL;
}

CFStringRef _CFNetworkErrorGetLocalizedRecoverySuggestion(long code)
{
	if (code <= -1201 && code >= -1204)
		return kept("Would you like to connect to the server anyway?");
	if (code == 306 || code == 310 || code == 311)
		return kept("Please check your proxy settings. For help with this problem, contact your system administrator.");
	return NULL;
}
