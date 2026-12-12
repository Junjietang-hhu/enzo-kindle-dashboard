-- Read-only CalDAV client for the Kindle's built-in Lua and curl.
-- Credentials live in a separate local curl config, never in this file.
local M = {}

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

local function write(path, data)
    local file = assert(io.open(path, "wb"))
    file:write(data)
    file:close()
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function utf8(code)
    if code < 128 then return string.char(code) end
    if code < 2048 then
        return string.char(192 + math.floor(code / 64), 128 + code % 64)
    end
    if code < 65536 then
        return string.char(224 + math.floor(code / 4096),
            128 + math.floor(code / 64) % 64, 128 + code % 64)
    end
    return string.char(240 + math.floor(code / 262144),
        128 + math.floor(code / 4096) % 64,
        128 + math.floor(code / 64) % 64, 128 + code % 64)
end

local function xml_unescape(value)
    value = value:gsub("&#x([%da-fA-F]+);", function(n) return utf8(tonumber(n, 16)) end)
    value = value:gsub("&#(%d+);", function(n) return utf8(tonumber(n)) end)
    local entities = {amp = "&", lt = "<", gt = ">", quot = '"', apos = "'"}
    return value:gsub("&(%a+);", function(n) return entities[n] or "&" .. n .. ";" end)
end

local function xml_escape(value)
    return value:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
end

local function curl_report(config, body, suffix)
    local root = config.work_dir
    local input, output, status, errors =
        root .. "/request-" .. suffix .. ".xml",
        root .. "/response-" .. suffix .. ".xml",
        root .. "/status-" .. suffix .. ".txt",
        root .. "/error-" .. suffix .. ".txt"
    write(input, body)
    local command = "curl --config " .. quote(config.auth_file)
        .. " --silent --show-error --location --connect-timeout 5 --max-time 30"
        .. " --request REPORT --header 'Depth: 1'"
        .. " --header 'Content-Type: application/xml; charset=utf-8'"
        .. " --data-binary @" .. quote(input)
        .. " --output " .. quote(output)
        .. " --write-out '%{http_code}' " .. quote(config.calendar_url)
        .. " > " .. quote(status) .. " 2> " .. quote(errors)
    os.execute(command)
    local code = (read(status) or ""):match("%d%d%d")
    if code ~= "207" then return nil, "CalDAV HTTP " .. (code or "000") end
    return read(output)
end

local function query_xml(first, last)
    return '<?xml version="1.0" encoding="utf-8"?>'
        .. '<C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
        .. '<D:prop><D:getetag/></D:prop><C:filter>'
        .. '<C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT">'
        .. '<C:time-range start="' .. first .. 'T000000Z" end="' .. last .. 'T000000Z"/>'
        .. '</C:comp-filter></C:comp-filter></C:filter></C:calendar-query>'
end

local function multiget_xml(hrefs, first, last)
    local parts = {
        '<?xml version="1.0" encoding="utf-8"?>',
        '<C:calendar-multiget xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">',
        '<D:prop><C:calendar-data><C:expand start="' .. first
            .. 'T000000Z" end="' .. last .. 'T000000Z"/></C:calendar-data>'
            .. '<D:getetag/></D:prop>',
    }
    for _, href in ipairs(hrefs) do
        parts[#parts + 1] = "<D:href>" .. xml_escape(href) .. "</D:href>"
    end
    parts[#parts + 1] = "</C:calendar-multiget>"
    return table.concat(parts)
end

local function field(lines, key)
    for _, line in ipairs(lines) do
        local left, right = line:match("^([^:]+):(.*)$")
        if left and left:match("^" .. key .. "[;]*") then return left, right end
    end
    return nil, nil
end

local function event_time(left, value)
    if not value then return nil end
    local year, month, day, hour, minute, second = value:match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)")
    if year then
        local stamp = os.time({year = tonumber(year), month = tonumber(month), day = tonumber(day),
            hour = tonumber(hour), min = tonumber(minute), sec = tonumber(second)})
        if value:sub(-1) == "Z" then
            -- Kindle timezone is Asia/Shanghai. Convert UTC wall time to local time.
            stamp = stamp + 8 * 3600
        end
        return stamp, false
    end
    year, month, day = value:match("^(%d%d%d%d)(%d%d)(%d%d)$")
    if year then
        return os.time({year = tonumber(year), month = tonumber(month), day = tonumber(day),
            hour = 0, min = 0, sec = 0}), true
    end
    return nil
end

local function ics_unescape(value)
    return value:gsub("\\[nN]", " "):gsub("\\,", ",")
        :gsub("\\;", ";"):gsub("\\\\", "\\")
end

local function parse_ics(data, events)
    data = data:gsub("\r\n", "\n"):gsub("\r", "\n")
    data = data:gsub("\n[ \t]", "")
    for block in data:gmatch("BEGIN:VEVENT(.-)END:VEVENT") do
        local lines = {}
        for line in block:gmatch("[^\n]+") do lines[#lines + 1] = line end
        local left_start, raw_start = field(lines, "DTSTART")
        local _, raw_end = field(lines, "DTEND")
        local _, raw_title = field(lines, "SUMMARY")
        local _, status = field(lines, "STATUS")
        local start, all_day = event_time(left_start, raw_start)
        local finish = event_time(nil, raw_end)
        if start and raw_title and status ~= "CANCELLED" then
            finish = finish or (start + (all_day and 86400 or 3600))
            events[#events + 1] = {
                start = start, finish = finish, all_day = all_day,
                title = ics_unescape(raw_title),
            }
        end
    end
end

function M.fetch(config, first, last)
    local response, err = curl_report(config, query_xml(first, last), "query")
    if not response then return nil, err end
    local hrefs, seen = {}, {}
    for href in response:gmatch("<[%w_]+:href[^>]*>(.-)</[%w_]+:href>") do
        href = xml_unescape(href)
        if href:match("%.ics$") and not seen[href] then
            hrefs[#hrefs + 1] = href
            seen[href] = true
        end
    end
    local events = {}
    for offset = 1, #hrefs, 50 do
        local batch = {}
        for index = offset, math.min(offset + 49, #hrefs) do
            batch[#batch + 1] = hrefs[index]
        end
        local result, message = curl_report(config, multiget_xml(batch, first, last), "batch")
        if not result then return nil, message end
        for block in result:gmatch("<[%w_]+:calendar%-data[^>]*>(.-)</[%w_]+:calendar%-data>") do
            parse_ics(xml_unescape(block), events)
        end
    end
    table.sort(events, function(a, b)
        if a.start == b.start then return a.title < b.title end
        return a.start < b.start
    end)
    return events
end

function M.on_day(event, day_stamp)
    return event.start < day_stamp + 86400 and event.finish > day_stamp
end

return M
