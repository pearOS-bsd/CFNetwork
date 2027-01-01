// SPDX-License-Identifier: BSD-2-Clause
// Network.framework: the part of libnetwork that SystemConfiguration (reachability, network signatures) binds — endpoints, parameters,
// interfaces, paths and their evaluator, the resolver, NAT64 prefixes and copyconninfo(3).  The answers come from the kernel: a path is what
// a connected datagram socket gets from the routing table.  Not here: connections, listeners, proxies and network agents.
//
// Objects are counted C objects (nw_retain / nw_release); on macOS they are also Objective-C objects, which nothing that binds these uses.
#include <Block.h>
#include <arpa/inet.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/if_media.h>
#include <net/if_types.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>
#include "network.h"

int notify_register_dispatch(const char *name, int *token, dispatch_queue_t queue, void (^handler)(int));
int notify_cancel(int token);

// ---- objects ---------------------------------------------------------------------------------------------------------------------------

typedef struct object { _Atomic int refs; void (*destroy)(void *); } object;

static void *object_new(size_t size, void (*destroy)(void *)) {
	object *o = calloc(1, size);
	if (o) { __c11_atomic_init(&o->refs, 1); o->destroy = destroy; }
	return o;
}

void *nw_retain(void *p) {
	if (p) __c11_atomic_fetch_add(&((object *)p)->refs, 1, __ATOMIC_SEQ_CST);
	return p;
}

void nw_release(void *p) {
	object *o = p;
	if (o && __c11_atomic_fetch_sub(&o->refs, 1, __ATOMIC_SEQ_CST) == 1) {
		if (o->destroy) o->destroy(o);
		free(o);
	}
}

// ---- arrays ----------------------------------------------------------------------------------------------------------------------------

struct nw_array { object o; size_t count; void **items; };

static void array_destroy(void *p) {
	struct nw_array *a = p;
	for (size_t i = 0; i < a->count; i++) nw_release(a->items[i]);
	free(a->items);
}

static struct nw_array *array_new(void) { return object_new(sizeof(struct nw_array), array_destroy); }

static void array_add(struct nw_array *a, void *item) {	// takes the reference
	void **items = item ? realloc(a->items, (a->count + 1) * sizeof(*items)) : NULL;
	if (!items) { nw_release(item); return; }
	a->items = items;
	a->items[a->count++] = item;
}

size_t nw_array_get_count(nw_array_t a) { return a ? ((struct nw_array *)a)->count : 0; }

bool nw_array_apply(nw_array_t array, bool (^applier)(size_t, nw_object_t)) {
	struct nw_array *a = array;
	for (size_t i = 0; a && i < a->count; i++)
		if (!applier(i, a->items[i])) return false;
	return true;
}

// ---- endpoints -------------------------------------------------------------------------------------------------------------------------

struct nw_endpoint { object o; nw_endpoint_type_t type; struct sockaddr_storage address; char *hostname; uint16_t port; };

static void endpoint_destroy(void *p) { free(((struct nw_endpoint *)p)->hostname); }

nw_endpoint_t nw_endpoint_create_address(const struct sockaddr *sa) {
	if (!sa || (sa->sa_family != AF_INET && sa->sa_family != AF_INET6)) return NULL;
	struct nw_endpoint *e = object_new(sizeof(*e), endpoint_destroy);
	if (!e) return NULL;
	char text[NI_MAXHOST];
	size_t len = sa->sa_family == AF_INET ? sizeof(struct sockaddr_in) : sizeof(struct sockaddr_in6);
	e->type = nw_endpoint_type_address;
	memcpy(&e->address, sa, len);
	e->address.ss_len = (uint8_t)len;
	e->port = ntohs(sa->sa_family == AF_INET ? ((const struct sockaddr_in *)(const void *)sa)->sin_port
	                                         : ((const struct sockaddr_in6 *)(const void *)sa)->sin6_port);
	if (getnameinfo((struct sockaddr *)&e->address, (socklen_t)len, text, sizeof(text), NULL, 0, NI_NUMERICHOST) == 0) e->hostname = strdup(text);
	return e;
}

