/*
 * pearOS: the proxy auto-configuration runtime on JavaScriptCore (Apple's release used JavaScriptGlue, which is gone).
 * Included by ProxySupport.c. BSD-2-Clause.
 */
#include <dlfcn.h>

struct _JSRunGuts {
	JSGlobalContextRef ctx;
};

static struct {
	JSGlobalContextRef (*GlobalContextCreate)(void *);
	void (*GlobalContextRelease)(JSGlobalContextRef);
	JSObjectRef (*ContextGetGlobalObject)(JSContextRef);
	JSStringRef (*StringCreateWithCFString)(CFStringRef);
	CFStringRef (*StringCopyCFString)(CFAllocatorRef, JSStringRef);
	void (*StringRelease)(JSStringRef);
	JSValueRef (*EvaluateScript)(JSContextRef, JSStringRef, JSObjectRef, JSStringRef, int, JSValueRef *);
	JSObjectRef (*ObjectMakeFunctionWithCallback)(JSContextRef, JSStringRef, JSObjectCallAsFunctionCallback);
	JSObjectRef (*ObjectMakeArray)(JSContextRef, size_t, const JSValueRef[], JSValueRef *);
	void (*ObjectSetProperty)(JSContextRef, JSObjectRef, JSStringRef, JSValueRef, unsigned, JSValueRef *);
	JSValueRef (*ObjectGetProperty)(JSContextRef, JSObjectRef, JSStringRef, JSValueRef *);
	JSValueRef (*ObjectCallAsFunction)(JSContextRef, JSObjectRef, JSObjectRef, size_t, const JSValueRef[], JSValueRef *);
	JSValueRef (*ValueMakeString)(JSContextRef, JSStringRef);
	JSValueRef (*ValueMakeNull)(JSContextRef);
	bool (*ValueIsString)(JSContextRef, JSValueRef);
	bool (*ValueIsObject)(JSContextRef, JSValueRef);
	JSStringRef (*ValueToStringCopy)(JSContextRef, JSValueRef, JSValueRef *);
} JSC;

static Boolean _loadJSC(void) {
	static dispatch_once_t once;
	static Boolean ok;
	dispatch_once(&once, ^{
		void *h = dlopen("/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/JavaScriptCore", RTLD_LAZY);
		if (!h) return;
		ok = TRUE;
#define S(n) if (!(*(void **)&JSC.n = dlsym(h, "JS" #n))) ok = FALSE
		S(GlobalContextCreate); S(GlobalContextRelease); S(ContextGetGlobalObject); S(StringCreateWithCFString); S(StringCopyCFString);
		S(StringRelease); S(EvaluateScript); S(ObjectMakeFunctionWithCallback); S(ObjectMakeArray); S(ObjectSetProperty);
		S(ObjectGetProperty); S(ObjectCallAsFunction); S(ValueMakeString); S(ValueMakeNull); S(ValueIsString); S(ValueIsObject); S(ValueToStringCopy);
#undef S
	});
	return ok;
}

static JSValueRef _jsString(JSContextRef ctx, CFStringRef s) {
	JSStringRef js = JSC.StringCreateWithCFString(s);
	JSValueRef v = JSC.ValueMakeString(ctx, js);
	JSC.StringRelease(js);
	return v;
}

static CFStringRef _cfString(JSContextRef ctx, JSValueRef v) {
	JSStringRef js = v ? JSC.ValueToStringCopy(ctx, v, NULL) : NULL;
	CFStringRef s = js ? JSC.StringCopyCFString(kCFAllocatorDefault, js) : NULL;
	if (js) JSC.StringRelease(js);
	return s;
}

static JSValueRef _jsStringArray(JSContextRef ctx, CFArrayRef list) {
	CFIndex i, n = list ? CFArrayGetCount(list) : 0, m = 0;
	JSValueRef values[64];
	for (i = 0; i < n && m < 64; i++) {
		CFTypeRef o = CFArrayGetValueAtIndex(list, i);
		if (CFGetTypeID(o) == CFStringGetTypeID()) values[m++] = _jsString(ctx, o);
	}
	return JSC.ObjectMakeArray(ctx, m, values, NULL);
}

static JSValueRef _JSDnsResolveFunction(JSContextRef ctx, JSObjectRef f, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc) {
	CFStringRef name = (argc == 1 && JSC.ValueIsString(ctx, argv[0])) ? _cfString(ctx, argv[0]) : NULL;
	CFArrayRef list = name ? _resolveDNSName(name) : NULL;
	JSValueRef result = list ? _jsStringArray(ctx, list) : JSC.ValueMakeNull(ctx);
	if (name) CFRelease(name);
	if (list) CFRelease(list);
	return result;
}

