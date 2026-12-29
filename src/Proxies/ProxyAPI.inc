/*
 * pearOS: the public proxy functions, which Apple's release does not have.  The behaviour (which proxies apply to which URL, the exception list, how a
 * PAC answer is read, the errors) was observed on macOS 26.7.2; framework/test compares the two.  Included by ProxySupport.c.  BSD-2-Clause.
 */
#include <pthread.h>

static Boolean _is(CFStringRef a, CFStringRef b) {
	return a && CFStringCompare(a, b, kCFCompareCaseInsensitive) == kCFCompareEqualTo;
}

static CFStringRef _settingString(CFDictionaryRef settings, CFStringRef key) {
	CFTypeRef v = CFDictionaryGetValue(settings, key);
	return (v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringGetLength(v)) ? v : NULL;
}

static void _addProxy(CFMutableArrayRef list, CFStringRef type, CFStringRef host, SInt32 port) {
	CFMutableDictionaryRef d = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(d, kCFProxyTypeKey, type);
	if (host) {
		CFNumberRef n = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &port);
		CFDictionarySetValue(d, kCFProxyHostNameKey, host);
		CFDictionarySetValue(d, kCFProxyPortNumberKey, n);
		CFRelease(n);
	}
	CFArrayAppendValue(list, d);
	CFRelease(d);
}

static void _addConfigured(CFMutableArrayRef list, CFDictionaryRef settings, CFStringRef type, CFStringRef enableKey, CFStringRef hostKey, CFStringRef portKey, SInt32 port) {
	CFStringRef host = _settingString(settings, hostKey);
	CFTypeRef number = portKey ? CFDictionaryGetValue(settings, portKey) : NULL;
	if (!host || !_proxyEnabled(CFDictionaryGetValue(settings, enableKey))) return;
	if (number && CFGetTypeID(number) == CFNumberGetTypeID()) CFNumberGetValue(number, kCFNumberSInt32Type, &port);
	_addProxy(list, type, host, port);
}

static void _addStaticProxies(CFMutableArrayRef list, CFDictionaryRef settings, CFStringRef scheme) {
	if (_is(scheme, CFSTR("http")))
		_addConfigured(list, settings, kCFProxyTypeHTTP, kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy, kCFNetworkProxiesHTTPPort, 80);
	else if (_is(scheme, CFSTR("https")))
		_addConfigured(list, settings, kCFProxyTypeHTTPS, kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesHTTPSProxy, kCFNetworkProxiesHTTPSPort, 80);
	else if (_is(scheme, CFSTR("ftp"))) {
		/* macOS offers the FTP proxy both ways and does not read FTPPort */
		_addConfigured(list, settings, kCFProxyTypeHTTP, kCFNetworkProxiesFTPEnable, kCFNetworkProxiesFTPProxy, NULL, 80);
		_addConfigured(list, settings, kCFProxyTypeFTP, kCFNetworkProxiesFTPEnable, kCFNetworkProxiesFTPProxy, NULL, 21);
	}
	else if (!_is(scheme, CFSTR("rtsp")))
		return;
	_addConfigured(list, settings, kCFProxyTypeSOCKS, kCFNetworkProxiesSOCKSEnable, kCFNetworkProxiesSOCKSProxy, kCFNetworkProxiesSOCKSPort, 1080);
}

static Boolean _cString(CFStringRef s, char *buffer, size_t size) {
	return s && CFStringGetCString(s, buffer, size, kCFStringEncodingUTF8);
}

/* An IPv4 network written "a.b.c.d/n", where the trailing numbers may be left out ("10/8", "169.254/16") */
static Boolean _inNetwork(const char *host, const char *pattern) {
	struct in_addr ip;
	char net[64], full[80], *slash;
	int dots = 0, bits, i;
	if (inet_pton(AF_INET, host, &ip) != 1 || strlen(pattern) >= sizeof(net)) return FALSE;
	strcpy(net, pattern);
	if (!(slash = strchr(net, '/'))) return FALSE;
	*slash = 0;
	bits = atoi(slash + 1);
	for (i = 0; net[i]; i++) if (net[i] == '.') dots++;
	strcpy(full, net);
	for (; dots < 3; dots++) strcat(full, ".0");
	struct in_addr base;
	if (bits < 0 || bits > 32 || inet_pton(AF_INET, full, &base) != 1) return FALSE;
	uint32_t mask = bits ? 0xffffffffu << (32 - bits) : 0;
	return (ntohl(ip.s_addr) & mask) == (ntohl(base.s_addr) & mask);
}

