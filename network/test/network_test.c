// SPDX-License-Identifier: BSD-2-Clause
// The same questions to the system's Network.framework (macOS) and to ours: only answers that do not depend on the machine are printed.
#include <arpa/inet.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../network.h"

static struct sockaddr_in v4(const char *a, int port) {
	struct sockaddr_in in = { .sin_len = sizeof(in), .sin_family = AF_INET, .sin_port = htons(port) };
	inet_pton(AF_INET, a, &in.sin_addr);
	return in;
}

static void path_of(const char *label, nw_endpoint_t endpoint, nw_parameters_t parameters) {
	nw_path_evaluator_t e = nw_path_create_evaluator_for_endpoint(endpoint, parameters);
	nw_path_t p = nw_path_evaluator_copy_path(e);
	nw_interface_t i = nw_path_copy_interface(p);
	nw_endpoint_t back = nw_path_copy_endpoint(p);
	printf("%s: status %d direct %d local %d interface %d type %d endpoint type %d\n", label, nw_path_get_status(p), nw_path_is_direct(p), nw_path_is_local(p),
	       nw_path_get_interface_index(p) == if_nametoindex("lo0"), i ? nw_interface_get_type(i) == nw_interface_type_loopback : -1, back ? nw_endpoint_get_type(back) : -1);
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	nw_path_evaluator_set_cancel_handler(e, ^{ dispatch_semaphore_signal(done); });
	printf("%s: handler set %d\n", label, nw_path_evaluator_set_update_handler(e, dispatch_get_global_queue(0, 0), ^(nw_path_t n) { (void)n; }));
	nw_path_evaluator_cancel(e);
	printf("%s: cancelled %d\n", label, dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5000000000LL)) == 0);
	nw_release(back);
	nw_release(i);
	nw_release(p);
	nw_release(e);
}

static void resolve(const char *label, nw_endpoint_t endpoint, nw_parameters_t parameters) {
	nw_resolver_t r = nw_resolver_create_with_endpoint(endpoint, parameters);
	dispatch_queue_t queue = dispatch_queue_create("resolve", NULL);
	dispatch_semaphore_t done = dispatch_semaphore_create(0), gone = dispatch_semaphore_create(0);
	__block int loopback = 0, named = 0, count = 0;
	__block bool once = false;
	nw_resolver_set_cancel_handler(r, ^{ dispatch_semaphore_signal(gone); });
	nw_resolver_set_update_handler(r, queue, ^(nw_resolver_status_t status, nw_array_t endpoints) {
		if (status != nw_resolver_status_complete || once) return;
		once = true;
		count = (int)nw_array_get_count(endpoints);
		nw_array_apply(endpoints, ^bool(size_t index, nw_object_t object) {
			(void)index;
			const struct sockaddr *sa = nw_endpoint_get_address(object);
			if (sa && sa->sa_family == AF_INET && ((const struct sockaddr_in *)(const void *)sa)->sin_addr.s_addr == htonl(INADDR_LOOPBACK)) loopback = 1;
			if (nw_endpoint_get_type(object) == nw_endpoint_type_host) named = 1;
			return true;
		});
		dispatch_semaphore_signal(done);
	});
	int timed_out = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10000000000LL)) != 0;
	printf("%s: answered %d some %d loopback %d name %d\n", label, !timed_out, count > 0, loopback, named);
	nw_resolver_cancel(r);
	printf("%s: cancelled %d\n", label, dispatch_semaphore_wait(gone, dispatch_time(DISPATCH_TIME_NOW, 5000000000LL)) == 0);
	nw_release(r);
}

int main(void) {
	struct sockaddr_in loop = v4("127.0.0.1", 80);
	nw_endpoint_t address = nw_endpoint_create_address((struct sockaddr *)&loop), host = nw_endpoint_create_host("localhost", "443");
	printf("address: type %d port %u\n", nw_endpoint_get_type(address), nw_endpoint_get_port(address));
	printf("host: type %d port %u name %s\n", nw_endpoint_get_type(host), nw_endpoint_get_port(host), nw_endpoint_get_hostname(host));

	nw_parameters_t parameters = nw_parameters_create();
	printf("required interface %u\n", nw_parameters_get_required_interface_index(parameters));
	nw_interface_t lo = nw_interface_create_with_index(if_nametoindex("lo0"));
	printf("lo0: type %d subtype %d\n", nw_interface_get_type(lo), nw_interface_get_subtype(lo));
	nw_parameters_require_interface(parameters, lo);
	nw_parameters_t copy = nw_parameters_copy(parameters);
	printf("required interface lo0 %d\n", nw_parameters_get_required_interface_index(copy) == if_nametoindex("lo0"));

	nw_parameters_t plain = nw_parameters_create();
	path_of("loopback", address, plain);
	resolve("localhost", host, plain);
	resolve("address", address, plain);
	nw_parameters_t ptr = nw_parameters_create();
	nw_parameters_set_resolve_ptr(ptr, true);
	resolve("ptr of 127.0.0.1", address, ptr);

	static const char *const addresses[] = { "192.0.2.33", "8.8.8.8", "10.1.2.3", "172.20.0.1", "192.168.1.1", "100.64.0.1", "127.0.0.1", "169.254.1.1",
	                                         "192.0.0.1", "192.88.99.1", "224.0.0.1", "255.255.255.255", "0.1.2.3", "198.51.100.1" };
	static const uint32_t lengths[] = { 12, 8, 7, 6, 5, 4, 3, 9 };
	for (size_t l = 0; l < sizeof(lengths) / sizeof(*lengths); l++)
		for (size_t a = 0; a < sizeof(addresses) / sizeof(*addresses); a++) {
			for (int well_known = 0; well_known < 2; well_known++) {
				nw_nat64_prefix_t prefix = { .length = lengths[l] };
				struct in_addr four;
				struct in6_addr from, six;
				char text[INET6_ADDRSTRLEN];
				if ((a > 2 && lengths[l] != 12) || (well_known && lengths[l] != 12)) continue;
				inet_pton(AF_INET6, well_known ? "64:ff9b::" : "2001:db8:122:344::", &from);
				memcpy(prefix.data, &from, sizeof(prefix.data));
				inet_pton(AF_INET, addresses[a], &four);
				int ok = nw_nat64_synthesize_v6(&prefix, &four, &six);
				printf("nat64 /%u %s%s: %d %s\n", lengths[l] * 8, addresses[a], well_known ? " well-known" : "", ok, ok ? inet_ntop(AF_INET6, &six, text, sizeof(text)) : "-");
			}
		}
	nw_release(copy);
	nw_release(lo);
	nw_release(address);
	nw_release(host);
	return 0;
}
