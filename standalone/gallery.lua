-- Screen images are baked locally; runtime selection and drawing need no network.
local M = {}

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local value = file:read("*a")
    file:close()
    return value
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

function M.show(root, fbink)
    local folder = root .. "/gallery"
    local state_path = folder .. "/last.txt"
    local index = (tonumber(read(state_path)) or 0) % 30 + 1
    local path = folder .. "/gallery-" .. string.format("%02d", index) .. ".pgm"
    local image = io.open(path, "rb")
    if not image then return false, "gallery image missing" end
    image:close()
    local result = os.execute(quote(fbink) .. " -q -c -f -i " .. quote(path))
    if result ~= 0 and result ~= true then return false, "gallery draw failed" end
    local file = io.open(state_path, "wb")
    if file then file:write(tostring(index)); file:close() end
    return true, index
end

return M
