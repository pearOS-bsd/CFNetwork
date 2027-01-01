# Provenance — what was taken from other projects

Everything under `upstream/` is unmodified source of other open projects, copied for study and as the starting point of our implementation.  Each folder keeps the licence files it came with.  Our own changes are made outside `upstream/` (or marked in the file).  Sources only: binary files and files over 1 MB were left out.

| folder | origin | commit | licence | files |
|---|---|---|---|---|
| `upstream/ravynos-CFNetwork` | ravynsoft/ravynos Frameworks/CFNetwork | `60aa4ff4` | MIT (Cocotron) | 77 (1818 KB) |
| `upstream/apple-CFNetwork` | apple-oss-distributions/CFNetwork, tag `CFNetwork-129.20` | `cebd0add` | APSL 2.0 (`APPLE_LICENSE`) | whole tree |
| `upstream/publicsuffix` | https://publicsuffix.org/list/public_suffix_list.dat, version 2026-12-23 (commit `fb7b2f6c`) | - | MPL 2.0 (header of the file) | `public_suffix_list.dat`, shipped unmodified in Resources |
| `upstream/nghttp2` | nghttp2 release 1.68.1 (tarball sha256 `ceb434c1f9df...`), the version macOS 26.7.2 reports | - | MIT (`COPYING`) | `nghttp2.h`, `nghttp2ver.h` (version filled in) |

`src/` holds the files of `upstream/apple-CFNetwork` that are built, adapted for current macOS behaviour (headers and licence notices kept, changes marked `Modified for pearOS`).