nw_endpoint_t nw_endpoint_create_host(const char *hostname, const char *port) {
	if (!hostname || !port) return NULL;
	struct nw_endpoint *e = object_new(sizeof(*e), endpoint_destroy);
	if (!e) return NULL;
	e->type = nw_endpoint_type_host;
	e->hostname = strdup(hostname);
	e->port = (uint16_t)strtoul(port, NULL, 10);
	return e;
}

nw_endpoint_type_t nw_endpoint_get_type(nw_endpoint_t e) { return e ? ((struct nw_endpoint *)e)->type : nw_endpoint_type_invalid; }
const char *nw_endpoint_get_hostname(nw_endpoint_t e) { return e ? ((struct nw_endpoint *)e)->hostname : NULL; }
uint16_t nw_endpoint_get_port(nw_endpoint_t e) { return e ? ((struct nw_endpoint *)e)->port : 0; }

const struct sockaddr *nw_endpoint_get_address(nw_endpoint_t p) {
	struct nw_endpoint *e = p;
	return e && e->type == nw_endpoint_type_address ? (const struct sockaddr *)&e->address : NULL;
}

// ---- interfaces ------------------------------------------------------------------------------------------------------------------------

struct nw_interface { object o; uint32_t index; char name[IF_NAMESIZE]; nw_interface_type_t type; nw_interface_subtype_t subtype; };

static nw_interface_type_t interface_type(const char *name) {
	struct ifaddrs *all, *a;
	nw_interface_type_t type = nw_interface_type_other;
	if (getifaddrs(&all) != 0) return type;
	for (a = all; a; a = a->ifa_next) {
		if (!a->ifa_addr || a->ifa_addr->sa_family != AF_LINK || strcmp(a->ifa_name, name)) continue;
		int ift = ((struct sockaddr_dl *)(void *)a->ifa_addr)->sdl_type;
		if (ift == IFT_LOOP) type = nw_interface_type_loopback;
		else if (ift == IFT_ETHER) {
			struct ifmediareq media = { 0 };
			int s = socket(AF_INET, SOCK_DGRAM, 0);
			snprintf(media.ifm_name, sizeof(media.ifm_name), "%s", name);
			type = s >= 0 && ioctl(s, SIOCGIFMEDIA, &media) == 0 && IFM_TYPE(media.ifm_current) == IFM_IEEE80211 ? nw_interface_type_wifi : nw_interface_type_wired;
			if (s >= 0) close(s);
		} else if (ift == IFT_CELLULAR) type = nw_interface_type_cellular;
		break;
	}
	freeifaddrs(all);
	return type;
}

nw_interface_t nw_interface_create_with_index(unsigned int index) {
	char name[IF_NAMESIZE];
	if (!index || !if_indextoname(index, name)) return NULL;
	struct nw_interface *i = object_new(sizeof(*i), NULL);
	if (!i) return NULL;
	i->index = index;
	snprintf(i->name, sizeof(i->name), "%s", name);
	i->type = interface_type(name);
	i->subtype = strncmp(name, "awdl", 4) ? nw_interface_subtype_other : nw_interface_subtype_wifi_awdl;
	return i;
}

nw_interface_type_t nw_interface_get_type(nw_interface_t i) { return i ? ((struct nw_interface *)i)->type : nw_interface_type_other; }
nw_interface_subtype_t nw_interface_get_subtype(nw_interface_t i) { return i ? ((struct nw_interface *)i)->subtype : nw_interface_subtype_other; }

// ---- parameters ------------------------------------------------------------------------------------------------------------------------

struct nw_parameters {
	object o;
	uint32_t interface_index;
	sa_family_t family;
	bool resolve_ptr, has_token;
	struct nw_endpoint *local;
	audit_token_t token;
	char *bundle_id;
};

static void parameters_destroy(void *p) {
	struct nw_parameters *q = p;
	nw_release(q->local);
	free(q->bundle_id);
}

