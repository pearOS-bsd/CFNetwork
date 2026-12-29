/* pearOS: what the CoreFoundation headers of the open header tree lack and today's public headers (Security, SystemConfiguration) use.  BSD-2-Clause. */
#define DYLD_DRIVERKIT_UNAVAILABLE
#define DYLD_EXCLAVEKIT_UNAVAILABLE
#include <CoreFoundation/CoreFoundation.h>
#ifndef CF_ASSUME_NONNULL_BEGIN
#define CF_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define CF_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#endif
#ifndef CF_SWIFT_NAME
#define CF_SWIFT_NAME(n)
#endif
#ifndef CF_SWIFT_SENDABLE
#define CF_SWIFT_SENDABLE
#endif
#ifndef CF_REFINED_FOR_SWIFT
#define CF_REFINED_FOR_SWIFT
#endif
/* CF_ENUM and CF_OPTIONS with a name or without one */
#undef CF_ENUM
#undef CF_OPTIONS
#define __PEAR_NAMED(type, name) enum name : type name; enum name : type
#define __PEAR_PLAIN(type) enum : type
#define __PEAR_PICK(a, b, which, ...) which
#define CF_ENUM(...) __PEAR_PICK(__VA_ARGS__, __PEAR_NAMED, __PEAR_PLAIN, 0)(__VA_ARGS__)
#define CF_OPTIONS(...) CF_ENUM(__VA_ARGS__)
/* availability macros of CoreFoundation that expand to what these headers cannot take on an enumerator */
#undef CF_AVAILABLE
#undef CF_AVAILABLE_MAC
#undef CF_DEPRECATED
#undef CF_DEPRECATED_MAC
#undef CF_ENUM_AVAILABLE
#undef CF_ENUM_AVAILABLE_MAC
#undef CF_ENUM_DEPRECATED
#undef CF_ENUM_DEPRECATED_MAC
#define CF_AVAILABLE(...)
#define CF_AVAILABLE_MAC(...)
#define CF_DEPRECATED(...)
#define CF_DEPRECATED_MAC(...)
#define CF_ENUM_AVAILABLE(...)
#define CF_ENUM_AVAILABLE_MAC(...)
#define CF_ENUM_DEPRECATED(...)
#define CF_ENUM_DEPRECATED_MAC(...)
#ifndef CF_STRING_ENUM
#define CF_STRING_ENUM
#define CF_EXTENSIBLE_STRING_ENUM
#endif
#ifndef CF_TYPED_ENUM
#define CF_TYPED_ENUM
#define CF_TYPED_EXTENSIBLE_ENUM
#endif
#ifndef CF_CLOSED_ENUM
#define CF_CLOSED_ENUM(...) CF_ENUM(__VA_ARGS__)
#endif
/* CoreFoundation.h of the tree does not include these */
#include <CoreFoundation/CFMachPort.h>
#include <CoreFoundation/CFSocket.h>
typedef const struct AuthorizationOpaqueRef *AuthorizationRef;
