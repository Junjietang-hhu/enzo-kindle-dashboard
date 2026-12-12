-- Layout for the Kindle's 1072 x 1448 native framebuffer.
local M = {}
local WEEKDAYS = {"日", "一", "二", "三", "四", "五", "六"}

local function midnight(stamp)
    local date = os.date("*t", stamp)
    return os.time({year = date.year, month = date.month, day = date.day,
        hour = 0, min = 0, sec = 0})
end

local function shift(stamp, days)
    return midnight(stamp) + days * 86400
end

local function monday(stamp)
    local weekday = os.date("*t", stamp).wday
    return shift(stamp, -((weekday + 5) % 7))
end

local function month_shift(stamp, amount)
    local date = os.date("*t", stamp)
    return os.time({year = date.year, month = date.month + amount,
        day = math.min(date.day, 28), hour = 0, min = 0, sec = 0})
end

local function utf8_trim(value, budget)
    local chunks, used, at = {}, 0, 1
    while at <= #value do
        local byte = value:byte(at)
        local width = byte < 128 and 1 or (byte < 224 and 2 or (byte < 240 and 3 or 4))
        local cost = width == 1 and 1 or 2
        if used + cost > budget then return table.concat(chunks) .. "…" end
        chunks[#chunks + 1] = value:sub(at, at + width - 1)
        at, used = at + width, used + cost
    end
    return value
end

local function utf8_lines(value, budget)
    local lines, line, used = {}, {}, 0
    value = tostring(value or ""):gsub("\r\n", "\n")
    local at = 1
    while at <= #value do
        local byte = value:byte(at)
        local width = byte < 128 and 1 or (byte < 224 and 2 or (byte < 240 and 3 or 4))
        local chunk = value:sub(at, at + width - 1)
        at = at + width
        if chunk == "\n" or used + (width == 1 and 1 or 2) > budget then
            lines[#lines + 1] = table.concat(line)
            line, used = {}, 0
        end
        if chunk ~= "\n" then
            line[#line + 1] = chunk
            used = used + (width == 1 and 1 or 2)
        end
    end
    lines[#lines + 1] = table.concat(line)
    return lines
end

local function events_on(events, stamp)
    local result = {}
    local day = midnight(stamp)
    for _, event in ipairs(events) do
        if event.start < day + 86400 and event.finish > day then
            result[#result + 1] = event
        end
    end
    return result
end

local function display_time(event)
    return event.all_day and "全天" or os.date("%H:%M", event.start)
end

local function display_length(event)
    if event.all_day then return "全天" end
    return tostring(math.max(1, math.floor((event.finish - event.start) / 60 + 0.5))) .. " 分钟"
end

local function draw(ops, x, y, size, value, color, budget)
    if value == nil then return end
    value = tostring(value):gsub("[\r\n\t]", " ")
    if budget then value = utf8_trim(value, budget) end
    ops[#ops + 1] = {kind = "text", x = x, y = y, size = size,
        color = color or "BLACK", value = value}
end

local function image(ops, path, x, y)
    ops[#ops + 1] = {kind = "image", path = path, x = x, y = y}
end

function M.layout(view, selected, events, forecast, status, assets, mailbox)
    local ops = {}
    mailbox = mailbox or {messages = {}, filter = "all"}
    local template = view == "mail" and mailbox.open and "mail-detail" or view
    image(ops, assets .. "/template-" .. template .. ".pgm", 0, 0)
    local now = os.time()
    local today = os.date("*t", now)
    draw(ops, 650, 29, 22, view == "mail" and (mailbox.status or "邮箱待连接")
        or (status or "本机同步"), "GRAY7")
    draw(ops, 58, 116, 76, string.format("%02d月%02d日", today.month, today.day))
    draw(ops, 517, 140, 29, "星期" .. WEEKDAYS[today.wday])
    draw(ops, 845, 148, 49, os.date("%H:%M", now))
    local chosen = os.date("*t", selected)
    local weekday = WEEKDAYS[chosen.wday]

    if view == "mail" then
        local messages = mailbox.messages or {}
        local unread = messages.unread_total or 0
        if not messages.unread_total then
            for _, item in ipairs(messages) do if item.unread then unread = unread + 1 end end
        end
        if mailbox.open then
            local item
            for _, candidate in ipairs(messages) do
                if candidate.uid == mailbox.open then item = candidate; break end
            end
            if item then
                draw(ops, 58, 265, 49, "邮件 / 阅读")
                local subjects = utf8_lines(item.subject, 44)
                draw(ops, 58, 458, 41, subjects[1] or "无主题", "BLACK", 44)
                if subjects[2] then draw(ops, 58, 511, 36, subjects[2], "BLACK", 48) end
                draw(ops, 58, 582, 25, "发件人  " .. item.from, "GRAY7", 74)
                draw(ops, 58, 630, 24, "日期  " .. item.date, "GRAY7", 74)
                local lines = utf8_lines(item.body ~= "" and item.body or "此邮件没有可显示的纯文本正文。", 58)
                local pages = math.max(1, math.ceil(#lines / 10))
                mailbox.page = math.min(math.max(mailbox.page or 1, 1), pages)
                for index = 1, 10 do
                    local value = lines[(mailbox.page - 1) * 10 + index]
                    if value then draw(ops, 58, 724 + (index - 1) * 49, 28, value) end
                end
                draw(ops, 58, 1255, 23, "‹ 上一页", "GRAY7")
                draw(ops, 851, 1255, 23, "下一页 ›", "GRAY7")
                draw(ops, 480, 1255, 22, mailbox.page .. " / " .. pages, "GRAY7")
            end
        else
            draw(ops, 58, 265, 49, "邮件 / 收件箱")
            draw(ops, 80, 371, 25, "全部 " .. #messages)
            draw(ops, 275, 371, 25, "未读 " .. unread)
            draw(ops, 696, 373, 22, "本机刷新", "GRAY7")
            local visible = {}
            for _, item in ipairs(messages) do
                if mailbox.filter ~= "unread" or item.unread then visible[#visible + 1] = item end
            end
            if #visible == 0 then
                draw(ops, 58, 515, 34, mailbox.status == "邮箱待连接"
                    and "飞书邮箱尚未连接" or "暂无邮件", "GRAY7")
            end
            for index = 1, math.min(#visible, 6) do
                local item, y = visible[index], 441 + (index - 1) * 143
                draw(ops, 58, y, 26, item.unread and "●" or "○")
                draw(ops, 102, y, 26, item.from, item.unread and "BLACK" or "GRAY7", 43)
                draw(ops, 102, y + 41, 31, item.subject, "BLACK", 49)
                draw(ops, 102, y + 85, 22, item.preview, "GRAY7", 66)
            end
        end
    elseif view == "week" then
        local start = monday(selected)
        local end_day = shift(start, 6)
        draw(ops, 135, 236, 20, os.date("%m.%d", start) .. "—" .. os.date("%m.%d", end_day), "GRAY7")
        draw(ops, 58, 265, 49, string.format("%d年%d月", chosen.year, chosen.month))
        for index = 0, 6 do
            local day = shift(start, index)
            local date = os.date("*t", day)
            local y = 353 + index * 132
            local items = events_on(events, day)
            draw(ops, 69, y + 13, 22, "周" .. WEEKDAYS[date.wday], "GRAY7")
            draw(ops, 68, y + 43, 55, string.format("%02d", date.day))
            if #items == 0 then
                draw(ops, 255, y + 43, 26, "— 无日程", "GRAY7")
            else
                for event_index = 1, math.min(#items, 2) do
                    local event = items[event_index]
                    draw(ops, 255, y + 17 + (event_index - 1) * 52, 28,
                        display_time(event) .. "  " .. event.title, "BLACK", 44)
                end
                if #items > 2 then draw(ops, 900, y + 95, 21, "+" .. (#items - 2), "GRAY7") end
            end
        end
    elseif view == "month" then
        draw(ops, 58, 265, 49, string.format("%d年%d月", chosen.year, chosen.month))
        local first = os.time({year = chosen.year, month = chosen.month, day = 1,
            hour = 0, min = 0, sec = 0})
        local start = monday(first)
        for index = 0, 41 do
            local day = shift(start, index)
            local date = os.date("*t", day)
            local row, col = math.floor(index / 7), index % 7
            local x, y = 58 + col * 136, 411 + row * 137
            local color = date.month == chosen.month and "BLACK" or "GRAYB"
            draw(ops, x + 9, y + 12, 37, string.format("%02d", date.day), color)
            local count = #events_on(events, day)
            if count > 0 then draw(ops, x + 10, y + 76, 24,
                string.rep("•", math.min(4, count)), color) end
        end
        draw(ops, 58, 1264, 27, string.format("%02d月%02d日  周%s", chosen.month, chosen.day, weekday))
        draw(ops, 898, 1264, 23, "共 " .. #events_on(events, selected) .. " 项  ›", "GRAY7")
    else
        draw(ops, 135, 236, 20, "星期" .. weekday, "GRAY7")
        draw(ops, 58, 265, 49, string.format("日程 / %02d.%02d", chosen.month, chosen.day))
        if forecast and forecast.available then
            draw(ops, 58, 413, 105, forecast.temp .. "°")
            draw(ops, 65, 545, 35, forecast.low .. "°–" .. forecast.high .. "°")
            image(ops, assets .. "/weather-" .. forecast.icon .. ".pgm", 394, 390)
            draw(ops, 387, 511, 29, forecast.condition)
            draw(ops, 387, 557, 24, "降雨 " .. forecast.rain .. "%", "GRAY7")
            draw(ops, 387, 587, 16, forecast.stale and "离线天气" or "OPEN-METEO", "GRAY7")
        else
            draw(ops, 58, 413, 105, "--")
            draw(ops, 387, 511, 29, "天气暂不可用")
        end
        local items = events_on(events, selected)
        local upcoming
        for _, event in ipairs(items) do
            if selected ~= midnight(now) or event.finish > now then upcoming = event; break end
        end
        if upcoming then
            draw(ops, 632, 408, 78, display_time(upcoming))
            draw(ops, 632, 518, 31, upcoming.title, "BLACK", 22)
            draw(ops, 632, 565, 23, display_length(upcoming), "GRAY7")
        else
            draw(ops, 632, 451, 37, "今天留白")
        end
        draw(ops, 938, 654, 23, string.format("%02d 项", #items))
        if #items == 0 then draw(ops, 58, 760, 32, "暂无日程", "GRAY7") end
        for index = 1, math.min(#items, 5) do
            local event = items[index]
            local y = 708 + (index - 1) * 112
            draw(ops, 58, y + 13, 32, display_time(event))
            draw(ops, 258, y + 11, 29, event.title, "BLACK", 44)
            draw(ops, 258, y + 55, 22, display_length(event), "GRAY7")
        end
        local unread = mailbox.messages and mailbox.messages.unread_total or 0
        if mailbox.messages and not mailbox.messages.unread_total then
            for _, item in ipairs(mailbox.messages) do if item.unread then unread = unread + 1 end end
        end
        draw(ops, 202, 1285, 23, mailbox.status == "邮箱待连接"
            and "待连接" or string.format("%02d 封未读", unread))
        if mailbox.messages and mailbox.messages[1] then
            draw(ops, 430, 1285, 23, mailbox.messages[1].subject, "GRAY7", 35)
        end
    end
    return ops
end

function M.handle(view, selected, x, y, mailbox)
    mailbox = mailbox or {messages = {}, filter = "all"}
    if x == 0 and y == 0 then return view, selected, false, mailbox end
    if y < 94 and x >= 912 then return view, selected, true, mailbox end
    if y >= 1335 then
        local index = math.floor((x - 58) / 239)
        local views = {"day", "week", "month", "mail"}
        mailbox.open = nil
        return views[index + 1] or view, selected, false, mailbox
    end
    if view == "mail" then
        if mailbox.open then
            if y >= 350 and y <= 426 then mailbox.open = nil
            elseif y >= 1220 and y < 1335 then
                mailbox.page = math.max(1, (mailbox.page or 1) + (x > 540 and 1 or -1))
            end
        elseif y >= 350 and y <= 416 then
            if x < 245 then mailbox.filter = "all"
            elseif x < 445 then mailbox.filter = "unread"
            elseif x > 650 then mailbox.refresh = true end
        elseif y >= 436 and y < 1294 then
            local visible = {}
            for _, item in ipairs(mailbox.messages or {}) do
                if mailbox.filter ~= "unread" or item.unread then visible[#visible + 1] = item end
            end
            local item = visible[math.floor((y - 436) / 143) + 1]
            if item then mailbox.open = item.uid; mailbox.page = 1 end
        end
        return view, selected, false, mailbox
    end
    if y >= 235 and y <= 339 and x >= 864 then
        local direction = x < 940 and -1 or 1
        if view == "week" then selected = shift(selected, direction * 7)
        elseif view == "month" then selected = month_shift(selected, direction)
        else selected = shift(selected, direction) end
        return view, selected, false, mailbox
    end
    if view == "week" and y >= 353 and y < 1278 then
        return "day", shift(monday(selected), math.floor((y - 353) / 132)), false, mailbox
    end
    if view == "month" and y >= 411 and y < 1233 then
        local col = math.floor((x - 58) / 136)
        local row = math.floor((y - 411) / 137)
        if col >= 0 and col <= 6 and row >= 0 and row <= 5 then
            local chosen = os.date("*t", selected)
            local first = os.time({year = chosen.year, month = chosen.month, day = 1,
                hour = 0, min = 0, sec = 0})
            return "day", shift(monday(first), row * 7 + col), false, mailbox
        end
    end
    if view == "day" and y >= 1266 and y < 1335 then
        mailbox.open = nil
        return "mail", selected, false, mailbox
    end
    return view, selected, false, mailbox
end

return M
