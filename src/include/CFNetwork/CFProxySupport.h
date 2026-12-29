/*
 * pearOS: declarations of the public proxy functions (same names and signatures as the macOS SDK; written for this project). BSD-2-Clause.
 */
#ifndef __CFPROXYSUPPORT__
#define __CFPROXYSUPPORT__

#include <CoreFoundation/CoreFoundation.h>

CF_EXTERN_C_BEGIN

typedef void (*CFProxyAutoConfigurationResultCallback)(void *client, CFArrayRef proxyList, CFErrorRef error);

extern const CFStringRef kCFErrorDomainCFNetwork;
enum { kCFErrorPACFileError = 308, kCFErrorPACFileAuth = 309 };

extern const CFStringRef kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy, kCFNetworkProxiesHTTPPort, kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesHTTPSProxy,
	kCFNetworkProxiesHTTPSPort, kCFNetworkProxiesFTPEnable, kCFNetworkProxiesFTPProxy, kCFNetworkProxiesSOCKSEnable, kCFNetworkProxiesSOCKSProxy, kCFNetworkProxiesSOCKSPort,
	kCFNetworkProxiesExceptionsList, kCFNetworkProxiesExcludeSimpleHostnames, kCFNetworkProxiesProxyAutoConfigEnable, kCFNetworkProxiesProxyAutoConfigURLString,
	kCFNetworkProxiesProxyAutoConfigJavaScript;
extern const CFStringRef kCFProxyTypeKey, kCFProxyHostNameKey, kCFProxyPortNumberKey, kCFProxyUsernameKey, kCFProxyPasswordKey,
	kCFProxyAutoConfigurationURLKey, kCFProxyAutoConfigurationJavaScriptKey, kCFProxyAutoConfigurationHTTPResponseKey,
	kCFProxyTypeNone, kCFProxyTypeHTTP, kCFProxyTypeHTTPS, kCFProxyTypeSOCKS, kCFProxyTypeFTP,
	kCFProxyTypeAutoConfigurationURL, kCFProxyTypeAutoConfigurationJavaScript;

CFDictionaryRef CFNetworkCopySystemProxySettings(void);
CFArrayRef CFNetworkCopyProxiesForURL(CFURLRef url, CFDictionaryRef proxySettings);
CFArrayRef CFNetworkCopyProxiesForAutoConfigurationScript(CFStringRef script, CFURLRef targetURL, CFErrorRef *error);
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationScript(CFStringRef script, CFURLRef targetURL, CFProxyAutoConfigurationResultCallback cb, CFStreamClientContext *context);
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationURL(CFURLRef pacURL, CFURLRef targetURL, CFProxyAutoConfigurationResultCallback cb, CFStreamClientContext *context);

CF_EXTERN_C_END

#endif