nw_parameters_t nw_parameters_create(void) { return object_new(sizeof(struct nw_parameters), parameters_destroy); }

nw_parameters_t nw_parameters_copy(nw_parameters_t p) {
	struct nw_parameters *from = p, *q = nw_parameters_create();
	if (!q || !from) return q;
	object head = q->o;
	*q = *from;
	q->o = head;
	q->local = nw_retain(from->local);
	q->bundle_id = from->bundle_id ? strdup(from->bundle_id) : NULL;
	return q;
}

void nw_parameters_require_interface(nw_parameters_t p, nw_interface_t i) {
	if (p) ((struct nw_parameters *)p)->interface_index = i ? ((struct nw_interface *)i)->index : 0;
}
uint32_t nw_parameters_get_required_interface_index(nw_parameters_t p) { return p ? ((struct nw_parameters *)p)->interface_index : 0; }
void nw_parameters_set_required_address_family(nw_parameters_t p, sa_family_t family) { if (p) ((struct nw_parameters *)p)->family = family; }
void nw_parameters_set_resolve_ptr(nw_parameters_t p, bool resolve_ptr) { if (p) ((struct nw_parameters *)p)->resolve_ptr = resolve_ptr; }

void nw_parameters_set_local_address(nw_parameters_t p, nw_endpoint_t local) {
	if (!p) return;
	nw_retain(local);
	nw_release(((struct nw_parameters *)p)->local);
	((struct nw_parameters *)p)->local = local;
}

// who the traffic is for: kept; no policy here depends on it
void nw_parameters_set_source_application(nw_parameters_t p, audit_token_t token) {
	if (p) { ((struct nw_parameters *)p)->token = token; ((struct nw_parameters *)p)->has_token = true; }
}
void nw_parameters_set_source_application_by_bundle_id(nw_parameters_t p, const char *bundle_id) {
	if (!p) return;
	free(((struct nw_parameters *)p)->bundle_id);
	((struct nw_parameters *)p)->bundle_id = bundle_id ? strdup(bundle_id) : NULL;
}

// ---- paths -----------------------------------------------------------------------------------------------------------------------------

struct nw_path {
	object o;
	nw_path_status_t status;
	uint32_t interface_index;
	bool direct, local;
	struct nw_endpoint *endpoint;
	struct nw_parameters *parameters;
	struct sockaddr_storage source;
};

static void path_destroy(void *p) {
	nw_release(((struct nw_path *)p)->endpoint);
	nw_release(((struct nw_path *)p)->parameters);
}

// The route the kernel gives a datagram socket connected to the destination (nothing is sent).
static bool route_to(const struct sockaddr *to, uint32_t interface_index, struct sockaddr_storage *source) {
	struct sockaddr_storage destination = { 0 };
	socklen_t length = sizeof(*source);
	int s = socket(to->sa_family, SOCK_DGRAM, 0);
	if (s < 0) return false;
	memcpy(&destination, to, to->sa_len);
	if (to->sa_family == AF_INET) {
		struct sockaddr_in *in = (void *)&destination;
		if (!in->sin_port) in->sin_port = htons(9);
		if (interface_index) setsockopt(s, IPPROTO_IP, IP_BOUND_IF, &interface_index, sizeof(interface_index));
	} else {
		struct sockaddr_in6 *in6 = (void *)&destination;
		if (!in6->sin6_port) in6->sin6_port = htons(9);
		if (interface_index) setsockopt(s, IPPROTO_IPV6, IPV6_BOUND_IF, &interface_index, sizeof(interface_index));
	}
	bool ok = connect(s, (struct sockaddr *)&destination, to->sa_len) == 0 && getsockname(s, (struct sockaddr *)source, &length) == 0;
	close(s);
	return ok;
}

static bool same_prefix(const uint8_t *a, const uint8_t *b, const uint8_t *mask, size_t length) {
	for (size_t i = 0; i < length; i++)
		if ((a[i] ^ b[i]) & mask[i]) return false;
	return true;
}

