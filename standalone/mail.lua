-- Feishu Mail IMAPS reader for Kindle. Fetches with BODY.PEEK so browsing
-- the list never changes the server-side read state.
local M = {}
local HOST = "imaps://imap.feishu.cn:993/INBOX"
local LIMIT = 6
local CACHE_VERSION = 2

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    return body
end

local function write(path, body)
    local f = assert(io.open(path, "wb"))
    f:write(body)
    f:close()
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function trim(value)
    return (value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function base64(input)
    input = input:gsub("[^%w%+/%=]", "")
    local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local output = {}
    for i = 1, #input, 4 do
        local a = chars:find(input:sub(i, i), 1, true)
        local b = chars:find(input:sub(i + 1, i + 1), 1, true)
        local c = chars:find(input:sub(i + 2, i + 2), 1, true)
        local d = chars:find(input:sub(i + 3, i + 3), 1, true)
        if a and b then
            local n = (a - 1) * 262144 + (b - 1) * 4096
                + ((c or 1) - 1) * 64 + ((d or 1) - 1)
            output[#output + 1] = string.char(math.floor(n / 65536) % 256)
            if c then output[#output + 1] = string.char(math.floor(n / 256) % 256) end
            if d then output[#output + 1] = string.char(n % 256) end
        end
    end
    return table.concat(output)
end

local function quoted_printable(input)
    return input:gsub("=\r?\n", ""):gsub("=([%x][%x])", function(hex)
        return string.char(tonumber(hex, 16))
    end)
end

local function decode_words(input)
    return (input or ""):gsub("=%?([^?]+)%?([bBqQ])%?([^?]+)%?=", function(_, encoding, data)
        if encoding:lower() == "b" then return base64(data) end
        return quoted_printable(data:gsub("_", " "))
    end):gsub("%?=%s+=%?", "?==?")
end

local function headers(raw)
    local result = {}
    local last
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        if line:match("^[ \t]") and last then
            result[last] = result[last] .. " " .. trim(line)
        else
            local name, value = line:match("^([%w%-]+):%s*(.*)$")
            if name then last = name:lower(); result[last] = value end
        end
    end
    return result
end

local function decode_entities(value)
    local named = {nbsp = " ", amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", mdash = "—", ndash = "–"}
    value = value:gsub("&([%a]+);", function(name) return named[name:lower()] or "&" .. name .. ";" end)
    value = value:gsub("&#([xX]?[%da-fA-F]+);", function(number)
        local n = number:match("^[xX]") and tonumber(number:sub(2), 16) or tonumber(number)
        if not n or n <= 0 or n > 0x10ffff then return "" end
        if n < 128 then return string.char(n) end
        if n < 2048 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
        if n < 65536 then return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64) end
        return string.char(240 + math.floor(n / 262144), 128 + math.floor(n / 4096) % 64,
            128 + math.floor(n / 64) % 64, 128 + n % 64)
    end)
    return value
end

local function html_text(body)
    body = body:gsub("<!%-%-.-%-%->", "")
    body = body:gsub("<[sS][tT][yY][lL][eE][^>]*>.-</[sS][tT][yY][lL][eE]%s*>", "")
        :gsub("<[sS][cC][rR][iI][pP][tT][^>]*>.-</[sS][cC][rR][iI][pP][tT]%s*>", "")
    body = body:gsub("<%s*[bB][rR]%s*/?%s*>", "\n")
        :gsub("<%s*/%s*[pP]%s*>", "\n")
        :gsub("<%s*/%s*[dD][iI][vV]%s*>", "\n")
        :gsub("<%s*/%s*[tT][rR]%s*>", "\n")
        :gsub("<%s*/%s*[lL][iI]%s*>", "\n")
        :gsub("<%s*/%s*[tT][dDhH]%s*>", "  ")
        :gsub("<[^>]+>", "")
    return decode_entities(body)
end

local function clean_body(body)
    body = body:gsub("\r\n", "\n"):gsub("\r", "\n")
        :gsub("[%z\1-\8\11\12\14-\31]", "")
        :gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
    return trim(body):sub(1, 12000)
end

local function plain_body(header, body, depth)
    depth = depth or 0
    if depth > 5 then return nil end
    local content_type = (header["content-type"] or "text/plain"):lower()
    local disposition = (header["content-disposition"] or ""):lower()
    if disposition:find("attachment", 1, true) then return nil end
    if content_type:find("multipart/", 1, true) then
        local boundary = (header["content-type"] or ""):match('[bB][oO][uU][nN][dD][aA][rR][yY]%s*=%s*"([^"]+)"')
            or (header["content-type"] or ""):match("[bB][oO][uU][nN][dD][aA][rR][yY]%s*=%s*([^;%s]+)")
        if not boundary then return nil end
        local marker, position, best = "--" .. boundary, 1, nil
        while true do
            local first = body:find(marker, position, true)
            if not first then break end
            local start = first + #marker
            if body:sub(start, start + 1) == "--" then break end
            local last = body:find(marker, start, true) or (#body + 1)
            local part = body:sub(start, last - 1):gsub("^\r?\n", "")
            local h, b = part:match("^(.-)\r?\n\r?\n(.*)$")
            if h then
                local text, kind = plain_body(headers(h), b, depth + 1)
                if text and trim(text) ~= "" then
                    if kind == "plain" then return text, kind end
                    best = best or text
                end
            end
            position = last
            if last > #body then break end
        end
        return best, best and "html" or nil
    end
    if content_type:find("message/rfc822", 1, true) then
        local h, b = body:match("^(.-)\r?\n\r?\n(.*)$")
        if h then return plain_body(headers(h), b, depth + 1) end
    end
    if not content_type:find("text/plain", 1, true) and not content_type:find("text/html", 1, true) then return nil end
    local transfer = trim((header["content-transfer-encoding"] or ""):lower())
    if transfer == "base64" then body = base64(body)
    elseif transfer == "quoted-printable" then body = quoted_printable(body) end
    if content_type:find("text/html", 1, true) then return clean_body(html_text(body)), "html" end
    return clean_body(body), "plain"
end

local function parse_message(raw, uid, unseen)
    local head, body = raw:match("^(.-)\r?\n\r?\n(.*)$")
    if not head then return nil end
    local h = headers(head)
    local from = trim(decode_words(h["from"] or "未知发件人"))
    local subject = trim(decode_words(h["subject"] or "无主题"))
    local content = plain_body(h, body) or "此邮件没有可显示的文字正文，请在飞书邮箱查看。"
    return {uid = uid, from = from:sub(1, 160), subject = subject:sub(1, 200),
        body = content, preview = trim(content:gsub("%s+", " ")):sub(1, 180),
        date = trim(h["date"] or ""), unread = unseen and true or false}
end

local function curl(config, request, output)
    local error_file = (config.mail_cache_dir or config.work_dir) .. "/mail-error.txt"
    local command = "curl --config " .. quote(config.mail_auth_file)
        .. " --silent --show-error --connect-timeout 5 --max-time 25"
        .. " --request " .. quote(request) .. " --url " .. quote(HOST)
        .. " --output " .. quote(output) .. " 2> " .. quote(error_file)
    local result = os.execute(command)
    if result ~= 0 and result ~= true then return nil end
    return read(output)
end

local function trace_headers(trace)
    local result = {}
    local remaining = 0
    for line in (trace .. "\n"):gmatch("([^\n]*)\n") do
        local count = line:match("^<= Recv header, (%d+) bytes")
        if count then
            remaining = tonumber(count)
        elseif line:match("^[%x][%x][%x][%x]: ") and remaining > 0 then
            local words = line:sub(7)
            for token in words:gmatch("%S+") do
                if remaining == 0 or not token:match("^%x%x$") then break end
                result[#result + 1] = string.char(tonumber(token, 16))
                remaining = remaining - 1
            end
        elseif line:match("^[<=][=>]") then
            remaining = 0
        end
    end
    return table.concat(result)
end

local function parse_literals(response, ids)
    local fetched, position = {}, 1
    while true do
        local start, finish, length = response:find("{%s*(%d+)%s*}\r?\n", position)
        if not start then break end
        local prefix = response:sub(position, start - 1)
        local current = prefix:match(".*FETCH%s*%(([^\r\n]*)$") or ""
        local uid = current:match("UID%s+(%d+)")
        local last = finish + tonumber(length)
        local suffix = response:sub(last + 1, math.min(#response, last + 120))
        suffix = suffix:match("^([^)]*)") or ""
        uid = uid or suffix:match("UID%s+(%d+)")
        if not uid and ids and #ids == 1 then uid = tostring(ids[1]) end
        if uid and last <= #response then fetched[tonumber(uid)] = response:sub(finish + 1, last) end
        position = last + 1
    end
    return fetched
end

local function fetch_messages(config, ids, byte_limit)
    if #ids == 0 then return {} end
    -- curl 7.86 on this Kindle does not expose custom FETCH literals on stdout.
    -- Its in-memory protocol trace does, while curl still verifies TLS hostname.
    local command = "curl --config " .. quote(config.mail_auth_file)
        .. " --silent --show-error --connect-timeout 5 --max-time 40"
        .. " --trace - --output /dev/null"
        .. " --request " .. quote("UID FETCH " .. table.concat(ids, ",")
            .. " BODY.PEEK[]<0." .. tostring(byte_limit or 32768) .. ">")
        .. " --url " .. quote(HOST) .. " 2>/dev/null"
    local pipe = io.popen(command, "r")
    if not pipe then return {} end
    local trace = pipe:read("*a")
    local result = pipe:close()
    local response = trace_headers(trace)
    local fetched = parse_literals(response, ids)
    if #ids > 1 then
        io.stderr:write("Mail batch: result=" .. tostring(result)
            .. " protocol_bytes=" .. #response .. " items="
            .. tostring((function() local n = 0; for _ in pairs(fetched) do n = n + 1 end; return n end)()) .. "\n")
        for _, uid in ipairs(ids) do
            if not fetched[uid] then
                local single = fetch_messages(config, {uid}, byte_limit)
                fetched[uid] = single[uid]
            end
        end
    end
    return fetched
end

local function uid_list(body)
    if not body then return nil end
    local line = body:match("%* SEARCH([^\r\n]*)") or body:match("^([%d%s]+)$")
    if not line then return nil end
    local ids = {}
    for uid in line:gmatch("%d+") do ids[#ids + 1] = tonumber(uid) end
    return ids
end

local function save_cache(path, messages)
    local out = {"return {"}
    for _, item in ipairs(messages) do
        out[#out + 1] = string.format("{uid=%d,from=%q,subject=%q,body=%q,preview=%q,date=%q,unread=%s},",
            item.uid, item.from, item.subject, item.body, item.preview,
            item.date, tostring(item.unread))
    end
    out[#out + 1] = "unread_total=" .. tostring(messages.unread_total or 0)
        .. ",version=" .. CACHE_VERSION .. "}\n"
    write(path, table.concat(out))
end

local function load_cache(path)
    local loader = loadfile(path)
    if not loader then return {} end
    local ok, value = pcall(loader)
    return ok and type(value) == "table" and value or {}
end

function M.get(config, force)
    local root = config.mail_cache_dir or config.work_dir
    if not config.mail_auth_file or not read(config.mail_auth_file) then
        return load_cache(root .. "/mail-cache.lua"), "邮箱待连接"
    end
    local cache = root .. "/mail-cache.lua"
    local stamp = root .. "/mail-time.txt"
    local now = os.time()
    local cached = load_cache(cache)
    if not force and cached.version == CACHE_VERSION
        and now - (tonumber(read(stamp)) or 0) < 900 then
        return cached, "邮箱已同步"
    end
    local all = uid_list(curl(config, "UID SEARCH ALL", root .. "/mail-all.txt"))
    local unseen = uid_list(curl(config, "UID SEARCH UNSEEN", root .. "/mail-unseen.txt"))
    if not all or not unseen then return load_cache(cache), "邮箱离线缓存" end
    local unread = {}
    for _, uid in ipairs(unseen) do unread[uid] = true end
    local existing = {}
    if cached.version == CACHE_VERSION then
        for _, item in ipairs(cached) do existing[item.uid] = item end
    end
    local messages = {}
    local selected, picked = {}, {}
    for index = #all, math.max(1, #all - 3), -1 do
        selected[#selected + 1], picked[all[index]] = all[index], true
    end
    for index = #unseen, math.max(1, #unseen - 1), -1 do
        if not picked[unseen[index]] then
            selected[#selected + 1], picked[unseen[index]] = unseen[index], true
        end
    end
    table.sort(selected, function(a, b) return a > b end)
    local missing = {}
    for index = 1, math.min(#selected, LIMIT) do
        if not existing[selected[index]] then missing[#missing + 1] = selected[index] end
    end
    local fetched = fetch_messages(config, missing)
    for index = 1, math.min(#selected, LIMIT) do
        local uid = selected[index]
        local item = existing[uid]
        if not item then
            local raw = fetched[uid]
            if raw then item = parse_message(raw, uid, unread[uid]) end
            if item and item.body == "此邮件没有可显示的文字正文，请在飞书邮箱查看。" then
                local longer = fetch_messages(config, {uid}, 131072)[uid]
                if longer then item = parse_message(longer, uid, unread[uid]) or item end
            end
        end
        if item then
            item.unread = unread[uid] and true or false
            messages[#messages + 1] = item
        end
    end
    if #all > 0 and #messages == 0 then
        return load_cache(cache), "邮箱读取失败"
    end
    messages.unread_total = #unseen
    save_cache(cache, messages)
    write(stamp, tostring(now))
    return messages, "邮箱已同步"
end

function M.peek(config)
    local path = (config.mail_cache_dir or config.work_dir) .. "/mail-cache.lua"
    if not config.mail_auth_file or not read(config.mail_auth_file) then
        return load_cache(path), "邮箱待连接"
    end
    return load_cache(path), "邮箱待刷新"
end

M.parse_message = parse_message
M.uid_list = uid_list
M.trace_headers = trace_headers
M.fetch_messages = fetch_messages
M.parse_literals = parse_literals
return M