static Boolean _bypassed(CFDictionaryRef settings, CFStringRef host) {
	char h[1024], p[1024];
	CFTypeRef simple = CFDictionaryGetValue(settings, kCFNetworkProxiesExcludeSimpleHostnames);
	CFArrayRef list = CFDictionaryGetValue(settings, kCFNetworkProxiesExceptionsList);
	/* dictionaries with neither key bypass nothing; with one of them, the loopback names are always left out */
	if ((!simple && !list) || !_cString(host, h, sizeof(h))) return FALSE;
	if (!strcasecmp(h, "localhost") || !strcmp(h, "127.0.0.1") || !strcmp(h, "::1")) return TRUE;
	if (simple && _proxyEnabled(simple) && !strchr(h, '.')) return TRUE;
	if (!list || CFGetTypeID(list) != CFArrayGetTypeID()) return FALSE;
	CFIndex i, n = CFArrayGetCount(list);
	for (i = 0; i < n; i++) {
		CFTypeRef entry = CFArrayGetValueAtIndex(list, i);
		if (CFGetTypeID(entry) != CFStringGetTypeID() || !_cString(entry, p, sizeof(p)) || !p[0]) continue;
		size_t length = strlen(p), hl = strlen(h);
		if (p[length - 1] == '.') p[--length] = 0;
		const char *suffix = p[0] == '.' ? p : (p[0] == '*' && p[1] == '.') ? p + 1 : NULL;
		if (suffix) {
			size_t sl = strlen(suffix);
			if (hl > sl && !strcasecmp(h + hl - sl, suffix)) return TRUE;
		}
		else if (!strcasecmp(h, p) || _inNetwork(h, p))
			return TRUE;
	}
	return FALSE;
}

/* extern */ CFDictionaryRef CFNetworkCopySystemProxySettings(void) {
	CFDictionaryRef settings = SCDynamicStoreCopyProxies(NULL);
	if (!settings)
		settings = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	return settings;
}

/* extern */ CFArrayRef CFNetworkCopyProxiesForURL(CFURLRef url, CFDictionaryRef settings) {
	CFMutableArrayRef list = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
	CFURLRef absolute = url ? CFURLCopyAbsoluteURL(url) : NULL;
	CFStringRef scheme = absolute ? CFURLCopyScheme(absolute) : NULL;
	CFStringRef host = absolute ? CFURLCopyHostName(absolute) : NULL;
	Boolean known = _is(scheme, CFSTR("http")) || _is(scheme, CFSTR("https")) || _is(scheme, CFSTR("ftp")) || _is(scheme, CFSTR("rtsp"));

	if (settings && known && host) {
		CFStringRef script = _settingString(settings, kCFNetworkProxiesProxyAutoConfigJavaScript);
		CFStringRef pac = _settingString(settings, kCFNetworkProxiesProxyAutoConfigURLString);
		CFURLRef pacURL = NULL;
		if ((script || pac) && !_proxyEnabled(CFDictionaryGetValue(settings, kCFNetworkProxiesProxyAutoConfigEnable)))
			script = pac = NULL;
		if (!script && pac)
			pacURL = CFURLCreateWithString(kCFAllocatorDefault, pac, NULL);
		if (script || pacURL) {
			const void *keys[2] = { kCFProxyTypeKey, script ? kCFProxyAutoConfigurationJavaScriptKey : kCFProxyAutoConfigurationURLKey };
			const void *values[2] = { script ? kCFProxyTypeAutoConfigurationJavaScript : kCFProxyTypeAutoConfigurationURL, script ? (const void *)script : (const void *)pacURL };
			CFDictionaryRef d = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
			CFArrayAppendValue(list, d);
			CFRelease(d);
			_addStaticProxies(list, settings, scheme);
			if (CFArrayGetCount(list) == 1)
				_addProxy(list, kCFProxyTypeNone, NULL, 0);
		}
		else if (!_bypassed(settings, host))
			_addStaticProxies(list, settings, scheme);
		if (pacURL) CFRelease(pacURL);
	}
	if (!CFArrayGetCount(list))
		_addProxy(list, kCFProxyTypeNone, NULL, 0);

	if (host) CFRelease(host);
	if (scheme) CFRelease(scheme);
	if (absolute) CFRelease(absolute);
	return list;
}

