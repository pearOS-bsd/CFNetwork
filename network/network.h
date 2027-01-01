// SPDX-License-Identifier: BSD-2-Clause
// The declarations of this part of libnetwork (network.c).  Enum values: Network.framework's public headers; the private ones as macOS's
// SystemConfiguration compares them (SystemConfiguration/framework/compat/nw/private.h declares the same).
#pragma once
#include <dispatch/dispatch.h>
#include <mach/message.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/socket.h>
#include <uuid/uuid.h>

typedef void *nw_object_t, *nw_endpoint_t, *nw_path_evaluator_t, *nw_path_t, *nw_resolver_t, *nw_array_t, *nw_parameters_t, *nw_interface_t;
typedef void *xpc_object_t;
typedef enum { nw_endpoint_type_invalid = 0, nw_endpoint_type_address = 1, nw_endpoint_type_host = 2, nw_endpoint_type_bonjour_service = 3, nw_endpoint_type_url = 4 } nw_endpoint_type_t;
typedef enum { nw_interface_type_other = 0, nw_interface_type_wifi = 1, nw_interface_type_cellular = 2, nw_interface_type_wired = 3, nw_interface_type_loopback = 4 } nw_interface_type_t;
typedef enum { nw_interface_subtype_other = 0, nw_interface_subtype_wifi_awdl = 1002 } nw_interface_subtype_t;
typedef enum { nw_path_status_invalid = 0, nw_path_status_satisfied = 1, nw_path_status_unsatisfied = 2, nw_path_status_satisfiable = 3 } nw_path_status_t;
typedef enum { nw_resolver_status_invalid = 0, nw_resolver_status_in_progress = 1, nw_resolver_status_complete = 2 } nw_resolver_status_t;
typedef void (^nw_resolver_update_block_t)(nw_resolver_status_t status, nw_array_t endpoints);
typedef struct { uint32_t length; uint8_t data[12]; } nw_nat64_prefix_t;	// length in bytes (/96 is 12); macOS's layout
typedef uint32_t sae_connid_t;
typedef struct conninfo { uint32_t ci_flags; uint32_t ci_ifindex; struct sockaddr *ci_src; struct sockaddr *ci_dst; int ci_error; uint32_t ci_aux_type; void *ci_aux_data; } conninfo_t;

#define NW __attribute__((visibility("default")))
NW void *nw_retain(void *object);
NW void nw_release(void *object);
NW size_t nw_array_get_count(nw_array_t array);
NW bool nw_array_apply(nw_array_t array, bool (^applier)(size_t index, nw_object_t object));
NW nw_endpoint_t nw_endpoint_create_address(const struct sockaddr *address);
NW nw_endpoint_t nw_endpoint_create_host(const char *hostname, const char *port);
NW nw_endpoint_type_t nw_endpoint_get_type(nw_endpoint_t endpoint);
NW const struct sockaddr *nw_endpoint_get_address(nw_endpoint_t endpoint);
NW const char *nw_endpoint_get_hostname(nw_endpoint_t endpoint);
NW uint16_t nw_endpoint_get_port(nw_endpoint_t endpoint);
NW nw_interface_t nw_interface_create_with_index(unsigned int index);
NW nw_interface_type_t nw_interface_get_type(nw_interface_t interface);
NW nw_interface_subtype_t nw_interface_get_subtype(nw_interface_t interface);
NW nw_parameters_t nw_parameters_create(void);
NW nw_parameters_t nw_parameters_copy(nw_parameters_t parameters);
NW void nw_parameters_require_interface(nw_parameters_t parameters, nw_interface_t interface);
NW uint32_t nw_parameters_get_required_interface_index(nw_parameters_t parameters);
NW void nw_parameters_set_required_address_family(nw_parameters_t parameters, sa_family_t family);
NW void nw_parameters_set_local_address(nw_parameters_t parameters, nw_endpoint_t local_address);
NW void nw_parameters_set_resolve_ptr(nw_parameters_t parameters, bool resolve_ptr);
NW void nw_parameters_set_source_application(nw_parameters_t parameters, audit_token_t token);
NW void nw_parameters_set_source_application_by_bundle_id(nw_parameters_t parameters, const char *bundle_id);
NW nw_path_evaluator_t nw_path_create_default_evaluator(void);
NW nw_path_evaluator_t nw_path_create_evaluator_for_endpoint(nw_endpoint_t endpoint, nw_parameters_t parameters);
NW nw_path_t nw_path_evaluator_copy_path(nw_path_evaluator_t evaluator);
NW bool nw_path_evaluator_set_update_handler(nw_path_evaluator_t evaluator, dispatch_queue_t queue, void (^handler)(nw_path_t path));
NW void nw_path_evaluator_set_cancel_handler(nw_path_evaluator_t evaluator, dispatch_block_t handler);
NW void nw_path_evaluator_cancel(nw_path_evaluator_t evaluator);
NW nw_path_status_t nw_path_get_status(nw_path_t path);
NW uint32_t nw_path_get_interface_index(nw_path_t path);
NW bool nw_path_is_direct(nw_path_t path);
NW bool nw_path_is_local(nw_path_t path);
NW bool nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type);
NW nw_endpoint_t nw_path_copy_endpoint(nw_path_t path);
NW nw_interface_t nw_path_copy_interface(nw_path_t path);
NW nw_parameters_t nw_path_copy_derived_parameters(nw_path_t path);
NW xpc_object_t nw_path_copy_netagent_dictionary(nw_path_t path);
NW bool nw_path_get_vpn_config_id(nw_path_t path, uuid_t *config_id);
NW nw_resolver_t nw_resolver_create_with_endpoint(nw_endpoint_t endpoint, nw_parameters_t parameters);
NW nw_resolver_t nw_resolver_create_with_path(nw_path_t path);
NW bool nw_resolver_set_update_handler(nw_resolver_t resolver, dispatch_queue_t queue, nw_resolver_update_block_t handler);
NW void nw_resolver_set_cancel_handler(nw_resolver_t resolver, dispatch_block_t handler);
NW void nw_resolver_cancel(nw_resolver_t resolver);
NW int32_t nw_nat64_copy_prefixes(uint32_t *interface_index, nw_nat64_prefix_t **prefixes);
NW bool nw_nat64_synthesize_v6(const nw_nat64_prefix_t *prefix, const struct in_addr *ipv4, struct in6_addr *ipv6);
NW int copyconninfo(int s, sae_connid_t cid, conninfo_t **info);
NW void freeconninfo(conninfo_t *info);
