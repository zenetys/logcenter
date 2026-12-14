--
-- Copyright(C) 2026 @ ZENETYS
-- License: MIT (http://opensource.org/licenses/MIT)
--
-- Module for mmlua scripts: local body = require('lib.http-body')
--
-- body.content(data, content_type): HTTP body for the ECS fields
-- http.request.body.content and http.response.body.content. Returns nil
-- when data is nil, empty or blank. Otherwise data is cut at MAX_LEN bytes
-- without splitting a UTF-8 character, made valid UTF-8 (bytes that are
-- not are taken as Latin-1) and, for a form (x-www-form-urlencoded), the
-- value of password= is hidden. A cut body ends with '<truncated>'.
--

local M = {}

local MAX_LEN = 512

local function latin1(c)
    return utf8.char(c:byte())
end

-- The checks after the cut only read MAX_LEN bytes, whatever the size of
-- the body: a password after the cut is gone anyway. The mark is added
-- last, so that hiding a password cut short does not remove it.
function M.content(data, content_type)
    if not data or not data:find('%S') then
        return nil
    end
    local cut = #data > MAX_LEN
    if cut then
        -- drop the UTF-8 character that the cut may split
        data = data:sub(1, MAX_LEN):gsub('[\192-\255][\128-\191]*$', '')
    end
    if not utf8.len(data) then
        data = data:gsub('[\128-\255]', latin1)
    end
    if content_type and content_type:find('/x-www-form-urlencoded', 1, true) then
        data = ('&' .. data):gsub('(&[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]=)[^&]+',
            '%1removed_by_parser'):sub(2)
    end
    if cut then
        data = data .. '<truncated>'
    end
    return data
end

return M
