/*
 * Modified for pearOS: the public constants of the HTTP and FTP streams (values from Apple's CFHTTPStream.c, CFFTPStream.c, CFHTTPFilter.c,
 * CFHTTPConnection.c, APSL 2.0).  The streams themselves are not built yet; other images bind these names.
 */
#include "CFNetworkInternal.h"
CONST_STRING_DECL(kCFStreamPropertyFTPUserName, "kCFStreamPropertyFTPUserName")
CONST_STRING_DECL(kCFStreamPropertyFTPPassword, "kCFStreamPropertyFTPPassword")
CONST_STRING_DECL(kCFStreamPropertyFTPProxy, "kCFStreamPropertyFTPProxy")
CONST_STRING_DECL(kCFStreamPropertyFTPAttemptPersistentConnection, "kCFStreamPropertyFTPAttemptPersistentConnection")
CONST_STRING_DECL(kCFStreamPropertyFTPUsePassiveMode, "kCFStreamPropertyFTPUsePassiveMode")
CONST_STRING_DECL(kCFStreamPropertyFTPFetchResourceInfo, "kCFStreamPropertyFTPFetchResourceInfo")
CONST_STRING_DECL(kCFStreamPropertyFTPFileTransferOffset, "kCFStreamPropertyFTPFileTransferOffset")
CONST_STRING_DECL(_kCFStreamPropertyFTPLogInOnly, "_kCFStreamPropertyFTPLogInOnly")  // SPI for connecting and logging in only
CONST_STRING_DECL(_kCFStreamPropertyFTPRemoveResource, "_kCFStreamPropertyFTPRemoveResource")  // SPI for removing the specified URL
CONST_STRING_DECL(kCFStreamPropertyFTPResourceSize, "kCFStreamPropertyFTPResourceSize")
CONST_STRING_DECL(kCFStreamPropertyFTPProxyHost, "FTPProxy")
CONST_STRING_DECL(kCFStreamPropertyFTPProxyPort, "FTPPort")
CONST_STRING_DECL(kCFStreamPropertyFTPProxyPassword, "kCFStreamPropertyFTPProxyPassword")
CONST_STRING_DECL(kCFStreamPropertyFTPProxyUser, "kCFStreamPropertyFTPProxyUser")
CONST_STRING_DECL(kCFFTPResourceMode, "kCFFTPResourceMode")
CONST_STRING_DECL(kCFFTPResourceName, "kCFFTPResourceName")
CONST_STRING_DECL(kCFFTPResourceOwner, "kCFFTPResourceOwner")
CONST_STRING_DECL(kCFFTPResourceGroup, "kCFFTPResourceGroup")
CONST_STRING_DECL(kCFFTPResourceLink, "kCFFTPResourceLink")
CONST_STRING_DECL(kCFFTPResourceSize, "kCFFTPResourceSize")
CONST_STRING_DECL(kCFFTPResourceType, "kCFFTPResourceType")
CONST_STRING_DECL(kCFFTPResourceModDate, "kCFFTPResourceModDate")
const SInt32 kCFStreamErrorDomainHTTP = 4;
const SInt32 kCFStreamErrorHTTPConnectionLost = -4;
