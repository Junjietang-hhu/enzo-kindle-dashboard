-- Standalone, read-only Kindle calendar. No PC service is required.
local ROOT = arg[0]:match("^(.*)/[^/]+$") or "."
local caldav = dofile(ROOT .. "/caldav.lua")
local weather = dofile(ROOT .. "/weather.lua")
local mail = dofile(ROOT .. "/mail.lua")
local ui = dofile(ROOT .. "/ui.lua")
local gallery = dofile(ROOT .. "/gallery.lua")

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local value = file:read("*a")
    file:close()
    return value
end

local function write(path, data)
    local file = assert(io.open(path, "wb"))
    file:write(data)
    file:close()
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function succeeded(result)
    return result == 0 or result == true
end

local function save_events(path, events, first, last)
    local parts = {"return {first=", string.format("%q", first), ",last=",
        string.format("%q", last), ",events={"}
    for _, event in ipairs(events) do
        parts[#parts + 1] = string.format("{start=%d,finish=%d,all_day=%s,title=%q},",
            event.start, event.finish, tostring(event.all_day), event.title)
    end
    parts[#parts + 1] = "}}\n"
    write(path, table.concat(parts))
end

local function cached_events(path, first, last)
    local loader = loadfile(path)
    if not loader then return nil end
    local ok, cached = pcall(loader)
    if not ok or not cached or cached.first > first or cached.last < last then return nil end
    return cached.events
end

local function range_for(stamp)
    local date = os.date("*t", stamp)
    local first = os.time({year = date.year, month = date.month, day = -7,
        hour = 0, min = 0, sec = 0})
    local last = os.time({year = date.year, month = date.month + 1, day = 8,
        hour = 0, min = 0, sec = 0})
    return os.date("%Y%m%d", first), os.date("%Y%m%d", last)
end

local function fetch(config, stamp)
    local first, last = range_for(stamp)
    local events, message = caldav.fetch(config, first, last)
    if events then
        save_events(config.work_dir .. "/events-cache.lua", events, first, last)
        return events, "本机已同步"
    end
    events = cached_events(config.work_dir .. "/events-cache.lua", first, last)
    if events then return events, "离线缓存" end
    return {}, "同步失败"
end

local function draw_ops(ops, config)
    local fbink = config.fbink or "/mnt/us/libkh/bin/fbink"
    local font = config.font or ROOT .. "/NotoSansSC-SemiBold.ttf"
    local dry = os.getenv("ENZO_DRY_RUN") == "1"
    local operation_file
    if not dry then operation_file = assert(io.open("/tmp/enzo-calendar-ops.tsv", "wb")) end
    for _, op in ipairs(ops) do
        local line
        if op.kind == "image" then
            line = table.concat({"IMAGE", op.x, op.y, op.path}, "\t") .. "\n"
        else
            line = table.concat({"TEXT", op.x, op.y, op.size, op.color, op.value}, "\t") .. "\n"
        end
        if dry then io.write(line) else operation_file:write(line) end
    end
    if not dry then
        operation_file:close()
        local frame = "/tmp/enzo-calendar-frame.pgm"
        if not succeeded(os.execute(quote(ROOT .. "/render_frame_arm") .. " "
            .. quote(font) .. " /tmp/enzo-calendar-ops.tsv " .. quote(frame))) then
            return false, "frame generation"
        end
        if not succeeded(os.execute(quote(fbink) .. " -q -c -f -i " .. quote(frame))) then
            return false, "screen refresh"
        end
    end
    return true
end

local function demo_events()
    local now = os.date("*t")
    local day = os.time({year = now.year, month = now.month, day = now.day,
        hour = 0, min = 0, sec = 0})
    return {
        {start = day + 9 * 3600, finish = day + 9 * 3600 + 1800,
            title = "本周计划梳理", all_day = false},
        {start = day + 11 * 3600, finish = day + 12 * 3600,
            title = "产品讨论", all_day = false},
        {start = day + 15 * 3600 + 1800, finish = day + 16 * 3600 + 1800,
            title = "项目进度同步", all_day = false},
    }
end

local function main()
    local config_path = os.getenv("ENZO_CONFIG") or ROOT .. "/private/config.lua"
    local config_loader = loadfile(config_path)
    if not config_loader then error("Missing local config") end
    local config = config_loader()
    config.assets = ROOT .. "/assets"
    config.work_dir = config.work_dir or ROOT .. "/cache"
    config.mail_cache_dir = config.mail_cache_dir or "/var/local/enzo-calendar"
    config.mail_auth_file = config.mail_auth_file or config.mail_cache_dir .. "/mail-auth.conf"
    local demo = arg[1] == "--demo"
    local view = "day"
    local mailbox = {messages = {}, filter = "all", open = nil, page = 1}
    mailbox.messages, mailbox.status = mail.peek(config)
    if demo then
        mailbox.status = "演示邮件"
        mailbox.messages = {
            {uid = 3, from = "林悦 · 项目组", subject = "周三方案评审材料",
                preview = "请看一下第二部分的时间安排", date = "11月09日 09:42",
                body = "周三方案评审材料已经整理好了。\n请在会前看一下第二部分的时间安排。",
                unread = true},
            {uid = 2, from = "赵宁", subject = "下周访谈时间确认",
                preview = "访谈暂定周二下午", date = "11月08日 14:16",
                body = "下周访谈暂定周二下午。\n请确认你是否方便参加。",
                unread = true},
            {uid = 1, from = "设计协作组", subject = "视觉稿更新说明",
                preview = "已调整标题层级与列表密度", date = "11月07日 17:30",
                body = "新版本视觉稿已更新，主要调整了标题层级与列表密度。",
                unread = false},
        }
    end
    local heartbeat = false
    local selected = os.time()
    selected = os.time({year = os.date("*t", selected).year,
        month = os.date("*t", selected).month, day = os.date("*t", selected).day,
        hour = 0, min = 0, sec = 0})
    local last_today = selected
    local sleeping = false
    while true do
      if not sleeping then
        local clock = os.date("*t")
        local today = os.time({year = clock.year, month = clock.month, day = clock.day,
            hour = 0, min = 0, sec = 0})
        if today ~= last_today then
            if selected == last_today then selected = today end
            last_today = today
        end
        local events, status
        if demo then events, status = demo_events(), "演示数据"
        elseif view ~= "mail" then events, status = fetch(config, selected)
        else events, status = {}, "本机已同步" end
        if not demo and (view == "mail" or heartbeat) then
            mailbox.messages, mailbox.status = mail.get(config, mailbox.refresh)
            mailbox.refresh = false
            if mailbox.status ~= mailbox.logged then
                io.stderr:write("Mail sync state: " .. mailbox.status
                    .. " messages=" .. #mailbox.messages .. "\n")
                mailbox.logged = mailbox.status
            end
        end
        heartbeat = false
        local forecast = demo and {available = true, temp = 18, high = 22,
            low = 13, rain = 10, icon = "cloud", condition = "多云"}
            or (view == "day" and weather.get(config.work_dir, selected) or nil)
        local operations = ui.layout(view, selected, events, forecast, status,
            config.assets, mailbox)
        local okay, message = draw_ops(operations, config)
        if not okay then error("FBInk render failed: " .. tostring(message)) end
        if os.getenv("ENZO_DRY_RUN") == "1" then return end
      end
        local line = io.read("*l")
        if not line then return end
        if line:match("^goingToScreenSaver") then
            if not sleeping then
                local okay, result = gallery.show(ROOT,
                    config.fbink or "/mnt/us/libkh/bin/fbink")
                if not okay then io.stderr:write("Gallery: " .. result .. "\n") end
                sleeping = true
            end
        elseif line:match("^outOfScreenSaver") then
            sleeping = false
            heartbeat = true
        elseif not sleeping then
          local x, y = line:match("^(%d+)%s+(%d+)$")
          if x then
            local exit
            view, selected, exit, mailbox = ui.handle(view, selected,
                tonumber(x), tonumber(y), mailbox)
            heartbeat = x == "0" and y == "0"
            if exit then return end
          end
        end
    end
end

local okay, message = pcall(main)
if not okay then
    io.stderr:write("Enzo standalone error: " .. tostring(message) .. "\n")
    os.exit(1)
end
