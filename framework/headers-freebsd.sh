# The headers a Mac's SDK would give and the header tree of dyld/tools/sdk (in I) lacks, sourced by build.sh on FreeBSD.
# In: O (output), W (the dyld/tools/sdk tree), R (this repository), SC (SystemConfiguration repository), SECURITY (Security repository).  Sets CC further.
SC="${SC:-$R/../SystemConfiguration}"; SECURITY="${SECURITY:-$R/../Security}"
for p in mDNSResponder libresolv CommonCrypto Libinfo; do [ -d "$W/$p" ] || git clone -q --depth 1 "https://github.com/apple-oss-distributions/$p" "$W/$p"; done
F="$O/sdk"; rm -rf "$F"; mkdir -p "$F/SystemConfiguration" "$F/Security" "$F/avail/os"
cp "$SC"/upstream/configd/SystemConfiguration.fproj/*.h "$F/SystemConfiguration/"
cp -L "$SECURITY"/upstream/apple-Security/header_symlinks/Security/*.h "$F/Security/"
cp -Ln "$SECURITY"/upstream/apple-Security/header_symlinks/macOS/Security/*.h "$F/Security/" 2>/dev/null || true
cp "$W/mDNSResponder/mDNSShared/dns_sd.h" "$W/libresolv/resolv.h" "$W/libresolv/nameser.h" "$W/Libinfo/gen.subproj/ifaddrs.h" "$F/"
mkdir -p "$F/CommonCrypto" "$F/arpa"; cp "$W"/CommonCrypto/include/*.h "$F/CommonCrypto/"; cp "$W/libresolv/nameser.h" "$F/arpa/"
# availability: the macros of the open headers expand to attributes the open tree cannot resolve; empty ones, ahead of the tree's headers
cp "$SECURITY/compat/tls_types.h" "$F/"
for h in Availability.h AvailabilityMacros.h AvailabilityInternal.h os/availability.h; do
	{ echo "#include_next <$h>"; for m in SPI_AVAILABLE SPI_DEPRECATED API_AVAILABLE API_UNAVAILABLE API_DEPRECATED API_DEPRECATED_WITH_REPLACEMENT __OSX_DEPRECATED __OSX_AVAILABLE __OSX_AVAILABLE_STARTING __OSX_AVAILABLE_BUT_DEPRECATED __OSX_AVAILABLE_BUT_DEPRECATED_MSG __API_AVAILABLE __API_UNAVAILABLE __API_DEPRECATED __API_DEPRECATED_WITH_REPLACEMENT __API_AVAILABLE_BEGIN __API_AVAILABLE_END __API_DEPRECATED_BEGIN __API_DEPRECATED_END __API_UNAVAILABLE_BEGIN __API_UNAVAILABLE_END __SPI_AVAILABLE __SPI_DEPRECATED __SPI_DEPRECATED_WITH_REPLACEMENT __OS_AVAILABILITY; do printf '#undef %s\n#define %s(...)\n' $m $m; done; } > "$F/avail/$h"
done
echo "/* private availability macros: nothing of them is used */" > "$F/avail/AvailabilityInternalPrivate.h"
# the umbrella of the Mac also includes headers that need XPC and CSSM: the parts this framework uses
rm -f "$F/Security/Security.h"
for h in SecBase SecCertificate SecIdentity SecTrust SecPolicy SecKey SecRandom SecItem SecImportExport SecureTransport; do echo "#include <Security/$h.h>"; done > "$F/Security/Security.h"
# -I: ahead of the tree given with -isystem
CC="${CC} -DXNU_PLATFORM_MacOSX=1 -I$F/avail -I$F -include $F_/compat/freebsd-prelude.h"