static const uint8_t *address_bytes(const struct sockaddr *sa, size_t *length) {
	if (sa->sa_family == AF_INET) { *length = 4; return (const uint8_t *)&((const struct sockaddr_in *)(const void *)sa)->sin_addr; }
	*length = 16;
	return (const uint8_t *)&((const struct sockaddr_in6 *)(const void *)sa)->sin6_addr;
}

// The interface that holds the source address; local = the destination is one of this machine's addresses, direct = on the link (no router).
static void classify(struct nw_path *path, const struct sockaddr *destination) {
	struct ifaddrs *all, *a;
	size_t n, m;
	const uint8_t *source = address_bytes((struct sockaddr *)&path->source, &n);
	if (getifaddrs(&all) != 0) return;
	for (a = all; a; a = a->ifa_next) {
		if (!a->ifa_addr || a->ifa_addr->sa_family != path->source.ss_family) continue;
		const uint8_t *own = address_bytes(a->ifa_addr, &m);
		if (destination && !memcmp(own, address_bytes(destination, &m), n)) path->local = path->direct = true;
		if (memcmp(own, source, n)) continue;
		if (!path->interface_index) path->interface_index = if_nametoindex(a->ifa_name);
		if (destination && a->ifa_netmask) {
			const uint8_t *mask = (const uint8_t *)a->ifa_netmask + ((const uint8_t *)address_bytes(a->ifa_addr, &m) - (const uint8_t *)a->ifa_addr);
			if ((a->ifa_flags & IFF_LOOPBACK) || same_prefix(own, address_bytes(destination, &m), mask, n)) path->direct = true;
		}
	}
	freeifaddrs(all);
}

static struct nw_path *path_evaluate(struct nw_endpoint *endpoint, struct nw_parameters *parameters) {
	struct nw_path *path = object_new(sizeof(*path), path_destroy);
	if (!path) return NULL;
	path->endpoint = nw_retain(endpoint);
	path->parameters = nw_parameters_copy(parameters);
	uint32_t required = parameters ? parameters->interface_index : 0;
	const struct sockaddr *destination = nw_endpoint_get_address(endpoint);
	bool routed = false;
	path->interface_index = required;
	if (destination) {
		routed = route_to(destination, required, &path->source);
	} else {	// a host name, or nothing yet: is there a default route (addresses of the documentation networks)
		struct sockaddr_in in = { .sin_len = sizeof(in), .sin_family = AF_INET, .sin_addr.s_addr = htonl(0xc0000201) };	// 192.0.2.1
		struct sockaddr_in6 in6 = { .sin6_len = sizeof(in6), .sin6_family = AF_INET6, .sin6_addr.s6_addr = { 0x20, 0x01, 0x0d, 0xb8, [15] = 1 } };
		sa_family_t family = parameters ? parameters->family : AF_UNSPEC;
		if (family != AF_INET6) routed = route_to((struct sockaddr *)&in, required, &path->source);
		if (!routed && family != AF_INET) routed = route_to((struct sockaddr *)&in6, required, &path->source);
	}
	if (routed) classify(path, destination);
	path->status = routed ? nw_path_status_satisfied : nw_path_status_unsatisfied;
	return path;
}

static bool path_same(struct nw_path *a, struct nw_path *b) {
	return a->status == b->status && a->interface_index == b->interface_index && a->direct == b->direct && a->local == b->local &&
	       !memcmp(&a->source, &b->source, sizeof(a->source));
}

