#!/usr/bin/env luajit
-- Desktop preview: lay out a score and write page operations as JSON for render.py.
-- Usage: luajit tools/render.lua file.mscz out.json [width=1860] [height=2480] [mode=fit1|fit2|sections]
--        [transposition=concert|Bb|Eb] [concertKey=fifths] [chords=follow|concert] [clef=G|F|C3...] [octave=N]
local root = arg[0]:match("^(.*)/tools/[^/]+$") or "."
package.path = root .. "/musescore.koplugin/?.lua;" .. package.path
local Engine = require("msczlib/engine")

local path, out = assert(arg[1]), assert(arg[2])
local opts = { width = 1860, height = 2480, mode = "fit1" }
for i = 3, #arg do
    local k, v = arg[i]:match("^(%w+)=(.*)$")
    if k then opts[k] = tonumber(v) or v end
end
local t0 = os.clock()
local result
if opts.cache then
    -- Same path as the device: metadata and layout from the disk cache when possible
    local p = io.popen("stat -f '%z %m' '" .. path:gsub("'", "'\\''") .. "'")
    local size, mtime = p:read("*a"):match("(%d+) (%d+)")
    p:close()
    local file = { path = path, size = tonumber(size), mtime = tonumber(mtime) }
    local state = {}
    local meta = Engine.metaFor(file, opts.cache, state)
    local o = {}
    for k, v in pairs(opts) do if k ~= "cache" then o[k] = v end end
    o.transposition = o.transposition or meta.fileTransposition
    local entry, hit = Engine.layoutFor(file, o, opts.cache, state)
    result = entry.result
    io.stderr:write(hit and "cache hit\n" or "cache miss\n")
else
    local doc = Engine.open(path)
    result = Engine.render(doc, opts)
end
io.stderr:write(("layout: %d page(s), staff space %.1f px, %.0f ms\n"):format(#result.pages,
    result.pages[1].sp, (os.clock() - t0) * 1000))
for _, t in ipairs(result.toc) do io.stderr:write(("  toc %s -> page %d\n"):format(t.title, t.page)) end

local function enc(v)
    local t = type(v)
    if t == "number" then return string.format("%.2f", v) end
    if t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
    end
    local parts = {}
    for _, x in ipairs(v) do parts[#parts + 1] = enc(x) end
    return "[" .. table.concat(parts, ",") .. "]"
end
local f = assert(io.open(out, "w"))
local pages = {}
for _, p in ipairs(result.pages) do pages[#pages + 1] = enc(p.ops) end
f:write('{"width":', opts.width, ',"height":', opts.height, ',"pages":[', table.concat(pages, ","), "]}")
f:close()
