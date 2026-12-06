#!/usr/bin/env luajit
-- Exercises msczlib/bbcanvas.lua (the device renderer) with a mock Blitbuffer and
-- FreeType: rects and anti-aliased polygons are real, glyphs are drawn as boxes.
-- Usage: luajit tools/raster_test.lua file.mscz out.pgm [zoom] [key=value ...]
local root = arg[0]:match("^(.*)/tools/[^/]+$") or "."
package.path = root .. "/musescore.koplugin/?.lua;" .. package.path
local ffi = require("ffi")

local Color8 = {}
Color8.__index = Color8
local function C8(a) return setmetatable({ a = a }, Color8) end
function Color8:getColor8() return self end
local BB = {}
BB.__index = BB
local function newBB(w, h)
    return setmetatable({ w = w, h = h, px = ffi.new("uint8_t[?]", w * h, 255) }, BB)
end
function BB:getWidth() return self.w end
function BB:getHeight() return self.h end
function BB:fill(c) ffi.fill(self.px, self.w * self.h, c.a) end
function BB:paintRect(x, y, w, h, c)
    for yy = math.max(0, y), math.min(self.h - 1, y + h - 1) do
        for xx = math.max(0, x), math.min(self.w - 1, x + w - 1) do self.px[yy * self.w + xx] = c.a end
    end
end
function BB:getPixel(x, y) return C8(self.px[y * self.w + x]) end
function BB:setPixel(x, y, c) self.px[y * self.w + x] = c.a end
function BB:colorblitFrom(src, x, y) self:paintRect(x, y, src.w, src.h, C8(90)) end
package.loaded["ffi/blitbuffer"] = { COLOR_BLACK = C8(0), COLOR_WHITE = C8(255), Color8 = C8, new = newBB }
package.loaded["ffi/freetype"] = { newFaceSize = function(_, size)
    return { renderGlyph = function(_, cp)
        local w = math.max(1, math.floor(size * 0.25))
        return { bb = newBB(w, w), l = 0, t = w, ax = w + 1 }
    end, done = function() end }
end }

local Engine = require("msczlib/engine")
local Canvas = require("msczlib/bbcanvas")
Canvas.setFontDir(root .. "/musescore.koplugin/fonts")
local opts = { width = 1860, height = 2480 }
local zoom = tonumber(arg[3]) or 1
for i = 4, #arg do
    local k, v = arg[i]:match("^(%w+)=(.*)$")
    if k then opts[k] = tonumber(v) or v end
end
local doc = Engine.open(arg[1])
local res = Engine.render(doc, opts)
local W, H = math.floor(opts.width * zoom), math.floor(opts.height * zoom)
local bb = newBB(W, H)
local t0 = os.clock()
Canvas.drawPage(bb, res.pages[1].ops, zoom, 0, 0)
io.stderr:write(("drawPage: %.0f ms\n"):format((os.clock() - t0) * 1000))
local f = io.open(arg[2], "wb")
f:write(("P5\n%d %d\n255\n"):format(W, H))
f:write(ffi.string(bb.px, W * H))
f:close()
