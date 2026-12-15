--
-- Copyright(C) 2026 @ ZENETYS
-- License: MIT (http://opensource.org/licenses/MIT)
--
-- Request and response bodies of a Coraza audit log, parsed in $!coraza,
-- moved to the ECS fields after the cleanup of the http-body lib.
--

local body = require('lib.http-body')

return function()
    local req = rs.get('$!coraza!transaction!request!body')
    if req then
        local ctype = rs.get('$!coraza!transaction!request!headers!content-type')
        rs.set('$!http.request.body.content', body.content(req, ctype and ctype[1]))
        rs.unset('$!coraza!transaction!request!body')
    end

    local res = rs.get('$!coraza!transaction!response!body')
    if res then
        rs.set('$!http.response.body.content', body.content(res))
        rs.unset('$!coraza!transaction!response!body')
    end
end