nw_path_status_t nw_path_get_status(nw_path_t p) { return p ? ((struct nw_path *)p)->status : nw_path_status_invalid; }
uint32_t nw_path_get_interface_index(nw_path_t p) { return p ? ((struct nw_path *)p)->interface_index : 0; }
bool nw_path_is_direct(nw_path_t p) { return p && ((struct nw_path *)p)->direct; }
bool nw_path_is_local(nw_path_t p) { return p && ((struct nw_path *)p)->local; }
nw_endpoint_t nw_path_copy_endpoint(nw_path_t p) { return p ? nw_retain(((struct nw_path *)p)->endpoint) : NULL; }
nw_interface_t nw_path_copy_interface(nw_path_t p) { return p ? nw_interface_create_with_index(((struct nw_path *)p)->interface_index) : NULL; }
nw_parameters_t nw_path_copy_derived_parameters(nw_path_t p) { return p ? nw_parameters_copy(((struct nw_path *)p)->parameters) : NULL; }
bool nw_path_uses_interface_type(nw_path_t p, nw_interface_type_t type) {
	nw_interface_t i = nw_path_copy_interface(p);
	bool uses = i && nw_interface_get_type(i) == type;
	nw_release(i);
	return uses;
}
// no network agents and no VPN configurations register with this path evaluation
xpc_object_t nw_path_copy_netagent_dictionary(nw_path_t p) { (void)p; return NULL; }
bool nw_path_get_vpn_config_id(nw_path_t p, uuid_t *id) { (void)p; (void)id; return false; }

// ---- watching the network --------------------------------------------------------------------------------------------------------------

// A message on the routing socket, or configd's notification, means routes or addresses may have changed.
typedef struct watch { dispatch_source_t routes; int token; } watch;

static void watch_start(watch *w, dispatch_queue_t queue, void (^changed)(void)) {
	int s = socket(PF_ROUTE, SOCK_RAW, 0);
	w->token = -1;
	if (s >= 0) {
		w->routes = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)s, 0, queue);
		dispatch_source_set_event_handler(w->routes, ^{
			char message[2048];
			if (read(s, message, sizeof(message)) > 0) changed();
		});
		dispatch_source_set_cancel_handler(w->routes, ^{ close(s); });
		dispatch_resume(w->routes);
	}
	if (notify_register_dispatch("com.apple.system.config.network_change", &w->token, queue, ^(int t) { (void)t; changed(); }) != 0) w->token = -1;
}

static void watch_stop(watch *w) {
	if (w->routes) { dispatch_source_cancel(w->routes); dispatch_release(w->routes); w->routes = NULL; }
	if (w->token >= 0) { notify_cancel(w->token); w->token = -1; }
}

// ---- the path evaluator ----------------------------------------------------------------------------------------------------------------

struct nw_path_evaluator {
	object o;
	struct nw_endpoint *endpoint;
	struct nw_parameters *parameters;
	struct nw_path *path;
	dispatch_queue_t queue, lock;
	void (^update)(nw_path_t);
	dispatch_block_t cancelled;
	watch watch;
	bool watching, done;
};

static void evaluator_destroy(void *p) {
	struct nw_path_evaluator *e = p;
	nw_release(e->endpoint);
	nw_release(e->parameters);
	nw_release(e->path);
	if (e->update) Block_release(e->update);
	if (e->cancelled) Block_release(e->cancelled);
	if (e->queue) dispatch_release(e->queue);
	dispatch_release(e->lock);
}

nw_path_evaluator_t nw_path_create_evaluator_for_endpoint(nw_endpoint_t endpoint, nw_parameters_t parameters) {
	struct nw_path_evaluator *e = object_new(sizeof(*e), evaluator_destroy);
	if (!e) return NULL;
	e->endpoint = nw_retain(endpoint);
	e->parameters = nw_parameters_copy(parameters);
	e->lock = dispatch_queue_create("com.apple.network.path_evaluator", NULL);
	e->path = path_evaluate(e->endpoint, e->parameters);
	return e;
}

nw_path_evaluator_t nw_path_create_default_evaluator(void) { return nw_path_create_evaluator_for_endpoint(NULL, NULL); }

nw_path_t nw_path_evaluator_copy_path(nw_path_evaluator_t p) {
	struct nw_path_evaluator *e = p;
	__block struct nw_path *path = NULL;
	if (e) dispatch_sync(e->lock, ^{ path = nw_retain(e->path); });
	return path;
}

