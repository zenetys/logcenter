--
-- Copyright(C) 2026 @ ZENETYS
-- License: MIT (http://opensource.org/licenses/MIT)
--
-- Module for mmlua scripts: local url = require('lib.url')
--
-- url.parse(s): URL or path into its parts, the same as the url.rb rulebase
-- followed by ruleset-parse-url for a valid URL. Returns a table with
-- scheme, username, password, domain, port (integer), path, query and
-- fragment, a missing or empty part being absent, or nil when s is not a
-- valid URL (port not a number from 0 to 65535, characters left after the
-- host or port), where url.rb would put the rest in the path.
--

local M = {}

-- characters of a username or password
local AUTH = "[%w%-._~%%!$&'()*+,;=]"
local USER_PASS_AT = '^(' .. AUTH .. '*):(' .. AUTH .. '*)@()'
local USER_AT = '^(' .. AUTH .. '+)@()'
local MAILTO_USER_AT = '^mailto:(' .. AUTH .. '+)@()'

-- The parts are read in place, each match anchored at position i: only the
-- returned parts are copied out of s.
function M.parse(s)
    local scheme, username, password, domain, port, path, query, fragment
    local i = 1

    if s:byte(1) ~= 47 then -- not a path alone: '/'
        -- scheme:// or mailto:user@
        local v, j = s:match('^([^:]+)://()')
        if v then
            scheme, i = v, j
        else
            v, j = s:match(MAILTO_USER_AT)
            if v then
                scheme, username, i = 'mailto', v, j
            end
        end

        -- user:password@, user:@, :password@, :@ or user@
        if not username and s:find('@', i, true) then
            local user, pass
            user, pass, j = s:match(USER_PASS_AT, i)
            if not user then
                user, j = s:match(USER_AT, i)
            end
            if user then
                if user ~= '' then username = user end
                if pass and pass ~= '' then password = pass end
                i = j
            end
        end

        -- [IPv6] or a name / IPv4 address
        if s:byte(i) == 91 then -- '['
            v, j = s:match('^%[([%x:]+)%]()', i)
        else
            v = nil
        end
        if not v then
            v, j = s:match('^([^:/?#]*)()', i)
        end
        if v ~= '' then domain = v end
        i = j

        -- :port
        if s:byte(i) == 58 then -- ':'
            v, j = s:match('^:(%d+)()', i)
            v = tonumber(v)
            if not v or v > 65535 then return nil end
            port, i = v, j
        end

        -- nothing else than path, query or fragment after the host
        local c = s:byte(i)
        if c and c ~= 47 and c ~= 63 and c ~= 35 then return nil end -- '/?#'
    end

    -- path?query#fragment
    local v, j = s:match('^([^?#]*)()', i)
    if v ~= '' then path = v end
    if s:byte(j) == 63 then -- '?'
        v, j = s:match('^%?([^#]*)()', j)
        if v ~= '' then query = v end
    end
    if j < #s then fragment = s:sub(j + 1) end -- after '#'

    return {
        scheme = scheme, username = username, password = password,
        domain = domain, port = port, path = path, query = query,
        fragment = fragment,
    }
end

return M
