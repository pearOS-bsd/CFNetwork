# The URL class headers of the open tree are replaced by ours; sourced by build.sh on FreeBSD.  In: O, F_, W.  Sets OBJCINC.
H_="$O/objc"; rm -rf "$H_"; mkdir -p "$H_/Foundation"
for h in NSCachedURLResponse NSHTTPCookie NSHTTPCookieStorage NSHTTPURLResponse NSMutableURLRequest NSURLCache NSURLRequest NSURLResponse NSURLAuthenticationChallenge NSURLConnection NSURLCredential NSURLCredentialStorage NSURLProtectionSpace NSURLProtocol NSURLDownload NSHost NSNetServices; do
	echo '#import <CFNURLDeclarations.h>' > "$H_/Foundation/$h.h"
done
# Foundation.h of the open tree imports the Mac's CoreServices umbrella
mkdir -p "$H_/CoreServices"; echo '#include <CoreFoundation/CoreFoundation.h>' > "$H_/CoreServices/CoreServices.h"
cp "${FOUNDATION:-$R/../Foundation}/upstream/ravynos-Foundation/Headers/objc_size_alignment.h" "$H_/"
# zlib (base system) and sqlite (package sqlite3)
cp /usr/include/zlib.h /usr/include/zconf.h /usr/local/include/sqlite3.h /usr/local/include/sqlite3ext.h "$H_/"
# CGFloat and NSComparisonResult of the 64-bit ABI (as Security/build.sh does)
cp -R "$W/sdk/ravyn" "$H_/ravyn"
grep -rl "typedef float CGFloat;" "$H_/ravyn" | while read -r f; do sed -i.bak "s/typedef float CGFloat;/typedef double CGFloat;/" "$f"; rm -f "$f.bak"; done
sed -i.bak "s/typedef enum NSComparisonResult {/typedef enum NSComparisonResult : long {/" "$H_/ravyn/Foundation/NSObject.h"; rm -f "$H_/ravyn/Foundation/NSObject.h.bak"
for h in NSCachedURLResponse NSHTTPCookie NSHTTPCookieStorage NSHTTPURLResponse NSMutableURLRequest NSURLCache NSURLRequest NSURLResponse NSURLAuthenticationChallenge NSURLConnection NSURLCredential NSURLCredentialStorage NSURLProtectionSpace NSURLProtocol NSURLDownload NSHost NSNetServices; do
	cp "$H_/Foundation/$h.h" "$H_/ravyn/Foundation/$h.h"
done
OBJCINC="-I$F_/objc-freebsd -I$H_ -isystem $H_/ravyn"