static void evaluator_changed(struct nw_path_evaluator *e) {
	struct nw_path *now = path_evaluate(e->endpoint, e->parameters);
	__block bool report = false;
	dispatch_sync(e->lock, ^{
		if (now && !e->done && (!e->path || !path_same(e->path, now))) {
			nw_release(e->path);
			e->path = nw_retain(now);
			report = true;
		}
	});
	if (report && e->update) e->update(now);
	nw_release(now);
}

bool nw_path_evaluator_set_update_handler(nw_path_evaluator_t p, dispatch_queue_t queue, void (^handler)(nw_path_t)) {
	struct nw_path_evaluator *e = p;
	if (!e || !queue || !handler || e->watching || e->done) return false;
	dispatch_retain(queue);
	e->queue = queue;
	e->update = Block_copy(handler);
	e->watching = true;
	nw_retain(e);	// the watch's reference, dropped by cancel
	watch_start(&e->watch, queue, ^{ evaluator_changed(e); });
	return true;
}

void nw_path_evaluator_set_cancel_handler(nw_path_evaluator_t p, dispatch_block_t handler) {
	struct nw_path_evaluator *e = p;
	if (!e) return;
	if (e->cancelled) Block_release(e->cancelled);
	e->cancelled = handler ? Block_copy(handler) : NULL;
}

void nw_path_evaluator_cancel(nw_path_evaluator_t p) {
	struct nw_path_evaluator *e = p;
	__block bool first = false;
	if (!e) return;
	dispatch_sync(e->lock, ^{ first = !e->done; e->done = true; });
	if (!first) return;
	nw_retain(e);
	dispatch_async(e->queue ? e->queue : dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		if (e->watching) { watch_stop(&e->watch); nw_release(e); }
		if (e->cancelled) e->cancelled();
		nw_release(e);
	});
}

// ---- the resolver ----------------------------------------------------------------------------------------------------------------------

struct nw_resolver {
	object o;
	struct nw_endpoint *endpoint;
	struct nw_parameters *parameters;
	dispatch_queue_t queue;
	nw_resolver_update_block_t update;
	dispatch_block_t cancelled;
	watch watch;
	bool watching;
	_Atomic bool done;
};

static void resolver_destroy(void *p) {
	struct nw_resolver *r = p;
	nw_release(r->endpoint);
	nw_release(r->parameters);
	if (r->update) Block_release(r->update);
	if (r->cancelled) Block_release(r->cancelled);
	if (r->queue) dispatch_release(r->queue);
}

nw_resolver_t nw_resolver_create_with_endpoint(nw_endpoint_t endpoint, nw_parameters_t parameters) {
	if (!endpoint) return NULL;
	struct nw_resolver *r = object_new(sizeof(*r), resolver_destroy);
	if (!r) return NULL;
	r->endpoint = nw_retain(endpoint);
	r->parameters = nw_parameters_copy(parameters);
	return r;
}

nw_resolver_t nw_resolver_create_with_path(nw_path_t p) {
	struct nw_path *path = p;
	return path ? nw_resolver_create_with_endpoint(path->endpoint, path->parameters) : NULL;
}

// names to addresses; an address to its name when the parameters ask for the PTR record, and to itself otherwise
static struct nw_array *resolve(struct nw_resolver *r) {
	struct nw_array *found = array_new();
	if (!found) return NULL;
	if (r->endpoint->type == nw_endpoint_type_host) {
		struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_family = r->parameters->family, .ai_flags = AI_ADDRCONFIG }, *list, *i;
		char port[8];
		snprintf(port, sizeof(port), "%u", r->endpoint->port);
		if (getaddrinfo(r->endpoint->hostname, port, &hints, &list) == 0) {
			for (i = list; i; i = i->ai_next) array_add(found, nw_endpoint_create_address(i->ai_addr));
			freeaddrinfo(list);
		}
	} else if (r->parameters->resolve_ptr) {
		char host[NI_MAXHOST], port[8];
		snprintf(port, sizeof(port), "%u", r->endpoint->port);
		if (getnameinfo((struct sockaddr *)&r->endpoint->address, r->endpoint->address.ss_len, host, sizeof(host), NULL, 0, NI_NAMEREQD) == 0)
			array_add(found, nw_endpoint_create_host(host, port));
	} else {
		array_add(found, nw_retain(r->endpoint));
	}
	return found;
}

