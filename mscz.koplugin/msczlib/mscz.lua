--[[--
Reads a .mscz (zip) or plain .mscx file and returns the score model.

On KOReader the zip is read with ffi/archiver (libarchive). Elsewhere (desktop
tests) it falls back to the `unzip` command.
]]

local Score = require("msczlib/score")

local M = {}

local function readFile(path)
    local f, err = io.open(path, "rb")
    if not f then return nil, err end
    local s = f:read("*a")
    f:close()
    return s
end

local function shellQuote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

--- Returns a table name -> contents for the entries we need.
local function readZip(path)
    local entries = {}
    local okArc, Archiver = pcall(require, "ffi/archiver")
    if okArc and Archiver and Archiver.Reader then
        local arc = Archiver.Reader:new()
        if not arc:open(path) then return nil, "cannot open archive: " .. tostring(arc.err) end
        local names = {}
        for entry in arc:iterate() do
            if entry.mode == "file" then names[#names + 1] = entry.path end
        end
        for _, name in ipairs(names) do
            if name:match("%.mscx$") or name:match("%.mss$") or name == "META-INF/container.xml"
                    or name:match("^Thumbnails/") then
                entries[name] = arc:extractToMemory(name)
            end
        end
        arc:close()
        return entries
    end
    -- Desktop fallback
    local list = io.popen("unzip -Z1 " .. shellQuote(path) .. " 2>/dev/null")
    local names = {}
    for line in list:lines() do names[#names + 1] = line end
    list:close()
    for _, name in ipairs(names) do
        if name:match("%.mscx$") or name:match("%.mss$") or name == "META-INF/container.xml"
                or name:match("^Thumbnails/") then
            -- unzip treats [ ] * ? as wildcards, and may list non-ASCII names differently
            -- from how it matches them (NFC vs NFD, "?" for unknown bytes): use * there
            local pat = name:gsub("([%[%]])", "\\%1"):gsub("[\128-\255%?%*]+", "*")
            local p = io.popen("unzip -p " .. shellQuote(path) .. " " .. shellQuote(pat))
            entries[name] = p:read("*a")
            p:close()
        end
    end
    if not next(entries) then return nil, "cannot read zip: " .. path end
    return entries
end

--- Pick the main .mscx from the zip: container.xml's first .mscx rootfile, else any .mscx
-- (file names with non-ASCII characters may be encoded differently in the zip directory
-- than in container.xml, so fall back to the only .mscx present).
local function mainScore(entries)
    local container = entries["META-INF/container.xml"]
    if container then
        for p in container:gmatch('full%-path="([^"]+%.mscx)"') do
            if entries[p] then return entries[p] end
        end
    end
    for name, data in pairs(entries) do
        if name:match("%.mscx$") and not name:match("^excerpts/") then return data end
    end
end

--- Load a .mscz/.mscx file into the score model.
function M.load(path)
    local mscx, style, thumb
    if path:lower():match("%.mscx$") then
        mscx = assert(readFile(path))
        style = readFile(path:gsub("[^/]*$", "score_style.mss"))
    else
        local entries = assert(readZip(path))
        mscx = mainScore(entries)
        if not mscx then error("no .mscx found in " .. path) end
        style = entries["score_style.mss"]
        thumb = entries["Thumbnails/thumbnail.png"]
    end
    local score = Score.fromMscx(mscx, style)
    score.thumbnail = thumb
    score.path = path
    if not score.title then
        score.title = path:match("([^/]+)%.[^.]+$")
        score.titleFromFile = true
    end
    return score
end

return M