/* "PROXY host:port; SOCKS host:port; DIRECT" */
static CFArrayRef _proxiesFromAnswer(CFStringRef answer, CFStringRef scheme) {
	CFMutableArrayRef list = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
	CFArrayRef entries = CFStringCreateArrayBySeparatingStrings(kCFAllocatorDefault, answer, CFSTR(";"));
	CFCharacterSetRef space = CFCharacterSetGetPredefined(kCFCharacterSetWhitespaceAndNewline);
	CFIndex i, n = CFArrayGetCount(entries);
	for (i = 0; i < n; i++) {
		CFMutableStringRef entry = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, CFArrayGetValueAtIndex(entries, i));
		CFStringTrimWhitespace(entry);
		CFArrayRef words = CFStringCreateArrayBySeparatingStrings(kCFAllocatorDefault, entry, CFSTR(" "));
		CFStringRef keyword = CFArrayGetValueAtIndex(words, 0);
		Boolean proxy = _is(keyword, CFSTR("PROXY")), socks = _is(keyword, CFSTR("SOCKS"));

		if (_is(keyword, CFSTR("DIRECT")))
			_addProxy(list, kCFProxyTypeNone, NULL, 0);
		else if ((proxy || socks) && CFArrayGetCount(words) > 1) {
			CFStringRef where = CFArrayGetValueAtIndex(words, 1);
			CFRange colon = CFStringFind(where, CFSTR(":"), 0);
			CFStringRef host = colon.location == kCFNotFound ? CFRetain(where) : CFStringCreateWithSubstring(kCFAllocatorDefault, where, CFRangeMake(0, colon.location));
			SInt32 port = socks ? 1080 : 80;
			if (colon.location != kCFNotFound) {
				CFStringRef digits = CFStringCreateWithSubstring(kCFAllocatorDefault, where, CFRangeMake(colon.location + 1, CFStringGetLength(where) - colon.location - 1));
				port = CFStringGetIntValue(digits);
				CFRelease(digits);
			}
			if (CFStringGetLength(host) && !CFCharacterSetIsCharacterMember(space, CFStringGetCharacterAtIndex(host, 0))) {
				if (socks) {
					_addProxy(list, kCFProxyTypeSOCKS, host, port);
					CFMutableDictionaryRef d = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, CFArrayGetValueAtIndex(list, CFArrayGetCount(list) - 1));
					CFDictionarySetValue(d, kCFStreamPropertySOCKSVersion, kCFStreamSocketSOCKSVersion5);
					CFArraySetValueAtIndex(list, CFArrayGetCount(list) - 1, d);
					CFRelease(d);
				}
				else if (_is(scheme, CFSTR("http")) || _is(scheme, CFSTR("ws")))
					_addProxy(list, kCFProxyTypeHTTP, host, port);
				else if (_is(scheme, CFSTR("https")) || _is(scheme, CFSTR("wss")))
					_addProxy(list, kCFProxyTypeHTTPS, host, port);
				else if (_is(scheme, CFSTR("ftp"))) {
					_addProxy(list, kCFProxyTypeHTTP, host, port);
					_addProxy(list, kCFProxyTypeFTP, host, port);
				}
			}
			CFRelease(host);
		}
		CFRelease(words);
		CFRelease(entry);
	}
	CFRelease(entries);
	return list;
}

static CFErrorRef _proxyError(CFStringRef domain, CFIndex code) {
	return CFErrorCreate(kCFAllocatorDefault, domain, code, NULL);
}

/* FindProxyForURL sees the URL without user, password, path, query and fragment */
static CFArrayRef _evaluateScript(CFStringRef script, CFURLRef target, CFErrorRef *error) {
	CFArrayRef result = NULL;
	CFURLRef absolute = CFURLCopyAbsoluteURL(target);
	CFStringRef scheme = CFURLCopyScheme(absolute), host = CFURLCopyHostName(absolute);
	SInt32 port = CFURLGetPortNumber(absolute);
	Boolean six = host && CFStringFind(host, CFSTR(":"), 0).location != kCFNotFound;
	CFStringRef number = port < 0 ? CFSTR("") : CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR(":%d"), (int)port);
	CFStringRef text = CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("%@://%s%@%s%@/"), scheme ? scheme : CFSTR(""), six ? "[" : "", host ? host : CFSTR(""), six ? "]" : "", number);
	CFURLRef stripped = CFURLCreateWithString(kCFAllocatorDefault, text, NULL);
	JSRunRef runtime = _createJSRuntime(kCFAllocatorDefault, _loadJSSupportFile(), script);
	CFStringRef answer = (runtime && stripped) ? _callPACFunction(kCFAllocatorDefault, runtime, stripped, host) : NULL;

	if (answer)
		result = _proxiesFromAnswer(answer, scheme);
	else if (error)
		*error = _proxyError(kCFErrorDomainCFNetwork, kCFErrorPACFileError);

	if (answer) CFRelease(answer);
	if (runtime) _freeJSRuntime(runtime);
	if (stripped) CFRelease(stripped);
	CFRelease(text);
	CFRelease(number);
	if (host) CFRelease(host);
	if (scheme) CFRelease(scheme);
	CFRelease(absolute);
	return result;
}