static void resolver_run(struct nw_resolver *r) {
	nw_retain(r);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		struct nw_array *found = resolve(r);
		dispatch_async(r->queue, ^{
			if (!__c11_atomic_load(&r->done, __ATOMIC_SEQ_CST) && found) r->update(nw_resolver_status_complete, found);
			nw_release(found);
			nw_release(r);
		});
	});
}

bool nw_resolver_set_update_handler(nw_resolver_t p, dispatch_queue_t queue, nw_resolver_update_block_t handler) {
	struct nw_resolver *r = p;
	if (!r || !queue || !handler || r->watching) return false;
	dispatch_retain(queue);
	r->queue = queue;
	r->update = Block_copy(handler);
	r->watching = true;
	nw_retain(r);	// the watch's reference, dropped by cancel
	watch_start(&r->watch, queue, ^{ resolver_run(r); });
	resolver_run(r);
	return true;
}

void nw_resolver_set_cancel_handler(nw_resolver_t p, dispatch_block_t handler) {
	struct nw_resolver *r = p;
	if (!r) return;
	if (r->cancelled) Block_release(r->cancelled);
	r->cancelled = handler ? Block_copy(handler) : NULL;
}

void nw_resolver_cancel(nw_resolver_t p) {
	struct nw_resolver *r = p;
	if (!r || __c11_atomic_exchange(&r->done, true, __ATOMIC_SEQ_CST)) return;
	nw_retain(r);
	dispatch_async(r->queue ? r->queue : dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		if (r->watching) { watch_stop(&r->watch); nw_release(r); }
		if (r->cancelled) r->cancelled();
		nw_release(r);
	});
}

// ---- NAT64 -----------------------------------------------------------------------------------------------------------------------------

// RFC 6052: where the four bytes of the IPv4 address go for a prefix of `length` bytes; byte 8 is always zero.
static void embed_positions(uint32_t length, int at[4]) {
	for (int i = 0, p = (int)length; i < 4; i++, p++) {
		if (p == 8) p++;
		at[i] = p;
	}
}

static bool prefix_length_valid(uint32_t length) { return (length >= 4 && length <= 8) || length == 12; }

// Addresses macOS does not translate: never the special ones; the private ones not behind the well-known prefix 64:ff9b::/96.
static bool translatable(const nw_nat64_prefix_t *prefix, uint32_t a) {
	static const nw_nat64_prefix_t well_known = { 12, { 0, 0x64, 0xff, 0x9b } };
	if ((a >> 24) == 0 || (a >> 24) == 127 || (a >> 8) == 0xc05863 || (a >> 16) == 0xa9fe || (a >> 3) == (0xc0000000 >> 3) || (a >> 28) == 0xe || a == 0xffffffff)
		return false;
	if (memcmp(prefix, &well_known, sizeof(well_known))) return true;
	return (a >> 22) != (0x64400000 >> 22) && (a >> 16) != 0xc0a8 && (a >> 24) != 10 && (a >> 20) != 0xac1;
}

bool nw_nat64_synthesize_v6(const nw_nat64_prefix_t *prefix, const struct in_addr *ipv4, struct in6_addr *ipv6) {
	int at[4];
	if (!prefix || !ipv4 || !ipv6 || !translatable(prefix, ntohl(ipv4->s_addr))) return false;
	memset(ipv6, 0, sizeof(*ipv6));
	if (!prefix_length_valid(prefix->length)) return false;
	memcpy(ipv6, prefix->data, prefix->length);
	embed_positions(prefix->length, at);
	for (int i = 0; i < 4; i++) ipv6->s6_addr[at[i]] = ((const uint8_t *)ipv4)[i];
	return true;
}

