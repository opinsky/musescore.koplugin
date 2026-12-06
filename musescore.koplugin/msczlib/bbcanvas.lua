--[[--
Draws page operations (see msczlib/draw.lua) into a KOReader Blitbuffer.

Rectangles are painted directly; polygons (beams, ties, slurs) are filled with a
small anti-aliased scanline rasterizer; glyphs and text are rendered by FreeType
from the fonts bundled with the plugin.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Freetype = require("ffi/freetype")
local Smufl = require("msczlib/smufl")

local M = {}

local fontDir
local FONT_FILES = { music = "Leland.otf", roman = "Edwin-Roman.otf", bold = "Edwin-Bold.otf",
                     italic = "Edwin-Italic.otf" }

function M.setFontDir(dir) fontDir = dir end

local faces = {}       -- "kind|size" -> ftsize
local glyphCache = {}  -- "kind|size|cp" -> glyph
local glyphCount = 0

local function face(kind, size)
    size = math.max(1, math.floor(size + 0.5))
    local key = kind .. "|" .. size
    local f = faces[key]
    if not f then
        f = Freetype.newFaceSize(fontDir .. "/" .. FONT_FILES[kind], size)
        faces[key] = f
    end
    return f, key
end

local function getGlyph(kind, size, cp)
    local f, fkey = face(kind, size)
    local key = fkey .. "|" .. cp
    local g = glyphCache[key]
    if not g then
        if glyphCount > 3000 then glyphCache, glyphCount = {}, 0 end
        g = f:renderGlyph(cp)
        glyphCache[key] = g
        glyphCount = glyphCount + 1
    end
    return g
end

--- Release cached faces and glyphs (when the document closes).
function M.clear()
    for _, f in pairs(faces) do pcall(function() f:done() end) end
    faces, glyphCache, glyphCount = {}, {}, 0
end

local function utf8codes(s)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local c = ch:byte(1)
        local cp
        if c < 0x80 then cp = c
        elseif c < 0xE0 then cp = (c - 0xC0) * 0x40 + (ch:byte(2) - 0x80)
        elseif c < 0xF0 then cp = ((c - 0xE0) * 0x40 + (ch:byte(2) - 0x80)) * 0x40 + (ch:byte(3) - 0x80)
        else cp = (((c - 0xF0) * 0x40 + (ch:byte(2) - 0x80)) * 0x40 + (ch:byte(3) - 0x80)) * 0x40 + (ch:byte(4) - 0x80) end
        out[#out + 1] = cp
    end
    return out
end

---------------------------------------------------------------------------
-- Anti-aliased polygon fill (non-zero winding, 4 sub-scanlines per pixel)
---------------------------------------------------------------------------

local SUB = 4

local function fillPoly(bb, pts, ox, oy, scale, clipW, clipH)
    local n = #pts / 2
    if n < 3 then return end
    local xs, ys = {}, {}
    local minY, maxY, minX, maxX = math.huge, -math.huge, math.huge, -math.huge
    for i = 1, n do
        local x = pts[2 * i - 1] * scale - ox
        local y = pts[2 * i] * scale - oy
        xs[i], ys[i] = x, y
        if y < minY then minY = y end
        if y > maxY then maxY = y end
        if x < minX then minX = x end
        if x > maxX then maxX = x end
    end
    local y0 = math.max(0, math.floor(minY))
    local y1 = math.min(clipH - 1, math.ceil(maxY))
    local x0 = math.max(0, math.floor(minX))
    local x1 = math.min(clipW - 1, math.ceil(maxX))
    if y0 > y1 or x0 > x1 then return end
    local cov = {}
    for py = y0, y1 do
        for k = x0, x1 do cov[k] = 0 end
        for s = 0, SUB - 1 do
            local sy = py + (s + 0.5) / SUB
            local cross = {}
            for i = 1, n do
                local j = (i % n) + 1
                local ya, yb = ys[i], ys[j]
                if (ya <= sy and yb > sy) or (yb <= sy and ya > sy) then
                    local t = (sy - ya) / (yb - ya)
                    cross[#cross + 1] = { x = xs[i] + t * (xs[j] - xs[i]), d = (yb > ya) and 1 or -1 }
                end
            end
            table.sort(cross, function(a, b) return a.x < b.x end)
            local wind = 0
            for c = 1, #cross - 1 do
                wind = wind + cross[c].d
                if wind ~= 0 then
                    local a, b = cross[c].x, cross[c + 1].x
                    if b > a then
                        local ia, ib = math.floor(a), math.floor(b)
                        ia = math.max(ia, x0); ib = math.min(ib, x1)
                        for px = ia, ib do
                            local l = math.max(a, px)
                            local r = math.min(b, px + 1)
                            if r > l then cov[px] = cov[px] + (r - l) / SUB end
                        end
                    end
                end
            end
        end
        -- Paint full-coverage runs as rects, partial pixels by darkening
        local runStart
        for px = x0, x1 + 1 do
            local c = (px <= x1) and cov[px] or 0
            if c >= 0.97 then
                runStart = runStart or px
            else
                if runStart then
                    bb:paintRect(runStart, py, px - runStart, 1, Blitbuffer.COLOR_BLACK)
                    runStart = nil
                end
                if c > 0.03 and px <= x1 then
                    local old = bb:getPixel(px, py):getColor8().a
                    local new = math.floor(math.min(old, 255 * (1 - c)) + 0.5)
                    if new < old then bb:setPixel(px, py, Blitbuffer.Color8(new)) end
                end
            end
        end
    end
end
M.fillPoly = fillPoly

---------------------------------------------------------------------------
-- Page drawing
---------------------------------------------------------------------------

--- Draw ops into bb. The page is scaled by `scale` and the region starting at
-- (ox, oy) (in scaled pixels) maps to bb's origin.
function M.drawPage(bb, ops, scale, ox, oy)
    local W, H = bb:getWidth(), bb:getHeight()
    bb:fill(Blitbuffer.COLOR_WHITE)
    local G = Smufl.glyphs
    for _, op in ipairs(ops) do
        local k = op[1]
        if k == "rect" then
            local x = op[2] * scale - ox
            local y = op[3] * scale - oy
            local w = op[4] * scale
            local h = op[5] * scale
            local rx, ry = math.floor(x + 0.5), math.floor(y + 0.5)
            local rw = math.max(1, math.floor(x + w + 0.5) - rx)
            local rh = math.max(1, math.floor(y + h + 0.5) - ry)
            -- thin lines (staff lines, stems, barlines): round the thickness up, so
            -- they keep their weight on e-ink instead of shrinking to fewer pixels
            if h < w and h < 6 then rh = math.max(rh, math.ceil(h - 0.05)) end
            if w < h and w < 6 then rw = math.max(rw, math.ceil(w - 0.05)) end
            if rx < W and ry < H and rx + rw > 0 and ry + rh > 0 then
                bb:paintRect(rx, ry, rw, rh, Blitbuffer.COLOR_BLACK)
            end
        elseif k == "poly" then
            fillPoly(bb, op[2], ox, oy, scale, W, H)
        elseif k == "glyph" then
            local g = G[op[2]]
            if g then
                local x = op[3] * scale - ox
                local y = op[4] * scale - oy
                local em = op[5] * scale
                local gl = getGlyph("music", em, g.cp)
                if gl then
                    bb:colorblitFrom(gl.bb, math.floor(x + gl.l + 0.5), math.floor(y - gl.t + 0.5), 0, 0,
                        gl.bb:getWidth(), gl.bb:getHeight(), Blitbuffer.COLOR_BLACK)
                end
            end
        elseif k == "text" then
            local x = op[3] * scale - ox
            local y = op[4] * scale - oy
            local size = op[5] * scale
            local kind = FONT_FILES[op[6]] and op[6] or "roman"
            local color = op[7] == "white" and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
            local pen = x
            for _, cp in ipairs(utf8codes(op[2])) do
                local gl = getGlyph(kind, size, cp)
                if gl then
                    bb:colorblitFrom(gl.bb, math.floor(pen + gl.l + 0.5), math.floor(y - gl.t + 0.5), 0, 0,
                        gl.bb:getWidth(), gl.bb:getHeight(), color)
                    pen = pen + gl.ax
                end
            end
        end
    end
end

return M