/* extern */ CFArrayRef CFNetworkCopyProxiesForAutoConfigurationScript(CFStringRef script, CFURLRef target, CFErrorRef *error) {
	if (error) *error = NULL;
	return _evaluateScript(script, target, error);
}

/* The run loop source of the two Execute functions: the work runs on a queue, the answer is delivered on the source's run loop */
typedef struct {
	pthread_mutex_t lock;
	CFIndex refs;
	CFRunLoopSourceRef source;	/* not retained; NULL once the source is gone */
	CFMutableArrayRef loops;
	Boolean done, delivered;
	CFArrayRef proxies;
	CFErrorRef error;
	CFProxyAutoConfigurationResultCallback callback;
	CFStreamClientContext client;
} _PACRequest;

static const void *_PACRequestRetain(const void *info) {
	_PACRequest *r = (_PACRequest *)info;
	pthread_mutex_lock(&r->lock);
	r->refs++;
	pthread_mutex_unlock(&r->lock);
	return info;
}

static void _PACRequestRelease(const void *info) {
	_PACRequest *r = (_PACRequest *)info;
	pthread_mutex_lock(&r->lock);
	CFIndex left = --r->refs;
	pthread_mutex_unlock(&r->lock);
	if (left) return;
	if (r->client.release && r->client.info) r->client.release(r->client.info);
	if (r->proxies) CFRelease(r->proxies);
	if (r->error) CFRelease(r->error);
	CFRelease(r->loops);
	pthread_mutex_destroy(&r->lock);
	free(r);
}

static void _PACSignal_NoLock(_PACRequest *r) {
	CFIndex i, n = CFArrayGetCount(r->loops);
	if (!r->source) return;
	CFRunLoopSourceSignal(r->source);
	for (i = 0; i < n; i++)
		CFRunLoopWakeUp((CFRunLoopRef)CFArrayGetValueAtIndex(r->loops, i));
}

static void _PACSchedule(void *info, CFRunLoopRef loop, CFStringRef mode) {
	_PACRequest *r = info;
	pthread_mutex_lock(&r->lock);
	CFArrayAppendValue(r->loops, loop);
	if (r->done && !r->delivered) _PACSignal_NoLock(r);
	pthread_mutex_unlock(&r->lock);
}

static void _PACCancel(void *info, CFRunLoopRef loop, CFStringRef mode) {
	_PACRequest *r = info;
	pthread_mutex_lock(&r->lock);
	CFIndex i = CFArrayGetFirstIndexOfValue(r->loops, CFRangeMake(0, CFArrayGetCount(r->loops)), loop);
	if (i != kCFNotFound) CFArrayRemoveValueAtIndex(r->loops, i);
	pthread_mutex_unlock(&r->lock);
}

static void _PACPerform(void *info) {
	_PACRequest *r = info;
	pthread_mutex_lock(&r->lock);
	Boolean deliver = r->done && !r->delivered;
	if (deliver) r->delivered = TRUE;
	pthread_mutex_unlock(&r->lock);
	if (deliver)
		r->callback(r->client.info, r->proxies, r->error);
}

static _PACRequest *_PACRequestCreate(CFProxyAutoConfigurationResultCallback callback, CFStreamClientContext *client, CFRunLoopSourceRef *source) {
	_PACRequest *r = calloc(1, sizeof(*r));
	pthread_mutex_init(&r->lock, NULL);
	r->refs = 1;	/* the worker's */
	r->loops = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
	r->callback = callback;
	r->client = *client;
	if (r->client.retain && r->client.info) r->client.info = r->client.retain(r->client.info);
	CFRunLoopSourceContext context = { 0, r, _PACRequestRetain, _PACRequestRelease, NULL, NULL, NULL, _PACSchedule, _PACCancel, _PACPerform };
	*source = r->source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context);
	return r;
}