// RFC 7050: the network's prefixes are those around 192.0.0.170 / .171 in the AAAA answers for ipv4only.arpa.  The caller frees *prefixes.
int32_t nw_nat64_copy_prefixes(uint32_t *interface_index, nw_nat64_prefix_t **prefixes) {
	static const uint32_t lengths[] = { 12, 8, 7, 6, 5, 4 };
	struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_family = AF_INET6 }, *list, *i;
	nw_nat64_prefix_t *found = NULL;
	int32_t count = 0;
	if (!prefixes) return -1;
	*prefixes = NULL;
	if (getaddrinfo("ipv4only.arpa", NULL, &hints, &list) != 0) return 0;
	for (i = list; i; i = i->ai_next) {
		const struct sockaddr_in6 *sa = (const void *)i->ai_addr;
		const uint8_t *b = sa->sin6_addr.s6_addr;
		if (IN6_IS_ADDR_V4MAPPED(&sa->sin6_addr)) continue;
		for (size_t l = 0; l < sizeof(lengths) / sizeof(*lengths); l++) {
			int at[4];
			embed_positions(lengths[l], at);
			if (b[at[0]] != 192 || b[at[1]] != 0 || b[at[2]] != 0 || (b[at[3]] != 170 && b[at[3]] != 171)) continue;
			nw_nat64_prefix_t one = { .length = lengths[l] };
			memcpy(one.data, b, lengths[l]);
			bool seen = false;
			for (int32_t k = 0; k < count; k++) seen |= !memcmp(&found[k], &one, sizeof(one));
			nw_nat64_prefix_t *more = seen ? NULL : realloc(found, (size_t)(count + 1) * sizeof(*found));
			if (more) { found = more; found[count++] = one; }
			if (interface_index && count == 1) {
				struct sockaddr_storage source;
				struct nw_path path = { 0 };
				if (route_to(i->ai_addr, 0, &source)) {
					path.source = source;
					classify(&path, NULL);
					*interface_index = path.interface_index;
				}
			}
			break;
		}
	}
	freeaddrinfo(list);
	*prefixes = found;
	return count;
}

// ---- conninfo --------------------------------------------------------------------------------------------------------------------------

struct so_cinforeq {	// xnu bsd/sys/socket_private.h
	uint32_t scir_cid, scir_flags, scir_ifindex;
	int32_t scir_error;
	struct sockaddr *scir_src;
	socklen_t scir_src_len;
	struct sockaddr *scir_dst;
	socklen_t scir_dst_len;
	uint32_t scir_aux_type;
	void *scir_aux_data;
	uint32_t scir_aux_len;
};
#ifndef SIOCGCONNINFO
#define SIOCGCONNINFO _IOWR('s', 152, struct so_cinforeq)
#endif

void freeconninfo(conninfo_t *info) {
	if (!info) return;
	free(info->ci_src);
	free(info->ci_dst);
	free(info->ci_aux_data);
	free(info);
}

// 0 and the connection's facts, or an errno value: the first call asks for the sizes, the second fills them.
int copyconninfo(int s, sae_connid_t cid, conninfo_t **out) {
	struct so_cinforeq r = { .scir_cid = cid };
	if (!out) return EINVAL;
	*out = NULL;
	if (ioctl(s, SIOCGCONNINFO, &r) != 0) return errno;
	conninfo_t *info = calloc(1, sizeof(*info));
	if (!info) return ENOMEM;
	if (r.scir_src_len) info->ci_src = r.scir_src = calloc(1, r.scir_src_len);
	if (r.scir_dst_len) info->ci_dst = r.scir_dst = calloc(1, r.scir_dst_len);
	if (r.scir_aux_len) info->ci_aux_data = r.scir_aux_data = calloc(1, r.scir_aux_len);
	if (ioctl(s, SIOCGCONNINFO, &r) != 0) {
		int error = errno;
		freeconninfo(info);
		return error;
	}
	info->ci_flags = r.scir_flags;
	info->ci_ifindex = r.scir_ifindex;
	info->ci_error = r.scir_error;
	info->ci_aux_type = r.scir_aux_type;
	*out = info;
	return 0;
}
