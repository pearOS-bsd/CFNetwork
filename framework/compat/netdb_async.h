/* pearOS: the asynchronous getaddrinfo/getnameinfo of Libinfo (lookup.subproj/netdb_async.h), exported by libSystem */
#ifndef _NETDB_ASYNC_H_
#define _NETDB_ASYNC_H_
#include <netdb.h>
#include <mach/mach.h>
typedef void (*getaddrinfo_async_callback)(int32_t status, struct addrinfo *res, void *context);
typedef void (*getnameinfo_async_callback)(int32_t status, char *host, char *serv, void *context);
int32_t getaddrinfo_async_start(mach_port_t *p, const char *nodename, const char *servname, const struct addrinfo *hints, getaddrinfo_async_callback callback, void *context);
int32_t getaddrinfo_async_handle_reply(void *msg);
void getaddrinfo_async_cancel(mach_port_t p);
int32_t getnameinfo_async_start(mach_port_t *p, const struct sockaddr *sa, size_t salen, int flags, getnameinfo_async_callback callback, void *context);
int32_t getnameinfo_async_handle_reply(void *msg);
void getnameinfo_async_cancel(mach_port_t p);
/* libresolv.9: asynchronous DNS queries (CFHost: record types other than addresses) */
#include <stdint.h>
typedef void (*dns_async_callback)(int32_t status, char *buf, uint32_t len, struct sockaddr *from, int fromlen, void *context);
int32_t dns_async_start(mach_port_t *p, const char *name, uint16_t dnsclass, uint16_t dnstype, uint32_t do_search, dns_async_callback callback, void *context);
int32_t dns_async_handle_reply(void *msg);
#endif
