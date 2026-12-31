/*
 * Private names of CFNetwork that programs of macOS import (nsurlsessiond, tipsd).  Values as read on macOS; the last three are C strings, not CFStrings.
 * BSD-2-Clause.
 */
#include <CoreFoundation/CoreFoundation.h>

const CFStringRef NSTCPConnectionConditionsUnmetReasonErrorDomain = CFSTR("NSTCPConnectionConditionsUnmetReasonErrorDomain");
const char *const kNSURLSessionLaunchOnDemandClientIdentifierKey = "ClientIdentifier";
const char *const kNSURLSessionLaunchOnDemandNotificationName = "com.apple.nsurlsessiond-events";
const char *const kNSURLSessionLaunchOnDemandSessionIdentifierKey = "SessionIdentifier";