static void _PACFinish(_PACRequest *r, CFArrayRef proxies, CFErrorRef error) {
	pthread_mutex_lock(&r->lock);
	r->proxies = proxies;
	r->error = error;
	r->done = TRUE;
	_PACSignal_NoLock(r);
	pthread_mutex_unlock(&r->lock);
}

/* extern */ CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationScript(CFStringRef script, CFURLRef target, CFProxyAutoConfigurationResultCallback cb, CFStreamClientContext *client) {
	CFRunLoopSourceRef source;
	_PACRequest *r = _PACRequestCreate(cb, client, &source);
	CFRetain(script);
	CFRetain(target);
	CFRetain(source);	/* kept until the work is done */
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		CFErrorRef error = NULL;
		CFArrayRef proxies = _evaluateScript(script, target, &error);
		_PACFinish(r, proxies, error);
		CFRelease(script);
		CFRelease(target);
		CFRelease(source);
		_PACRequestRelease(r);
	});
	return source;
}

/* http and https only, redirects followed; the errors are the ones macOS gives */
static CFStringRef _fetchScript(CFURLRef pac, CFErrorRef *error) {
	CFURLRef url = CFURLCopyAbsoluteURL(pac);
	CFStringRef script = NULL;
	CFHTTPMessageRef response = NULL;
	int hop;
	for (hop = 0; url && hop < 8; hop++) {
		CFStringRef scheme = CFURLCopyScheme(url), host = CFURLCopyHostName(url);
		Boolean web = _is(scheme, CFSTR("http")) || _is(scheme, CFSTR("https"));
		char name[1024];
		if (scheme) CFRelease(scheme);
		if (!web) {
			*error = _proxyError(kCFErrorDomainCFNetwork, -1002);	/* unsupported URL */
			if (host) CFRelease(host);
			break;
		}
		struct addrinfo *addresses = NULL;
		Boolean found = _cString(host, name, sizeof(name)) && !getaddrinfo(name, NULL, NULL, &addresses);
		if (addresses) freeaddrinfo(addresses);
		if (host) CFRelease(host);
		if (!found) {
			*error = _proxyError(CFSTR("NSURLErrorDomain"), -1003);	/* cannot find host */
			break;
		}
		if (!(response = _PACGet(kCFAllocatorDefault, url))) {
			*error = _proxyError(CFSTR("NSURLErrorDomain"), -1004);	/* cannot connect */
			break;
		}
		UInt32 code = CFHTTPMessageGetResponseStatusCode(response);
		CFStringRef where = (code >= 301 && code <= 308) ? CFHTTPMessageCopyHeaderFieldValue(response, CFSTR("Location")) : NULL;
		if (!where) {
			CFDataRef body = code == 200 ? CFHTTPMessageCopyBody(response) : NULL;
			if (body) {
				script = CFStringCreateFromExternalRepresentation(kCFAllocatorDefault, body, kCFStringEncodingUTF8);
				if (!script) script = CFStringCreateFromExternalRepresentation(kCFAllocatorDefault, body, kCFStringEncodingISOLatin1);
				CFRelease(body);
			}
			CFRelease(response);
			if (!script) *error = _proxyError(kCFErrorDomainCFNetwork, kCFErrorPACFileError);
			break;
		}
		CFURLRef next = CFURLCreateWithString(kCFAllocatorDefault, where, url);
		CFRelease(where);
		CFRelease(response);
		CFRelease(url);
		url = next;
	}
	if (!script && !*error) *error = _proxyError(kCFErrorDomainCFNetwork, kCFErrorPACFileError);
	if (url) CFRelease(url);
	return script;
}

/* extern */ CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationURL(CFURLRef pac, CFURLRef target, CFProxyAutoConfigurationResultCallback cb, CFStreamClientContext *client) {
	CFRunLoopSourceRef source;
	_PACRequest *r = _PACRequestCreate(cb, client, &source);
	CFRetain(pac);
	CFRetain(target);
	CFRetain(source);
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		CFErrorRef error = NULL;
		CFStringRef script = _fetchScript(pac, &error);
		CFArrayRef proxies = script ? _evaluateScript(script, target, &error) : NULL;
		_PACFinish(r, proxies, error);
		if (script) CFRelease(script);
		CFRelease(pac);
		CFRelease(target);
		CFRelease(source);
		_PACRequestRelease(r);
	});
	return source;
}
