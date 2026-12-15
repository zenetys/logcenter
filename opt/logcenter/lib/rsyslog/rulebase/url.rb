version=2

##
## Copyright(C) 2024 @ ZENETYS
## License: MIT (http://opensource.org/licenses/MIT)
##

# URL, or path starting with '/', into scheme, username, password, domain,
# port, path, query and fragment. Domain, path, query and fragment can be
# empty: remove them after the call.
#
# Some invalid URLs match too, the rest going to the path: with a port
# out of range or other characters after the host, liblognorm backtracks
# to the line without port, so http://www.acme.com:65536/ gives path
# ":65536/". No type can require the first character of the path and
# keep it in the value: after the call, reject a path that is not empty
# and does not start with '/'.
#
# The forms of the start (scheme, user, password) are rule lines:
# liblognorm merges their common prefixes and backtracks between them.
# The end (host, port, path, query, fragment) is made of types, whose
# lines are tried in order, with no backtracking once one matched.
# Lower priorities are tried first: mailto, scheme, then user and
# password, then the host alone.

# [IPv6] or a domain name / IPv4 address
type=@host:%[
    { "type": "literal", "text": "[", "priority": 1 },
    {
        "type": "string",
        "name": "domain",
        "matching.mode": "lazy",
        "quoting.mode": "none",
        "quoting.escape.mode": "none",
        "matching.permitted": [
            { "class": "hexdigit" },
            { "chars": ":" }
        ]
    },
    { "type": "literal", "text": "]" }
]%
type=@host:%{ "type": "char-sep", "name": "domain", "extradata": ":/?#", "priority": 2 }%

# path, path?query, path?query#fragment, path#fragment (path may be empty)
type=@tail:%{ "type": "char-sep", "name": "path", "extradata": "?#" }%
type=@tail:%[
    { "type": "char-sep", "name": "path", "extradata": "?#" },
    { "type": "literal", "text": "?" },
    { "type": "char-sep", "name": "query", "extradata": "#" }
]%
type=@tail:%[
    { "type": "char-sep", "name": "path", "extradata": "?#" },
    { "type": "literal", "text": "?" },
    { "type": "char-sep", "name": "query", "extradata": "#" },
    { "type": "literal", "text": "#" },
    { "type": "rest", "name": "fragment" }
]%
type=@tail:%[
    { "type": "char-sep", "name": "path", "extradata": "?#" },
    { "type": "literal", "text": "#" },
    { "type": "rest", "name": "fragment" }
]%

# host, host:port, each followed by the tail
type=@hostport:%[
    { "type": "@host", "name": "." },
    { "type": "@tail", "name": ".", "priority": 40000 }
]%
type=@hostport:%[
    { "type": "@host", "name": "." },
    { "type": "literal", "text": ":" },
    { "type": "number", "name": "port", "format": "number", "maxval": 65535 },
    { "type": "@tail", "name": ".", "priority": 40000 }
]%

type=@auth:%{
    "type": "string",
    "name": "..",
    "matching.mode": "lazy",
    "quoting.mode": "none",
    "quoting.escape.mode": "none",
    "matching.permitted": [
        { "class": "alnum" },
        { "chars": "-._~%%!$&'()*+,;=" }
    ]
}%

type=@scheme:%[
    { "type": "char-to", "name": "scheme", "extradata": ":" },
    { "type": "literal", "text": "://" }
]%

# without scheme: host, user@, user:@, user:password@, :@, :password@
rule=:%{ "type": "@hostport", "name": ".", "priority": 40000 }%
rule=:%[
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": ":@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": ":" },
    { "type": "@auth", "name": "password", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "literal", "text": ":@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "literal", "text": ":" },
    { "type": "@auth", "name": "password", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%

# mailto:user@acme.com
rule=:%[
    { "type": "literal", "text": "mailto", "name": "scheme", "priority": 5 },
    { "type": "literal", "text": ":" },
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%

# with scheme: the same forms after scheme://
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": ":@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "@auth", "name": "username", "priority": 20 },
    { "type": "literal", "text": ":" },
    { "type": "@auth", "name": "password", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "literal", "text": ":@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%
rule=:%[
    { "type": "@scheme", "name": ".", "priority": 10 },
    { "type": "literal", "text": ":" },
    { "type": "@auth", "name": "password", "priority": 20 },
    { "type": "literal", "text": "@" },
    { "type": "@hostport", "name": ".", "priority": 40000 }
]%

# a rule ending with ]% must not be the last line of the file
