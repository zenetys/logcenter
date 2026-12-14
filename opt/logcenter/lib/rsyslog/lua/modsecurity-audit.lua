--
-- Copyright(C) 2026 @ ZENETYS
-- License: MIT (http://opensource.org/licenses/MIT)
--
-- ModSecurity audit log entry in native format, read from $.msg: gzip +
-- base64 (decoded with lua-socket and lua-zlib, found through luacpath)
-- or clear text. The output follows the coraza-audit parser: ECS fields,
-- and in modsecurity.* only the data without an ECS field.
--

local unb64 = require('mime.core').unb64
local zlib = require('zlib')
local body = require('lib.http-body')
local url = require('lib.url')

local SEVERITY_NUM = {
    EMERGENCY = 0, ALERT = 1, CRITICAL = 2, ERROR = 3,
    WARNING = 4, NOTICE = 5, INFO = 6, DEBUG = 7,
}

-- same names as lookup-syslog-severity-num2name
local SEVERITY_NAME = {
    [0] = 'emerg', 'alert', 'crit', 'err', 'warning', 'notice', 'info', 'debug',
}

local MONTH_NUM = {
    Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
    Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12,
}

-- keys kept from the [key "value"] list of a Message line
local MESSAGE_KEYS = {
    file = 'string', line = 'number', id = 'number', rev = 'string',
    msg = 'string', data = 'string', severity = 'severity', ver = 'string',
    maturity = 'number', accuracy = 'number', tag = 'tags',
}

-- set a field, unless its value is missing or empty
local function set(name, value)
    if value ~= nil and value ~= '' then
        rs.set(name, value)
    end
end

local function is_loopback(ip)
    return ip == '::1' or ip:sub(1, 4) == '127.'
end

-- [14/Dec/2026:12:41:26 +0100] 5C5C7E35:9440_C0A8047E:01BB_6B1FD5E6_1C966D:381B 127.0.0.1 80 127.0.0.1 80
local function parse_section_a(data, ctx)
    local ts, id, rest = data:match('^%[([^%]]+)%] (%S+) ?(.*)')
    if not ts then
        return
    end
    local d, mon, y, h, mi, s, tzh, tzm = ts:match(
        '^(%d+)/(%a+)/(%d+):(%d+):(%d+):(%d+) ([+-]%d%d)(%d%d)$')
    if d and MONTH_NUM[mon] then
        rs.set('$!@timestamp', string.format('%s-%02d-%sT%s:%s:%s%s:%s',
            y, MONTH_NUM[mon], d, h, mi, s, tzh, tzm))
    end
    rs.set('$!http.request.id', id)

    -- the SPOA only sees haproxy on the loopback
    local cip, cport, hip, hport = rest:match('^(%S+) (%d+) (%S+) (%d+)')
    if cip then
        ctx.host_port = tonumber(hport)
        if not is_loopback(cip) then
            ctx.client_ip, ctx.client_port = cip, tonumber(cport)
        end
        if not is_loopback(hip) then
            rs.set('$!destination.ip', hip)
            rs.set('$!destination.port', ctx.host_port)
        end
    end
end

-- POST /owa/service.svc?action=SubscribeToNotification 2.0
-- host: webmail.example.com
-- user-agent: Mozilla/5.0 (Linux; Android 10; K)
-- x-forwarded-for: 192.0.2.10
local function parse_section_b(data, ctx)
    local method, uri, protocol = data:match('^(%S+) (%S+) (%S+)')
    if method then
        rs.set('$!http.request.method', method)
        -- nginx logs the version alone, e.g. 2.0
        ctx.version = protocol:match('^HTTP/(.*)') or protocol
        rs.set('$!http.version', ctx.version)
    end

    local headers = {}
    for line in data:gmatch('\n([^\n]+)') do
        local key, value = line:match('^([^:]+): ?(.*)$')
        if key then
            key = key:lower()
            if key == 'authorization' then
                value = 'Basic YXV0aDpyZW1vdmVkX2J5X3BhcnNlcg=='
            end
            headers[key] = headers[key] or {}
            table.insert(headers[key], value)
        end
    end
    if next(headers) then
        rs.set('$!modsecurity.transaction.request.headers', headers)
    end
    ctx.headers = headers

    local host = headers.host and headers.host[1]
    if method and host then
        -- https is only a guess
        local https = ctx.host_port == 443 or host:find(':443$') or ctx.version:find('^2')
        local full = (https and 'https' or 'http') .. '://' .. host:lower() .. uri
        rs.set('$!url.full', full)
        -- an invalid URL keeps only url.full
        set('$!url', url.parse(full))
    end
    local length = tonumber(headers['content-length'] and headers['content-length'][1])
    if length and length > 0 then
        rs.set('$!http.request.body.bytes', length)
    end
    set('$!user_agent.original', headers['user-agent'] and headers['user-agent'][1])
    -- behind the SPOA, the client is in X-Forwarded-For
    ctx.forwarded_ip = headers['x-forwarded-for'] and headers['x-forwarded-for'][1]:match('^[%x.:]+')
end

-- HTTP/1.1 500 Internal Server Error
local function parse_section_f(data)
    local status = tonumber(data:match('^%S+ (%d+)'))
    if status and status > 0 then
        rs.set('$!http.response.status_code', status)
    end
end

-- Access denied with code 403 (phase 2). Pattern match "\\bonload\\b" at ARGS:email. [file "/etc/modsecurity/rules/xss.conf"] [line "188"] [id "958413"] [msg "Cross-site Scripting (XSS) Attack"] [severity "CRITICAL"] [tag "OWASP_CRS/WEB_ATTACK/XSS"]
-- Returns the message and its text before the [key "value"] list.
local function parse_message(text)
    local data = {}
    -- the [key "value"] list starts at the first known key, anywhere
    local line = ' ' .. text
    local pos
    for p, key in line:gmatch('() %[(%w+) "') do
        if MESSAGE_KEYS[key] then
            pos = p
            break
        end
    end
    local head = pos and text:sub(1, pos - 2) or text
    while pos do
        local key, value_start = line:match('^ %[(%w+) "()', pos)
        if not key then
            break
        end
        -- the value ends at the first unescaped '"]'
        local i, value_end = value_start, nil
        repeat
            i = line:find('["\\]', i)
            if not i then
                break
            elseif line:byte(i) == 92 then -- backslash
                i = i + 2
            elseif line:byte(i + 1) == 93 then -- ']'
                value_end = i
            else
                i = i + 1
            end
        until value_end
        if not value_end then
            break
        end
        local value = line:sub(value_start, value_end - 1):gsub('\\(.)', '%1')
        local kind = MESSAGE_KEYS[key]
        if kind == 'number' then
            data[key] = tonumber(value) or value
        elseif kind == 'severity' then
            -- a name in ModSecurity 2, a number in ModSecurity 3
            data.severity = tonumber(value) or SEVERITY_NUM[value:upper()]
        elseif kind == 'tags' then
            data.tags = data.tags or {}
            table.insert(data.tags, value)
        elseif kind then
            data[key] = value
        end
        pos = value_end + 2
    end
    return { message = data.msg, error_message = text, data = data }, head
end

-- SecRule "REQUEST_HEADERS:User-Agent" "@pm ..." "id:913100,phase:2,block,msg:'Found User-Agent associated with security scanner'"
local function parse_section_k(data)
    local rules = {}
    for line in data:gmatch('[^\n]+') do
        local id = line:match('[^%w_]id:(%d+)')
        if id then
            rules[tonumber(id)] = line
        end
    end
    return rules
end

-- Message: Warning. Pattern match "^/owa/" at REQUEST_FILENAME. [file "/etc/modsecurity/rules/owa.conf"] [line "80"] [id "39128"]
-- Action: Intercepted (phase 2)
-- Stopwatch2: 1797256398000650 657152; combined=6476, p1=56, p2=6347, p3=0, p4=0, p5=73, sr=212, sw=0, l=0, gc=0
-- Producer: ModSecurity for nginx (STABLE)/2.9.3 (http://www.modsecurity.org/); OWASP_CRS/2.2.6.
-- WAF: ModSecurity for Apache/2.5.13 (http://www.modsecurity.org/); 201107251315.
-- Engine-Mode: "ENABLED"
local function parse_section_h(data, ctx, rules)
    local messages = {}
    for line in data:gmatch('[^\n]+') do
        local key, value = line:match('^([^:]+): (.*)$')
        if key == 'Message' then
            local m, head = parse_message(value)
            m.data.raw = rules[m.data.id]
            messages[#messages + 1] = m
            -- the engine writes "Access denied ..." for the rule that blocks
            if not ctx.denied and head:find('^Access denied') then
                ctx.denied, ctx.denied_text = m.data, head
            end
        elseif key == 'Action' then
            ctx.interrupted = value:find('^Intercepted') ~= nil
        elseif key == 'Stopwatch2' then
            rs.set('$!modsecurity.transaction.producer.stopwatch', value)
        elseif key == 'Engine-Mode' then
            set('$!modsecurity.transaction.producer.rule_engine', (value:gsub('"', '')))
        elseif key == 'Producer' or key == 'WAF' then
            -- the engine first, then the rule sets
            local rulesets = {}
            for name in value:gsub('%.$', ''):gmatch('; ([^;]+)') do
                rulesets[#rulesets + 1] = name
            end
            if #rulesets > 0 then
                rs.set('$!modsecurity.transaction.producer.rulesets', rulesets)
            end
        end
    end
    if #messages > 0 then
        rs.set('$!modsecurity.messages', messages)
    end
    return messages
end

-- ECS event fields, as the coraza-audit parser, and rule fields
local function set_event(messages, ctx)
    -- highest defined severity of all the rules (0 is the highest)
    local severity
    for _, m in ipairs(messages) do
        local s = m.data.severity
        if s and s >= 0 and s < (severity or 8) then
            severity = s
        end
    end

    if #messages > 0 then
        rs.set('$!event.kind', 'alert')
        rs.set('$!event.category', 'intrusion_detection,web')
        -- rule.* and message: only the rule that blocked the transaction;
        -- all the rules are in modsecurity.messages
        local d = ctx.interrupted and ctx.denied
        if d then
            set('$!rule.id', d.id and tostring(d.id))
            set('$!rule.name', d.msg)
            set('$!rule.ruleset', d.ver)
            set('$!message', ctx.denied_text)
        end
        if severity then
            rs.set('$!event.severity', severity)
            rs.set('$!log.level', SEVERITY_NAME[severity])
        end
    else
        rs.set('$!event.kind', 'event')
        rs.set('$!event.category', 'web')
    end

    if ctx.interrupted then
        rs.set('$!event.type', 'access,denied')
        rs.set('$!event.outcome', 'failure')
    else
        rs.set('$!event.type', 'access,allowed')
        rs.set('$!event.outcome', 'success')
    end
end

-- the function mmlua calls for each message
return function()
    local audit = rs.get('$.msg') or ''
    if audit:sub(1, 4) == 'H4sI' then
        local ok, text, eof = pcall(zlib.inflate(31), unb64(audit) or '')
        if not ok or not eof then
            local why = ok and 'truncated data' or tostring(text)
            rs.set('$!error.message', 'modsecurity audit: gzip decode failed: ' .. why)
            return false
        end
        -- a NUL would cut the field that holds it at the JSON output
        audit = text:gsub('\0', '')
    end
    -- not UTF-8: take it as Latin-1
    if not utf8.len(audit) then
        audit = audit:gsub('[\128-\255]', function(c) return utf8.char(c:byte()) end)
    end
    local boundary = audit:match('^%-%-(%x+)%-A%-%-\n')
    if not boundary then
        rs.set('$!error.message', 'modsecurity audit: no section A')
        return false
    end

    -- each section ends with an empty line before the next marker
    local sections = {}
    local marker = '%-%-' .. boundary .. '%-(%u)%-%-\n?'
    local name, start = audit:match('^' .. marker .. '()')
    while name do
        local next_pos, next_name, next_start = audit:match('()' .. marker .. '()', start)
        sections[name] = audit:sub(start, (next_pos or #audit + 1) - 2)
        name, start = next_name, next_start
    end

    local ctx = { headers = {} }
    local messages = {}
    parse_section_a(sections.A, ctx)
    if sections.B then parse_section_b(sections.B, ctx) end
    -- X-Forwarded-For replaces the client of section A, without its port
    if ctx.forwarded_ip and ctx.forwarded_ip ~= '' then
        rs.set('$!source.ip', ctx.forwarded_ip)
    elseif ctx.client_ip then
        rs.set('$!source.ip', ctx.client_ip)
        rs.set('$!source.port', ctx.client_port)
    end
    -- section I is section C without the uploaded files; a body ends with
    -- a newline
    local req = sections.C or sections.I
    if req then
        local ctype = ctx.headers['content-type']
        req = req:gsub('\n$', '')
        set('$!http.request.body.content', body.content(req, ctype and ctype[1]))
    end
    if sections.E then
        local res = sections.E:gsub('\n$', '')
        set('$!http.response.body.content', body.content(res))
    end
    if sections.F then parse_section_f(sections.F) end
    local rules = sections.K and parse_section_k(sections.K) or {}
    if sections.H then messages = parse_section_h(sections.H, ctx, rules) end
    set_event(messages, ctx)
    return true
end
