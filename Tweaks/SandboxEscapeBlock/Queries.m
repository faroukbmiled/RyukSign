//
//  Queries.m
//  RyukSign
//
//  Created by Ryuk
//
//  bad_query: container query domains that climb out
//

#include "Guard.h"

#include <stdbool.h>
#include <string.h>

RSB_PRIVATE void container_query_operation_set_part_domain(void *query, const char *domain);

static bool RSBDomainClimbs(const char *domain) {
	if (domain[0] == '/') return true;
	for (const char *dots = domain; (dots = strstr(dots, "..")); dots += 2) {
		bool starts = dots == domain || dots[-1] == '/';
		bool ends = dots[2] == '/' || dots[2] == '\0';
		if (starts && ends) return true;
	}
	return false;
}

static void RSBSetPartDomain(void *query, const char *domain) {
	if (domain && RSBDomainClimbs(domain)) {
		RSBLog("dropped part domain %{public}s", domain);
		return;
	}
	container_query_operation_set_part_domain(query, domain);
}

DYLD_INTERPOSE(RSBSetPartDomain, container_query_operation_set_part_domain)
