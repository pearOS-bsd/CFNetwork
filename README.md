# CFNetwork

CFNetwork.framework for pearOS, as on macOS.

## Part 1 (done): the plain C layer
CFStream socket streams (TLS, SOCKS, HTTP CONNECT), CFHost, CFNetService (over mDNSResponder), CFHTTPMessage, CFHTTPAuthentication (Basic, Digest) and the
proxy functions, including proxy auto-configuration on JavaScriptCore.  `src/` is Apple's CFNetwork 129.20 (APSL 2.0, changes marked "Modified for pearOS");
the proxy functions Apple's release lacks are in `src/Proxies/ProxyAPI.inc` (BSD-2-Clause).

    sh framework/build.sh [OUTDIR]        # macOS, or FreeBSD with the header tree of dyld/tools/sdk (no Mac needed)
    sh framework/test/run.sh OUTDIR       # on a Mac or pearOS: the same program on the system's framework and on ours

CI builds on FreeBSD and compares on macOS 26.  611 of the 953 names macOS 26.7.2 exports are defined; of the 572 names other images of the dyld cache import,
131 are not.  So the framework is **not** the image's default yet.  In place of Apple's (`DYLD_FRAMEWORK_PATH`) every urltest section equals macOS 26.7.2 on a
Mac; on pearOS (2027-01-01) the same, except that loads waited for on a run loop with a time limit can hang there (see below).

Also there: the C interface of requests, responses, cookie storages, caches and storage sessions, public suffixes (`upstream/publicsuffix`), WebSocket tasks,
task metrics and HTTP Strict Transport Security (`_NSHSTSStorage`).

## URL loading
`framework/src/URL` (Objective-C, BSD-2-Clause): NSURLRequest, NSURLResponse, NSHTTPCookie and its storage, NSURLCache, NSURLSession over HTTP/1.1 and HTTP/2, NSURLConnection,
NSURLDownload, NSURLProtocol with `data:`, `file:` and `about:` URLs.  Cookies and cache are kept in Apple's files (`binarycookies`, `Cache.db`).

    sh framework/test/run-url.sh [OUTDIR] # on a Mac: the system's classes and ours against local servers, and each reading the other's files
    CFN_OBJECTS=OUTDIR/o sh framework/test/run-url.sh  # the same, our classes using our streams and proxy functions (OUTDIR of build.sh)
    sh framework/test/run-url-remote.sh DIR "ssh ..."  # on a machine without compiler (pearOS): DIR holds urltest built with BUILD_ONLY=1

NSURLSession also has the server certificate challenge (NSURLProtectionSpace, NSURLCredential, NSURLAuthenticationChallenge) and goes through HTTP, HTTPS
(CONNECT), SOCKS and PAC proxies.

Passwords and client certificates, as recorded from macOS 26.7.2 (urltest sections `auth` and `cert`): Basic and Digest (401), Basic for CONNECT (407),
passwords in the URL, proposed and default credentials, NSURLCredentialStorage (permanent passwords as keychain internet passwords), sending a password again below the same folder without being asked,
and the client certificate challenge.  A plain HTTP request through a proxy that answers 407 is handed to the program, as on macOS.

HTTP/2 (urltest section `h2`, needs the Python package `h2` for the test server): offered by ALPN on https, framing by nghttp2
(`/usr/lib/libapple_nghttp2.dylib`, from the `thirdparty` repository, as on macOS), one connection for all requests of a session to a server, retried when the
server did not take the request.  macOS also offers Brotli (`br`); we do not decode it.

NSURLConnection (urltest section `connection`) is on top of NSURLSession: delegate on the run loop or an operation queue, synchronous and asynchronous loads,
both forms of the authentication questions, the errors of macOS (-1012 for a password nobody has).

HTTP/1.1 connections are kept and shared.  TLS 1.2 and 1.3 is LibreSSL (`/usr/lib/libssl.48.dylib`, a library of macOS) over the CF streams, with the certificate
checked by SecTrust; a server that asks for a client certificate is spoken to by the streams (SecureTransport, TLS 1.2).

Run on pearOS (image dv26, with trustd and securityd running): with our streams the output equals macOS 26.7.2 in the sections session, tls, proxy, auth, cert
and h2; the only differences are error texts that Foundation formats.  The image's own (Apple's) CFNetwork answers differently there in tls, proxy and h2.
The parts added after that run (NSURLProtocol, kept connections, NSURLDownload, keychain passwords, TLS 1.3) have not been run on pearOS yet.

Not there: HTTP/3, Brotli, NTLM and Negotiate challenges, proxy passwords for SOCKS, background sessions, ftp URLs.

## Not done
Most of the private `_CF*` interface, CFHTTPStream (`CFReadStreamCreateForHTTPRequest`), the FTP streams, the HTTP server,
NTLM and Negotiate authentication, FTP PAC files, CFNetDiagnostics.  Header lines of a serialized CFHTTPMessage come in another order than on macOS.
On FreeBSD a connection refused by the same machine is reported by the open call itself, not by a later error event.

See [PROVENANCE.md](PROVENANCE.md) and `docs/development/SYSTEMCONFIGURATION.md` in https://github.com/pearOS-bsd/docs.
