/* pearOS: the part of JavaScriptCore's public C API the proxy auto-configuration uses, resolved at run time (no link-time dependency) */
#ifndef _PEAR_JSC_H_
#define _PEAR_JSC_H_
#include <CoreFoundation/CoreFoundation.h>
typedef struct _JSRunGuts JSRun, *JSRunRef;
typedef const struct OpaqueJSContext *JSContextRef;
typedef struct OpaqueJSContext *JSGlobalContextRef;
typedef struct OpaqueJSString *JSStringRef;
typedef const struct OpaqueJSValue *JSValueRef;
typedef struct OpaqueJSValue *JSObjectRef;
typedef JSValueRef (*JSObjectCallAsFunctionCallback)(JSContextRef, JSObjectRef, JSObjectRef, size_t, const JSValueRef[], JSValueRef *);
#endif