static JSValueRef _JSPrimaryIpv4AddressesFunction(JSContextRef ctx, JSObjectRef f, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc) {
	JSValueRef result = JSC.ValueMakeNull(ctx);
	SCDynamicStoreRef store = SCDynamicStoreCreate(kCFAllocatorDefault, CFSTR("JSEvaluator"), NULL, NULL);
	CFStringRef key = store ? SCDynamicStoreKeyCreateNetworkGlobalEntity(kCFAllocatorDefault, kSCDynamicStoreDomainState, kSCEntNetIPv4) : NULL;
	CFDictionaryRef global = key ? SCDynamicStoreCopyValue(store, key) : NULL;
	CFStringRef interface = global ? CFDictionaryGetValue(global, kSCDynamicStorePropNetPrimaryInterface) : NULL;
	if (key) CFRelease(key);
	if (interface) {
		key = SCDynamicStoreKeyCreateNetworkInterfaceEntity(kCFAllocatorDefault, kSCDynamicStoreDomainState, interface, kSCEntNetIPv4);
		CFDictionaryRef value = SCDynamicStoreCopyValue(store, key);
		CFArrayRef addresses = value ? CFDictionaryGetValue(value, kSCPropNetIPv4Addresses) : NULL;
		if (addresses) {
			/* PACSupport.js reads primary.length and primary.Addresses */
			result = _jsStringArray(ctx, addresses);
			JSStringRef js = JSC.StringCreateWithCFString(CFSTR("Addresses"));
			JSC.ObjectSetProperty(ctx, (JSObjectRef)result, js, result, 0, NULL);
			JSC.StringRelease(js);
		}
		if (value) CFRelease(value);
		CFRelease(key);
	}
	if (global) CFRelease(global);
	if (store) CFRelease(store);
	return result;
}

static void _jsSet(JSContextRef ctx, CFStringRef name, JSValueRef value) {
	JSStringRef js = JSC.StringCreateWithCFString(name);
	JSC.ObjectSetProperty(ctx, JSC.ContextGetGlobalObject(ctx), js, value, 0, NULL);
	JSC.StringRelease(js);
}

static void _jsFunction(JSContextRef ctx, CFStringRef name, JSObjectCallAsFunctionCallback fn) {
	JSStringRef js = JSC.StringCreateWithCFString(name);
	JSC.ObjectSetProperty(ctx, JSC.ContextGetGlobalObject(ctx), js, JSC.ObjectMakeFunctionWithCallback(ctx, js, fn), 0, NULL);
	JSC.StringRelease(js);
}

static JSRunRef _createJSRuntime(CFAllocatorRef alloc, CFStringRef js_support, CFStringRef js_pac) {
	if (!js_support || !js_pac || !_loadJSC()) return NULL;
	JSRunRef runtime = CFAllocatorAllocate(kCFAllocatorSystemDefault, sizeof(*runtime), 0);
	runtime->ctx = JSC.GlobalContextCreate(NULL);
	_jsFunction(runtime->ctx, CFSTR("__dnsResolve"), _JSDnsResolveFunction);
	_jsFunction(runtime->ctx, CFSTR("__primaryIPv4Addresses"), _JSPrimaryIpv4AddressesFunction);
	_jsSet(runtime->ctx, CFSTR("__platformName"), _jsString(runtime->ctx, CFSTR("MACH")));
	CFStringRef code = CFStringCreateWithFormat(alloc, NULL, CFSTR("%@\n%@\n"), js_support, js_pac);
	JSStringRef js = JSC.StringCreateWithCFString(code);
	JSValueRef exception = NULL;
	JSC.EvaluateScript(runtime->ctx, js, NULL, NULL, 1, &exception);
	JSC.StringRelease(js);
	CFRelease(code);
	if (exception) {
		_freeJSRuntime(runtime);
		return NULL;
	}
	return runtime;
}

static void _freeJSRuntime(JSRunRef runtime) {
	if (!runtime) return;
	JSC.GlobalContextRelease(runtime->ctx);
	CFAllocatorDeallocate(kCFAllocatorSystemDefault, runtime);
}

static CFStringRef _callPACFunction(CFAllocatorRef alloc, JSRunRef runtime, CFURLRef url, CFStringRef host) {
	if (!runtime) return NULL;
	JSContextRef ctx = runtime->ctx;
	JSStringRef name = JSC.StringCreateWithCFString(CFSTR("__Apple_FindProxyForURL"));
	JSValueRef func = JSC.ObjectGetProperty(ctx, JSC.ContextGetGlobalObject(ctx), name, NULL);
	JSC.StringRelease(name);
	if (!func || !JSC.ValueIsObject(ctx, func)) return NULL;
	CFURLRef absURL = CFURLCopyAbsoluteURL(url);
	JSValueRef args[2] = { _jsString(ctx, CFURLGetString(absURL)), host ? _jsString(ctx, host) : JSC.ValueMakeNull(ctx) };
	CFRelease(absURL);
	JSValueRef exception = NULL;
	JSValueRef result = JSC.ObjectCallAsFunction(ctx, (JSObjectRef)func, NULL, 2, args, &exception);
	return (result && !exception && JSC.ValueIsString(ctx, result)) ? _cfString(ctx, result) : NULL;
}
