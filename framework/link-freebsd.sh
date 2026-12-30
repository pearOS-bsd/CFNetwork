# The link of the framework on FreeBSD (ld64.lld), sourced by build.sh: the libraries of the Mac are named by empty stubs, their symbols are found by dyld.
# In: O, V, NAME, LD, OBJS.
mkdir -p "$O/fw"; LIBS=""
stub() {	# name install-name
	printf -- "--- !tapi-tbd\ntbd-version:     4\ntargets:         [ x86_64-macos ]\ninstall-name:    '%s'\ncurrent-version: 1\nexports:\n  - targets:         [ x86_64-macos ]\n    symbols:         []\n...\n" "$2" > "$O/fw/$1.tbd"; LIBS="$LIBS $O/fw/$1.tbd"
}
stub CoreFoundation /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation
stub SystemConfiguration /System/Library/Frameworks/SystemConfiguration.framework/Versions/A/SystemConfiguration
stub Security /System/Library/Frameworks/Security.framework/Versions/A/Security
stub libresolv /usr/lib/libresolv.9.dylib
stub Foundation /System/Library/Frameworks/Foundation.framework/Versions/C/Foundation
stub libobjc /usr/lib/libobjc.A.dylib
stub libz /usr/lib/libz.1.dylib
stub libsqlite3 /usr/lib/libsqlite3.dylib
printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos ]\ninstall-name: '/usr/lib/libSystem.B.dylib'\nexports:\n  - targets: [ x86_64-macos ]\n    symbols: [ dyld_stub_binder ]\n...\n" > "$O/fw/libSystem.tbd"
"$LD" -arch x86_64 -platform_version macos 14.0 14.0 -dylib -install_name "$NAME" -compatibility_version 1 -current_version 129.20 \
	-undefined dynamic_lookup -exported_symbols_list "$O/exports.txt" -o "$V/CFNetwork" $OBJS "$O/fw/libSystem.tbd" $LIBS
