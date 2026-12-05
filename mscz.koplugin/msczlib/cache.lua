--[[--
Disk cache for laid-out scores.

One file per combination of score file (path, size, modification time), screen
size (so portrait and landscape are separate), layout mode, transposition,
chord, clef and octave settings. Switching between combinations never
overwrites another's entry; the oldest files are removed when the cache grows
past MAX_FILES.

Each entry is a Lua chunk returning { meta = {...}, result = { pages, toc } }.
]]

local M = {}

-- Bump when layout or drawing changes, so old cached pages are not reused.
M.VERSION = 13
M.MAX_FILES = 2000

local KEY_FIELDS = { "mode", "transposition", "concertKey", "chordsConcert", "clef", "octave", "chordStyle" }

--- Settings as they affect the layout.
local function canonical(opts)
    local parts = {}
    for _, k in ipairs(KEY_FIELDS) do
        local v = opts[k]
        if k == "clef" and v == nil then v = "auto" end
        if k == "concertKey" and not v then v = nil end -- false = original key
        if k == "octave" and v == nil then v = 0 end
        if k == "chordsConcert" then v = v and true or false end
        parts[#parts + 1] = k .. "=" .. tostring(v)
    end
    return table.concat(parts, ";")
end

--- Cache key text for a file and render options.
function M.key(path, fileSize, mtime, opts)
    return table.concat({ "v" .. M.VERSION, path, tostring(fileSize), tostring(mtime),
        opts.width .. "x" .. opts.height, canonical(opts) }, "|")
end

-- FNV-1a 32-bit, twice with different seeds: a short file name for a key.
local function fnv(s, seed)
    local bit = require("bit")
    local h = seed
    for i = 1, #s do
        h = bit.bxor(h, s:byte(i))
        h = bit.tobit(h * 16777619)
    end
    return bit.tohex(h)
end

function M.fileName(key)
    return fnv(key, 0x811c9dc5) .. fnv(key, 0x01000193) .. ".lua"
end

---------------------------------------------------------------------------
-- Serialization
---------------------------------------------------------------------------

local function num(v)
    if v == math.floor(v) then return tostring(v) end
    return string.format("%.2f", v)
end

local function ser(v, out)
    local t = type(v)
    if t == "number" then out[#out + 1] = num(v)
    elseif t == "string" then out[#out + 1] = string.format("%q", v)
    elseif t == "boolean" then out[#out + 1] = tostring(v)
    elseif t == "table" then
        out[#out + 1] = "{"
        local n = #v
        for i = 1, n do
            ser(v[i], out)
            out[#out + 1] = ","
        end
        for k, x in pairs(v) do
            if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then
                out[#out + 1] = "[" .. (type(k) == "string" and string.format("%q", k) or num(k)) .. "]="
                ser(x, out)
                out[#out + 1] = ","
            end
        end
        out[#out + 1] = "}"
    else
        out[#out + 1] = "nil"
    end
end

function M.serialize(entry)
    local out = { "return " }
    ser(entry, out)
    return table.concat(out)
end

---------------------------------------------------------------------------
-- Files
---------------------------------------------------------------------------

local function lfs()
    local ok, l = pcall(require, "libs/libkoreader-lfs")
    if ok then return l end
    ok, l = pcall(require, "lfs")
    if ok then return l end
end

function M.load(dir, key)
    local path = dir .. "/" .. M.fileName(key)
    local f = io.open(path, "rb")
    if not f then return nil end
    local src = f:read("*a")
    f:close()
    local chunk = loadstring(src, "mscz-cache")
    if not chunk then return nil end
    setfenv(chunk, {})
    local ok, entry = pcall(chunk)
    if not ok or type(entry) ~= "table" or entry.key ~= key then return nil end
    return entry
end

local function prune(dir)
    local l = lfs()
    if not l then return end
    local files = {}
    for name in l.dir(dir) do
        if name:match("%.lua$") then
            local attr = l.attributes(dir .. "/" .. name)
            if attr then files[#files + 1] = { name = name, t = attr.modification } end
        end
    end
    if #files <= M.MAX_FILES then return end
    table.sort(files, function(a, b) return a.t < b.t end)
    for i = 1, #files - M.MAX_FILES do os.remove(dir .. "/" .. files[i].name) end
end

function M.save(dir, key, entry)
    local l = lfs()
    if l and not l.attributes(dir, "mode") then l.mkdir(dir) end
    entry.key = key
    local path = dir .. "/" .. M.fileName(key)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    f:write(M.serialize(entry))
    f:close()
    os.rename(tmp, path)
    prune(dir)
    return true
end

--- Remove every cached layout.
function M.clear(dir)
    local l = lfs()
    if not l or not l.attributes(dir, "mode") then return end
    for name in l.dir(dir) do
        if name:match("%.lua") then os.remove(dir .. "/" .. name) end
    end
end

return M
