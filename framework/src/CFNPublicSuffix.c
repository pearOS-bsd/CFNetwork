/*
 * _CFHostGetTopLevelDomain and the two "is this domain a top level" questions, over the public suffix list (publicsuffix.org, MPL 2.0; shipped
 * unmodified as Resources/public_suffix_list.dat).  Ours, BSD-2-Clause.  Behaviour: macOS 26.7.2 (urltest/cfnettest section "suffix").
 * GetTopLevelDomain: the name as given (lower case ASCII, no trailing dot), nothing for a top level the list does not name; privateToo counts the
 * registry-like domains of companies.  IsDomainTopLevel: any case, dots around it and non-ASCII labels are allowed.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <ctype.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { PLAIN = 1, WILD = 2, EXCEPT = 4, PRIVATE = 8 };
struct rule { char *name; int flags; };
static struct rule *rules;
static size_t count, room;

/* RFC 3492: the ASCII form of one label */
static char digit(unsigned d) { return (char)(d < 26 ? 'a' + d : '0' + d - 26); }

static void punycode(const uint32_t *in, size_t n, char *out, size_t size)
{
	size_t o = 4, h = 0;
	memcpy(out, "xn--", 4);
	for (size_t i = 0; i < n; i++)
		if (in[i] < 128 && o + 1 < size)
			out[o++] = (char)in[i], h++;
	size_t b = h;
	if (b && o + 1 < size)
		out[o++] = '-';
	uint32_t code = 128, delta = 0, bias = 72;
	while (h < n) {
		uint32_t next = UINT32_MAX;
		for (size_t i = 0; i < n; i++)
			if (in[i] >= code && in[i] < next)
				next = in[i];
		delta += (next - code) * (uint32_t)(h + 1);
		code = next;
		for (size_t i = 0; i < n; i++) {
			if (in[i] < code)
				delta++;
			if (in[i] != code)
				continue;
			uint32_t q = delta;
			for (uint32_t k = 36; ; k += 36) {
				uint32_t t = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias;
				if (q < t || o + 1 >= size)
					break;
				out[o++] = digit(t + (q - t) % (36 - t));
				q = (q - t) / (36 - t);
			}
			if (o + 1 < size)
				out[o++] = digit(q);
			delta /= h == b ? 700 : 2;
			delta += delta / (uint32_t)(h + 1);
			uint32_t k = 0;
			while (delta > 455) {
				delta /= 35;
				k += 36;
			}
			bias = k + 36 * delta / (delta + 38);
			delta = 0;
			h++;
		}
		delta++;
		code++;
	}
	out[o] = 0;
}

/* a name of the list (UTF-8) as the DNS writes it */
static void ascii(const char *name, char *out, size_t size)
{
	size_t o = 0;
	while (*name && o + 1 < size) {
		uint32_t label[64];
		size_t n = 0;
		int high = 0;
		while (*name && *name != '.') {
			unsigned char c = (unsigned char)*name++;
			uint32_t v = c;
			int more = c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : c >= 0xc0 ? 1 : 0;
			if (more)
				v = c & (0x3f >> more);
			while (more-- && *name)
				v = v << 6 | (*name++ & 0x3f);
			high |= v >= 128;
			if (n < 64)
				label[n++] = v;
		}
		char part[256];
		if (high)
			punycode(label, n, part, sizeof(part));
		else {
			for (size_t i = 0; i < n; i++)
				part[i] = (char)label[i];
			part[n] = 0;
		}
		o += (size_t)snprintf(out + o, size - o, "%s%s", part, *name == '.' ? "." : "");
		if (*name == '.')
			name++;
	}
}

static void add(const char *name, int flags)
{
	if (count == room) {
		room = room ? room * 2 : 16384;
		rules = realloc(rules, room * sizeof(*rules));
	}
	rules[count].name = strdup(name);
	rules[count++].flags = flags;
}

static int order(const void *a, const void *b) { return strcmp(((const struct rule *)a)->name, ((const struct rule *)b)->name); }

static void load(void)
{
	Dl_info image;
	char path[2048], line[1024], name[1024];
	if (!dladdr((const void *)load, &image) || !image.dli_fname)
		return;
	const char *slash = strrchr(image.dli_fname, '/');
	snprintf(path, sizeof(path), "%.*s/Resources/public_suffix_list.dat", slash ? (int)(slash - image.dli_fname) : 1, slash ? image.dli_fname : ".");
	FILE *f = fopen(path, "r");
	if (!f)
		return;
	int private = 0;
	while (fgets(line, sizeof(line), f)) {
		if (strstr(line, "===BEGIN PRIVATE DOMAINS==="))
			private = PRIVATE;
		line[strcspn(line, " \t\r\n")] = 0;
		if (!line[0] || line[0] == '/')
			continue;
		const char *p = line;
		int flags = PLAIN | private;
		if (*p == '!')
			flags = EXCEPT | private, p++;
		else if (p[0] == '*' && p[1] == '.')
			flags = WILD | private, p += 2;
		ascii(p, name, sizeof(name));
		add(name, flags);
	}
	fclose(f);
	qsort(rules, count, sizeof(*rules), order);
}

/* the flags of every rule of one name */
static int flagsOf(const char *name, int privateToo)
{
	struct rule key = { (char *)name, 0 }, *r = count ? bsearch(&key, rules, count, sizeof(*rules), order) : NULL;
	if (!r)
		return 0;
	while (r > rules && !strcmp(r[-1].name, name))
		r--;
	int flags = 0;
	for (; r < rules + count && !strcmp(r->name, name); r++)
		if (privateToo || !(r->flags & PRIVATE))
			flags |= r->flags & (PLAIN | WILD | EXCEPT);
	return flags;
}

/* where the public suffix of name begins, or NULL */
static const char *suffix(const char *name, int privateToo)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{ load(); });
	const char *previous = NULL;	/* the label before the one looked at */
	for (const char *p = name; p && *p; ) {
		const char *dot = strchr(p, '.');
		int flags = flagsOf(p, privateToo);
		if (flags & EXCEPT)
			return dot ? dot + 1 : p;
		if (flags & WILD && previous)
			return previous;
		if (flags & (PLAIN | WILD))
			return p;
		previous = p;
		p = dot ? dot + 1 : NULL;
	}
	return NULL;
}

const char *_CFHostGetTopLevelDomain(const char *name, size_t length, Boolean privateToo)
{
	if (!name || !length || length > 1000)
		return NULL;
	char copy[1001];
	memcpy(copy, name, length);
	copy[length] = 0;
	const char *s = suffix(copy, privateToo);
	return s ? name + (s - copy) : NULL;
}

static Boolean topLevel(CFStringRef domain, int privateToo)
{
	char text[1024], name[1024];
	if (!domain || !CFStringGetCString(domain, text, sizeof(text), kCFStringEncodingUTF8))
		return false;
	ascii(text, name, sizeof(name));
	for (char *p = name; *p; p++)
		*p = (char)tolower((unsigned char)*p);
	char *p = name;
	while (*p == '.')
		p++;
	for (size_t n = strlen(p); n && p[n - 1] == '.'; )
		p[--n] = 0;
	return *p && suffix(p, privateToo) == p;
}

Boolean _CFHostIsDomainTopLevel(CFStringRef domain) { return topLevel(domain, 1); }
Boolean _CFHostIsDomainTopLevelForCertificatePolicy(CFStringRef domain) { return topLevel(domain, 0); }
