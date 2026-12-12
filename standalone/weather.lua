-- Open-Meteo reader for Kindle Lua, with a local cache.
local M = {}
local URL = "https://api.open-meteo.com/v1/forecast?latitude=31.2304&longitude=121.4737"
    .. "&current=temperature_2m,weather_code"
    .. "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
    .. "&timezone=Asia%2FShanghai&forecast_days=16&past_days=7"

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    return body
end

local function object(body, key)
    return body:match('"' .. key .. '"%s*:%s*{(.-)}')
end

local function scalar(body, key)
    return tonumber(body:match('"' .. key .. '"%s*:%s*([%d%.%-]+)'))
end

local function array(body, key)
    local contents = body:match('"' .. key .. '"%s*:%s*%[(.-)%]')
    if not contents then return {} end
    local result = {}
    for value in contents:gmatch('[^,]+') do
        result[#result + 1] = value:match('"(.-)"') or tonumber(value)
    end
    return result
end

local function description(code)
    if code == 0 then return "晴", "sun" end
    if code == 1 then return "晴间多云", "cloud" end
    if code == 2 then return "多云", "cloud" end
    if code == 3 then return "阴", "overcast" end
    if code == 45 or code == 48 then return "雾", "fog" end
    if code and code >= 51 and code <= 67 then return "雨", "rain" end
    if code and code >= 71 and code <= 86 then
        if code <= 77 or code >= 85 then return "雪", "snow" end
        return "雨", "rain"
    end
    if code and code >= 95 then return "雷雨", "thunder" end
    return "天气未知", "cloud"
end

function M.get(work_dir, day_stamp)
    local cache = work_dir .. "/weather.json"
    local stamp = work_dir .. "/weather-time.txt"
    local last = tonumber(read(stamp) or "0") or 0
    local now = os.time()
    local cached = read(cache)
    local stale = false
    if not cached or now - last > 900 then
        local next_file = work_dir .. "/weather-next.json"
        local code_file = work_dir .. "/weather-code.txt"
        local command = "curl --silent --show-error --location --connect-timeout 5 --max-time 12"
            .. " --output '" .. next_file .. "' --write-out '%{http_code}' '" .. URL
            .. "' > '" .. code_file .. "' 2>/dev/null"
        os.execute(command)
        if (read(code_file) or ""):match("200") then
            cached = read(next_file)
            local f = io.open(cache, "wb")
            if f then f:write(cached or ""); f:close() end
            local s = io.open(stamp, "wb")
            if s then s:write(tostring(now)); s:close() end
        else
            stale = true
        end
    end
    if not cached then return {available = false} end
    local daily, current = object(cached, "daily"), object(cached, "current")
    if not daily or not current then return {available = false} end
    local dates = array(daily, "time")
    local selected = os.date("%Y-%m-%d", day_stamp)
    local index
    for i, date in ipairs(dates) do
        if date == selected then index = i; break end
    end
    if not index then return {available = false} end
    local high = array(daily, "temperature_2m_max")[index]
    local low = array(daily, "temperature_2m_min")[index]
    local rain = array(daily, "precipitation_probability_max")[index]
    local code = array(daily, "weather_code")[index]
    local today = selected == os.date("%Y-%m-%d")
    local temp = today and scalar(current, "temperature_2m") or high
    if today then code = scalar(current, "weather_code") end
    if not temp or not high or not low then return {available = false} end
    local label, icon = description(code)
    return {available = true, temp = math.floor(temp + 0.5),
        high = math.floor(high + 0.5), low = math.floor(low + 0.5),
        rain = math.floor((rain or 0) + 0.5), condition = label,
        icon = icon, stale = stale}
end

return M
