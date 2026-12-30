# CFNetwork

CFNetwork.framework for pearOS, as on macOS.

## Part 1 (done): the plain C layer
CFStream socket streams (TLS, SOCKS, HTTP CONNECT), CFHost, CFNetService (over mDNSResponder), CFHTTPMessage, CFHTTPAuthentication (Basic, Digest) and the
proxy functions, including proxy auto-configuration on JavaScriptCore.  `src/` is Apple's CFNetwork 129.20 (APSL 2.0, changes marked "Modified for pearOS");
the proxy functions Apple's release lacks are in `src/Proxies/ProxyAPI.inc` (BSD-2-Clause).

    sh framework/build.sh [OUTDIR]        # macOS, or FreeBSD with the header tree of dyld/tools/sdk (no Mac needed)
    sh framework/test/run.sh OUTDIR       # on a Mac or pearOS: the same program on the system's framework and on ours

CI builds on FreeBSD and compares on macOS 26.  468 of the 953 names macOS 26.7.2 exports are defined, so the framework does **not** replace the one of the
dyld cache yet (other images import 521 names) and the image default is not switched.

## URL loading (first part)
`framework/src/URL` (Objective-C, BSD-2-Clause): NSURLRequest, NSURLResponse, NSHTTPCookie and its storage, NSURLCache, NSURLSession over HTTP/1.1.  Cookies
and cache are kept in Apple's files (`binarycookies`, `Cache.db`).

    sh framework/test/run-url.sh [OUTDIR] # on a Mac: the system's classes and ours against one local server, and each reading the other's files

Not there: HTTP/2, connection reuse, authentication challenges and credential storage, background sessions, streamed bodies, WebSocket.  Not tested: TLS
through NSURLSession, and these classes on pearOS (built on FreeBSD, run on the Mac).

## Not done
NSURLConnection, NSURLProtocol, the private `_CF*` interface, CFHTTPStream, the FTP streams, the HTTP server,
NTLM and Negotiate authentication, FTP PAC files, CFNetDiagnostics.  Header lines of a serialized CFHTTPMessage come in another order than on macOS.
On FreeBSD a connection refused by the same machine is reported by the open call itself, not by a later error event.

See [PROVENANCE.md](PROVENANCE.md) and `docs/development/SYSTEMCONFIGURATION.md` in https://github.com/pearOS-bsd/docs.
