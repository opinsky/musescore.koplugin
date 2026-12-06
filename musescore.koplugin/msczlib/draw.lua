--[[--
Turns laid-out systems into drawing operations.

Per system, operations are built in staff spaces with y = 0 on the top staff line
(y grows downwards). Draw.emit converts them to pixels on the page.

Operation formats (sp units, then px after emit):
  { "rect", x, y, w, h }
  { "poly", { x1, y1, x2, y2, ... } }            filled polygon
  { "glyph", name, x, y, scale }                  SMuFL glyph, origin at x,y
  { "text", str, x, y, size, font }               baseline left; font = roman|bold|italic
]]

local Smufl = require("msczlib/smufl")
local Engrave = require("msczlib/engrave")
local Chords = require("msczlib/chords")
local Pitch = require("msczlib/pitch")

local G = Smufl.glyphs
local D = Smufl.defaults
local M = {}

local STAFF_LINE = D.staffLineThickness
local STEM = D.stemThickness
local LEDGER = D.legerLineThickness
local BEAM = D.beamThickness
local BEAM_GAP = D.beamThickness + D.beamSpacing
-- Text sizes in sp; set from the score's style by M.applyStyle
local CHORD_SIZE = 2.0       -- chord symbols (MuseScore default 10 pt)
local TEXT_SIZE = 2.0        -- staff text, jumps, markers (10 pt)
local TEMPO_SIZE = 2.4       -- tempo marks (12 pt)
local REHEARSAL_SIZE = 2.8   -- rehearsal marks (14 pt)
local HEAD_W = 1.3

---------------------------------------------------------------------------
-- Text measurement (estimate, identical on every backend)
---------------------------------------------------------------------------

local Metrics = require("msczlib/metrics")

local SMALL = 0.7 -- MuseScore's size for "small" notes

local function charWidth(ch, font)
    local t = Metrics[font or "roman"] or Metrics.roman
    return t[ch] or 0.55
end

--- Split text with {sym} tokens into runs: { {text=...} | {sym=...} }.
local function runs(s)
    local out = {}
    local pos = 1
    while pos <= #s do
        local a, b, name = s:find("{(%w+)}", pos)
        if not a then
            out[#out + 1] = { text = s:sub(pos) }
            break
        end
        if a > pos then out[#out + 1] = { text = s:sub(pos, a - 1) } end
        out[#out + 1] = { sym = name }
        pos = b + 1
    end
    return out
end

local function utf8len(s)
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

local SYM_TEXT_SCALE = 0.55 -- size of music symbols inside text, relative to the text size

local function symScale(size) return size * SYM_TEXT_SCALE / 2 end

local function textWidth(s, size, font)
    local w = 0
    for _, r in ipairs(runs(s)) do
        if r.text then
            for ch in r.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
                w = w + charWidth(ch, font) * size
            end
        elseif G[r.sym] then
            local b = G[r.sym].bbox
            w = w + (b[3] - b[1]) * symScale(size) + 0.06 * size
        end
    end
    return w
end
M.textWidth = textWidth

--- Emit text (with {sym} runs) at baseline x,y; align = left|center|right.
local function text(ops, s, x, y, size, font, align, color)
    if not s or s == "" then return 0 end
    local w = textWidth(s, size, font)
    if align == "center" then x = x - w / 2 elseif align == "right" then x = x - w end
    local cx = x
    for _, r in ipairs(runs(s)) do
        if r.text then
            ops[#ops + 1] = { "text", r.text, cx, y, size, font or "roman", color }
            cx = cx + textWidth(r.text, size, font)
        elseif G[r.sym] then
            local sc = symScale(size) -- glyph scale: em = 4 sp at scale 1
            local b = G[r.sym].bbox
            local gy = y
            if r.sym:match("^accidental") then
                gy = y - size * 0.28
                if r.sym == "accidentalFlat" then gy = y - size * 0.12 end
            end
            ops[#ops + 1] = { "glyph", r.sym, cx - b[1] * sc, gy, sc }
            cx = cx + (b[3] - b[1]) * sc + 0.06 * size
        end
    end
    return w
end

---------------------------------------------------------------------------
-- Chord symbols
---------------------------------------------------------------------------

local ACC_SYM = { [-2] = "{accidentalDoubleFlat}", [-1] = "{accidentalFlat}", [0] = "",
                  [1] = "{accidentalSharp}", [2] = "{accidentalDoubleSharp}" }

--- Chord symbol text with {sym} accidentals, written as the arranger typed it
-- (style "written") or normalized (style "normalized").
function M.harmonyText(h, style)
    if not h.dRoot then
        return h.text or h.name or ""
    end
    local root = Pitch.letter(h.dRoot) .. ACC_SYM[Pitch.alter(h.dRoot)]
    local suffix
    if style == "normalized" and h.parsed and not h.parsed.unknown then
        suffix = Chords.suffix(h.parsed):gsub("\u{266D}", "{accidentalFlat}"):gsub("\u{266F}", "{accidentalSharp}")
    else
        local name = h.name or ""
        -- How MuseScore displays a few shorthand spellings
        if name == "0" then name = "\u{00F8}"
        elseif name:sub(1, 1) == "0" then name = "\u{00F8}" .. name:sub(2) end
        if name:sub(1, 1) == "o" then name = "\u{00B0}" .. name:sub(2) end
        suffix = name:gsub("b(%d)", "{accidentalFlat}%1"):gsub("#(%d)", "{accidentalSharp}%1")
            :gsub("\u{266D}", "{accidentalFlat}"):gsub("\u{266F}", "{accidentalSharp}")
    end
    local s = root .. suffix
    if h.dBass then
        s = s .. "/" .. Pitch.letter(h.dBass) .. ACC_SYM[Pitch.alter(h.dBass)]
    end
    return s
end

function M.harmonyWidth(h, style)
    return textWidth(M.harmonyText(h, style or M.chordStyle), CHORD_SIZE)
end

---------------------------------------------------------------------------
-- Geometry helpers
---------------------------------------------------------------------------

local function line(ops, x1, y1, x2, y2, th)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len == 0 then return end
    local nx, ny = -dy / len * th / 2, dx / len * th / 2
    ops[#ops + 1] = { "poly", { x1 + nx, y1 + ny, x2 + nx, y2 + ny, x2 - nx, y2 - ny, x1 - nx, y1 - ny } }
end

local function rect(ops, x, y, w, h)
    ops[#ops + 1] = { "rect", x, y, w, h }
end

--- A tie/slur shape from (x1,y1) to (x2,y2) bulging by h (negative = up).
local function arc(ops, x1, y1, x2, y2, h, thick)
    local pts = {}
    local N = 14
    local cx1, cy1 = x1 + (x2 - x1) * 0.25, y1 + (y2 - y1) * 0.25 + h * 1.33
    local cx2, cy2 = x1 + (x2 - x1) * 0.75, y1 + (y2 - y1) * 0.75 + h * 1.33
    local function bez(t, off)
        local u = 1 - t
        local x = u * u * u * x1 + 3 * u * u * t * cx1 + 3 * u * t * t * cx2 + t * t * t * x2
        local y = u * u * u * y1 + 3 * u * u * t * (cy1 + off) + 3 * u * t * t * (cy2 + off) + t * t * t * y2
        return x, y
    end
    local th = (h < 0) and -thick or thick
    for i = 0, N do
        local x, y = bez(i / N, 0)
        pts[#pts + 1] = x; pts[#pts + 1] = y
    end
    for i = N, 0, -1 do
        local x, y = bez(i / N, -th)
        pts[#pts + 1] = x; pts[#pts + 1] = y
    end
    ops[#ops + 1] = { "poly", pts }
end

local function glyph(ops, name, x, y, scale)
    ops[#ops + 1] = { "glyph", name, x, y, scale or 1 }
end

---------------------------------------------------------------------------
-- Bounding boxes
---------------------------------------------------------------------------

local function opBounds(op)
    local k = op[1]
    if k == "rect" then return op[3], op[3] + op[5] end
    if k == "poly" then
        local lo, hi = math.huge, -math.huge
        for i = 2, #op[2], 2 do
            lo = math.min(lo, op[2][i]); hi = math.max(hi, op[2][i])
        end
        return lo, hi
    end
    if k == "glyph" then
        local b = G[op[2]].bbox
        local s = op[5]
        return op[4] - b[4] * s, op[4] - b[2] * s
    end
    if k == "text" then return op[4] - op[5] * 0.75, op[4] + op[5] * 0.25 end
end

local function bounds(ops, from)
    local lo, hi = math.huge, -math.huge
    for i = from or 1, #ops do
        local a, b = opBounds(ops[i])
        if a then lo = math.min(lo, a); hi = math.max(hi, b) end
    end
    return lo, hi
end

---------------------------------------------------------------------------
-- Staff elements
---------------------------------------------------------------------------

local function keySig(ops, key, clef, x)
    if key == 0 then return x end
    local name = key > 0 and "accidentalSharp" or "accidentalFlat"
    for _, p in ipairs(Engrave.keyPositions(key, clef)) do
        glyph(ops, name, x, p * 0.5)
        x = x + (key > 0 and 1.0 or 0.9)
    end
    return x + 0.4
end

local function timeSig(ops, ts, x)
    local function digits(n, y)
        local s = tostring(n)
        local w = 0
        for ch in s:gmatch("%d") do w = w + (G["timeSig" .. ch].bbox[3]) end
        local cx = x + (1.9 - w) / 2
        for ch in s:gmatch("%d") do
            glyph(ops, "timeSig" .. ch, cx, y)
            cx = cx + G["timeSig" .. ch].bbox[3]
        end
    end
    if ts.subtype == 1 then glyph(ops, "timeSigCommon", x + 0.2, 2)
    elseif ts.subtype == 2 then glyph(ops, "timeSigCutCommon", x + 0.2, 2)
    else
        digits(ts.n, 1); digits(ts.d, 3)
    end
    return x + 2.4
end

local function barline(ops, x, kind)
    -- x is the right edge of the barline group
    local thin, thick = D.thinBarlineThickness, D.thickBarlineThickness
    local sep = D.thinThickBarlineSeparation
    if kind == "final" or kind == "endRepeat" then
        rect(ops, x - thick, 0, thick, 4)
        rect(ops, x - thick - sep - thin, 0, thin, 4)
        if kind == "endRepeat" then
            local dx = x - thick - sep - thin - D.repeatBarlineDotSeparation - 0.45
            glyph(ops, "repeatDot", dx, 1.5); glyph(ops, "repeatDot", dx, 2.5)
        end
    elseif kind == "double" then
        rect(ops, x - thin, 0, thin, 4)
        rect(ops, x - 2 * thin - sep, 0, thin, 4)
    else
        rect(ops, x - thin, 0, thin, 4)
    end
end

local function startRepeat(ops, x)
    local thin, thick = D.thinBarlineThickness, D.thickBarlineThickness
    local sep = D.thinThickBarlineSeparation
    rect(ops, x, 0, thick, 4)
    rect(ops, x + thick + sep, 0, thin, 4)
    local dx = x + thick + sep + thin + D.repeatBarlineDotSeparation
    glyph(ops, "repeatDot", dx, 1.5); glyph(ops, "repeatDot", dx, 2.5)
end

---------------------------------------------------------------------------
-- Notes
---------------------------------------------------------------------------

local function ledgers(ops, pos, x, w)
    local ext = D.legerLineExtension
    if pos <= -2 then
        for p = -2, pos, -2 do rect(ops, x - ext, p * 0.5 - LEDGER / 2, w + 2 * ext, LEDGER) end
    elseif pos >= 10 then
        for p = 10, pos, 2 do rect(ops, x - ext, p * 0.5 - LEDGER / 2, w + 2 * ext, LEDGER) end
    end
end

--- Draw one chord's heads, accidentals, ledgers and dots. Returns stem info.
local function drawHeads(ops, c, x, scale)
    scale = scale or 1
    local hw = HEAD_W * scale
    -- Accidentals: stack leftwards when close vertically
    local accX = x - 0.25 * scale
    local lastAccPos
    local col = 0
    for i = #c.heads, 1, -1 do -- top to bottom
        local h = c.heads[i]
        if h.acc then
            local b = G[h.acc].bbox
            if lastAccPos and math.abs(h.pos - lastAccPos) < 6 then col = col + 1 else col = 0 end
            local ax = accX - (b[3] - b[1]) * scale - col * 1.0 * scale
            glyph(ops, h.acc, ax, h.pos * 0.5, scale)
            lastAccPos = h.pos
        end
    end
    for _, h in ipairs(c.heads) do
        local hx = x
        if h.shifted then hx = c.stemUp and x + hw - STEM or x - hw + STEM end
        h.x = hx
        ledgers(ops, h.pos, hx, hw)
        glyph(ops, h.glyph, hx, h.pos * 0.5, scale)
        for d = 1, c.dots or 0 do
            local dy = (h.pos % 2 == 0) and (h.pos - 1) * 0.5 or h.pos * 0.5
            glyph(ops, "augmentationDot", x + hw + 0.35 + (d - 1) * 0.5 + (c.anyShifted and hw or 0), dy, scale)
        end
    end
    c.x = x
    c.headW = hw
    -- stem attachment
    if c.stemUp then
        c.stemX = x + hw - STEM * scale
        c.stemFrom = c.maxPos * 0.5 - 0.16 * scale
        c.tipRef = c.minPos * 0.5
    else
        c.stemX = x
        c.stemFrom = c.minPos * 0.5 + 0.168 * scale
        c.tipRef = c.maxPos * 0.5
    end
end

local function stemLength(c)
    local len = 3.5
    if c.flags > 2 then len = len + (c.flags - 2) * 0.75 end
    return len
end

local function drawStemAndFlag(ops, c, scale)
    scale = scale or 1
    if not c.hasStem then return end
    local len = stemLength(c) * scale
    local tip
    if c.stemUp then
        tip = c.tipRef - len
        if scale == 1 and tip > 2 then tip = 2 end -- reach the middle line
    else
        tip = c.tipRef + len
        if scale == 1 and tip < 2 then tip = 2 end
    end
    local y1, y2 = math.min(c.stemFrom, tip), math.max(c.stemFrom, tip)
    rect(ops, c.stemX, y1, STEM * scale, y2 - y1)
    c.stemTip = tip
    if c.flags > 0 and not c.beam then
        local names = { "8th", "16th", "32nd", "64th" }
        local nm = "flag" .. (names[c.flags] or "64th") .. (c.stemUp and "Up" or "Down")
        glyph(ops, nm, c.stemX, tip, scale)
    end
end

local function drawBeam(ops, g)
    local up = g.up
    local first, last = g[1], g[#g]
    local levels = 0
    local sc = SMALL -- a group of only small notes gets a small beam
    for _, c in ipairs(g) do
        levels = math.max(levels, c.flags)
        if not c.small then sc = 1 end
    end
    local STEM, BEAM, BEAM_GAP = STEM * sc, BEAM * sc, BEAM_GAP * sc
    local L = (2.5 + 0.75 * levels) * sc
    local x1, x2 = first.stemX + STEM / 2, last.stemX + STEM / 2
    local dy = last.tipRef - first.tipRef
    local maxSlope = (x2 - x1) < 5 and 0.5 or 1.0
    if dy > maxSlope then dy = maxSlope elseif dy < -maxSlope then dy = -maxSlope end
    -- Flat beam when the inner notes are more extreme than the ends
    local slope = (x2 > x1) and dy / (x2 - x1) or 0
    local b
    for _, c in ipairs(g) do
        local cx = c.stemX + STEM / 2
        local want = up and (c.tipRef - L) or (c.tipRef + L)
        local cand = want - slope * (cx - x1)
        if b == nil then b = cand
        elseif up then b = math.min(b, cand) else b = math.max(b, cand) end
    end
    -- Reach the middle line (normal-size notes only)
    for _, c in ipairs(sc == 1 and g or {}) do
        local cx = c.stemX + STEM / 2
        local yb = b + slope * (cx - x1)
        if up and yb > 2 then b = b - (yb - 2) elseif not up and yb < 2 then b = b + (2 - yb) end
    end
    local function yAt(x) return b + slope * (x - x1) end
    -- Stems
    for _, c in ipairs(g) do
        local tip = yAt(c.stemX + STEM / 2)
        local y1, y2 = math.min(c.stemFrom, tip), math.max(c.stemFrom, tip)
        rect(ops, c.stemX, y1, STEM, y2 - y1)
        c.stemTip = tip
    end
    local function beamSeg(xa, xb, level)
        local off = (level - 1) * BEAM_GAP
        local ya, yb = yAt(xa), yAt(xb)
        if up then
            ops[#ops + 1] = { "poly", { xa, ya + off, xb, yb + off, xb, yb + off + BEAM, xa, ya + off + BEAM } }
        else
            ops[#ops + 1] = { "poly", { xa, ya - off - BEAM, xb, yb - off - BEAM, xb, yb - off, xa, ya - off } }
        end
    end
    beamSeg(first.stemX, last.stemX + STEM, 1)
    for level = 2, levels do
        local i = 1
        while i <= #g do
            if g[i].flags >= level then
                local j = i
                while j + 1 <= #g and g[j + 1].flags >= level and g[j + 1].beamMode ~= "begin32"
                        and not (level >= 3 and g[j + 1].beamMode == "begin64") do
                    j = j + 1
                end
                if j > i then
                    beamSeg(g[i].stemX, g[j].stemX + STEM, level)
                else
                    -- beamlet: point towards the neighbour it belongs to
                    local toLeft = (i == #g) or (i > 1 and (g[i - 1].dots or 0) > 0)
                    if toLeft then beamSeg(g[i].stemX - 1.1 * sc, g[i].stemX + STEM, level)
                    else beamSeg(g[i].stemX, g[i].stemX + 1.2 * sc, level) end
                end
                i = j + 1
            else
                i = i + 1
            end
        end
    end
end

local function drawGraces(ops, c, mainX)
    local n = #c.graces
    local sc = 0.65
    local acc = 0
    for _, h in ipairs(c.heads) do if h.acc then acc = 1.2 end end
    for k, g in ipairs(c.graces) do
        local gx = mainX - acc - (n - k + 1) * 1.25
        drawHeads(ops, g, gx, sc)
        g.stemUp = true
        g.stemX = gx + HEAD_W * sc - STEM * sc
        g.stemFrom = g.maxPos * 0.5 - 0.1
        g.tipRef = g.minPos * 0.5
        local tip = g.tipRef - 2.6
        rect(ops, g.stemX, tip, STEM * sc, g.stemFrom - tip)
        if g.flags > 0 then
            glyph(ops, "flag8thUp", g.stemX, tip, sc)
        end
        if g.grace == "acciaccatura" then
            line(ops, g.stemX - 0.5, tip + 1.6, g.stemX + 0.9, tip + 0.6, 0.1)
        end
    end
end

local ARTIC = {
    articStaccatoAbove = "Staccato", articStaccatoBelow = "Staccato", articAccentAbove = "Accent",
    articAccentBelow = "Accent", articTenutoAbove = "Tenuto", articTenutoBelow = "Tenuto",
    articMarcatoAbove = "Marcato", articMarcatoBelow = "Marcato", articStaccatissimoAbove = "Staccatissimo",
    articStaccatissimoBelow = "Staccatissimo",
}

local function drawArticulations(ops, c)
    if not c.articulations then return end
    local off = 0
    for _, a in ipairs(c.articulations) do
        local base = ARTIC[a]
        if base then
            local below = c.stemUp
            local name = "artic" .. base .. (below and "Below" or "Above")
            if G[name] then
                local b = G[name].bbox
                local cx = c.x + c.headW / 2 - (b[3] - b[1]) / 2
                local y
                if below then
                    y = math.max(c.maxPos * 0.5 + 1.0, 4.5) + off
                    if c.maxPos % 2 == 0 and c.maxPos <= 8 then y = c.maxPos * 0.5 + 1.0 + off end
                else
                    y = math.min(c.minPos * 0.5 - 1.0, -0.5) - off
                    if c.minPos % 2 == 0 and c.minPos >= 0 then y = c.minPos * 0.5 - 1.0 - off end
                end
                glyph(ops, name, cx, y)
                off = off + 0.8
            end
        elseif a and a:match("^fermata") then
            glyph(ops, "fermataAbove", c.x - 0.6, math.min(-1, c.minPos * 0.5 - 1.5))
        end
    end
end

---------------------------------------------------------------------------
-- System
---------------------------------------------------------------------------

local function inSystem(sys, m)
    return m.index >= sys.measures[1].index and m.index <= sys.measures[#sys.measures].index
end

--- Build ops for a system (fills sys.ops, sys.top, sys.bottom).
function M.system(score, sys, ctx)
    local ops = {}
    local first = sys.measures[1]
    local endX = sys.usedWidth
    -- Staff lines, interrupted by gaps (before a coda)
    local segStart = 0
    for mi, m in ipairs(sys.measures) do
        if mi > 1 and m.drawGap then
            for i = 0, 4 do rect(ops, segStart, i - STAFF_LINE / 2, m.layoutX - segStart, STAFF_LINE) end
            segStart = m.layoutX + m.drawGap
        end
    end
    for i = 0, 4 do rect(ops, segStart, i - STAFF_LINE / 2, endX - segStart, STAFF_LINE) end
    -- Header
    local clef = Engrave.clefInfo(first.clefAtStart)
    local x = 0.8
    glyph(ops, clef.glyph, x, clef.pos * 0.5)
    x = x + (G[clef.glyph].bbox[3]) + 0.6
    x = keySig(ops, first.keyAtStart or 0, clef, x)
    if sys.first or first.timesigChange then
        timeSig(ops, first.timesigChange or first.timesig, x)
    end
    -- Bar number at the start of each system after the first
    if not sys.first then
        text(ops, tostring(first.number), 0.2, -1.6, 1.3, "italic", "left")
    end
    rect(ops, 0, 0, D.thinBarlineThickness, 4) -- system start line

    local noteOpsStart = #ops
    local harmonies, aboveItems, belowItems = {}, {}, {}
    local chordsInSys = {}

    for mi, m in ipairs(sys.measures) do
        local mx = m.layoutX
        local mclef = Engrave.clefInfo(m.clefAtStart)
        -- Mid-system changes and start repeat
        local px = mx
        local gap = mi > 1 and m.drawGap
        if gap then
            -- the staff restarts after the gap: clef and key signature
            px = mx + gap + 0.8
            glyph(ops, mclef.glyph, px, mclef.pos * 0.5)
            px = px + G[mclef.glyph].bbox[3] + 0.6
            px = keySig(ops, m.keyAtStart or 0, mclef, px)
        end
        local mstart = gap and (mx + gap) or mx -- where the measure's staff begins
        -- key/time changes come before a start repeat (barline, key, time, |:)
        if mi > 1 and m.keyChange and not gap then
            px = keySig(ops, m.keyChange, mclef, px + 0.5)
        end
        if mi > 1 and m.timesigChange then
            px = timeSig(ops, m.timesigChange, px)
        end
        if m.startRepeat then
            startRepeat(ops, px + 0.1)
            px = px + 1.4
        end
        -- Barline at the end
        local bx = mx + m.layoutW
        local nextM = ctx.score.staves[1].measures[m.index + 1]
        local kind = "single"
        if m.endRepeat then kind = "endRepeat"
        elseif m.barline == "end" or m.barline == "final" or not nextM then kind = "final"
        elseif m.barline == "double" then kind = "double"
        elseif nextM and nextM.startRepeat then kind = "single"
        else
            for _, ev in ipairs(nextM.events) do
                if ev.kind == "rehearsal" then kind = "double" end
            end
        end
        local repeatAtBar = nextM and nextM.startRepeat and not nextM.keyChange and not nextM.timesigChange
            and not nextM.drawGap
        if not (repeatAtBar and kind == "single" and mi < #sys.measures) then
            barline(ops, bx, kind)
        end

        -- Notes and rests
        for _, s in ipairs(m.segs) do
            for _, ev in ipairs(s.items) do
                if ev.invisible then
                    -- skip
                elseif ev.kind == "rest" then
                    local rx = s.lx
                    local ry = 2
                    if ev.glyph == "restWhole" then ry = 1 end
                    -- with two voices, rests move up (voice 1) or down (voice 2)
                    if m.multiVoice then ry = ry + (((ev.voice or 1) % 2 == 1) and -2 or 2) end
                    if ev.durationType == "measure" or (ev.glyph == "restWhole" and #m.segs == 1) then
                        local w = G.restWhole.bbox[3]
                        rx = mx + (m.layoutW - w) / 2
                    end
                    glyph(ops, ev.glyph, rx, ry, ev.small and SMALL or 1)
                    for d = 1, ev.dots or 0 do glyph(ops, "augmentationDot", rx + 1.6 + (d - 1) * 0.5, 1.5) end
                    ev.x, ev.headW = rx, 1.2
                elseif ev.kind == "chord" then
                    local sc = ev.small and SMALL or 1
                    drawHeads(ops, ev, s.lx, sc)
                    if ev.graces then drawGraces(ops, ev, s.lx) end
                    if not ev.beam then drawStemAndFlag(ops, ev, sc) end
                    chordsInSys[#chordsInSys + 1] = ev
                end
            end
            for _, h in ipairs(s.harmony) do harmonies[#harmonies + 1] = { h = h, x = s.lx } end
        end
        -- Beams
        for _, g in ipairs(m.beams or {}) do
            local ok = true
            for _, c in ipairs(g) do if not c.stemX then ok = false end end
            if ok then drawBeam(ops, g) end
        end
        for _, s in ipairs(m.segs) do
            for _, ev in ipairs(s.items) do
                if ev.kind == "chord" then drawArticulations(ops, ev) end
            end
        end
        -- Other measure elements
        for _, ev in ipairs(m.events) do
            local ex = mx + 0.6
            for _, s in ipairs(m.segs) do if s.tick == ev.tick then ex = s.lx end end
            if ev.kind == "rehearsal" then
                aboveItems[#aboveItems + 1] = { kind = "rehearsal", text = ev.text, x = mstart + 0.2, level = 2 }
            elseif ev.kind == "tempo" then
                aboveItems[#aboveItems + 1] = { kind = "text", text = ev.text, x = ex, size = TEMPO_SIZE, font = "bold", level = 2,
                    tempo = true }
            elseif ev.kind == "text" then
                local item = { kind = "text", text = (ev.text or ""):gsub("%s*\n%s*", " "), x = ex, size = TEXT_SIZE * 0.9, font = "italic" }
                if ev.placement == "below" then belowItems[#belowItems + 1] = item
                else item.level = 1; aboveItems[#aboveItems + 1] = item end
            elseif ev.kind == "fermata" then
                glyph(ops, "fermataAbove", ex - 0.4, -1.2)
            elseif ev.kind == "breath" then
                glyph(ops, "breathMarkComma", ex - 1.2, -0.5)
            end
        end
        for _, mk in ipairs(m.marker) do
            -- a mark written on two lines ("To\nCoda") would run into the chords
            local t = (mk.text or ""):gsub("%s*\n%s*", " ")
            if t:match("^To") or (mk.type or ""):lower():find("tocoda") then
                aboveItems[#aboveItems + 1] = { kind = "text", text = t, x = bx, align = "right", size = TEXT_SIZE, font = "italic", level = 1 }
            elseif (mk.type or ""):lower() == "fine" or (mk.label or "") == "fine" then
                aboveItems[#aboveItems + 1] = { kind = "text", text = (t ~= "" and t or "Fine"), x = bx, align = "right", size = TEXT_SIZE, font = "italic", level = 1 }
            else
                aboveItems[#aboveItems + 1] = { kind = "text", text = t, x = mstart + 0.2, size = 3.2, font = "roman", level = 2, symbolic = true }
            end
        end
        if m.jump then
            aboveItems[#aboveItems + 1] = { kind = "text", text = (m.jump.text or ""):gsub("%s*\n%s*", " "), x = bx, align = "right", size = TEXT_SIZE, font = "italic", level = 1 }
        end
        for _, v in ipairs(m.voltas) do
            local lastIdx = m.index + (v.measures or 1) - 1
            local endM = sys.measures[#sys.measures]
            for _, mm in ipairs(sys.measures) do if mm.index == lastIdx then endM = mm end end
            aboveItems[#aboveItems + 1] = { kind = "volta", text = v.text, x = mstart + 0.3, x2 = endM.layoutX + endM.layoutW - 0.3,
                closed = (not v.open) and endM.index == lastIdx, level = 3 }
        end
    end
    -- Voltas started on an earlier line continue on this one (no hook, no text)
    local measures = ctx.score.staves[1].measures
    for i = first.index - 1, math.max(1, first.index - 16), -1 do
        for _, v in ipairs(measures[i].voltas) do
            local lastIdx = i + (v.measures or 1) - 1
            if lastIdx >= first.index then
                local endM = sys.measures[#sys.measures]
                for _, mm in ipairs(sys.measures) do if mm.index == lastIdx then endM = mm end end
                aboveItems[#aboveItems + 1] = { kind = "volta", continued = true, x = sys.header - 0.3,
                    x2 = endM.layoutX + endM.layoutW - 0.3, closed = (not v.open) and endM.index == lastIdx, level = 3 }
            end
        end
    end

    -- Ties and slurs
    for _, c in ipairs(chordsInSys) do
        for _, h in ipairs(c.heads) do
            if h.tieTo then
                local below = c.stemUp
                if #c.heads > 1 then below = (h == c.heads[1]) end
                local y = h.pos * 0.5 + (below and 0.55 or -0.55)
                local x1 = h.x + c.headW * 0.7
                local endC = h.tieTo.chord
                local x2
                if inSystem(sys, endC.measure) and h.tieTo.head.x then
                    x2 = h.tieTo.head.x + c.headW * 0.3
                else
                    x2 = endX - 0.3
                end
                local len = x2 - x1
                local hh = math.min(0.22 + 0.06 * len, 0.9)
                if len > 0.3 then arc(ops, x1, y, x2, y, below and hh or -hh, 0.18) end
            end
            if h.note.tieEnd and c.measure and not h.tieStartSeen then
                -- tie coming from the previous system
                local fromPrev = true
                for _, c2 in ipairs(chordsInSys) do
                    for _, h2 in ipairs(c2.heads) do if h2.tieTo and h2.tieTo.head == h then fromPrev = false end end
                end
                if fromPrev and c.measure == sys.measures[1] then
                    local y = h.pos * 0.5 + (c.stemUp and 0.55 or -0.55)
                    local x1 = sys.header - 0.5
                    local x2 = h.x - 0.15
                    if x2 - x1 > 0.3 then arc(ops, x1, y, x2, y, c.stemUp and 0.5 or -0.5, 0.18) end
                end
            end
        end
    end
    local slurStack = {}
    for _, c in ipairs(chordsInSys) do
        if c.slurEnd and #slurStack > 0 then
            local s = table.remove(slurStack)
            local above = not (s.stemUp and c.stemUp)
            local y1 = above and (s.minPos * 0.5 - 1.0) or (s.maxPos * 0.5 + 1.0)
            local y2 = above and (c.minPos * 0.5 - 1.0) or (c.maxPos * 0.5 + 1.0)
            if above and s.stemUp then y1 = math.min(y1, (s.stemTip or y1) - 0.5) end
            if above and c.stemUp then y2 = math.min(y2, (c.stemTip or y2) - 0.5) end
            local len = c.x - s.x
            local hh = math.min(0.6 + 0.08 * len, 2.0)
            arc(ops, s.x + s.headW / 2, y1, c.x + c.headW / 2, y2, above and -hh or hh, 0.2)
        end
        if c.slurStart then
            for _ = 1, c.slurStart do slurStack[#slurStack + 1] = c end
        end
    end
    for _, s in ipairs(slurStack) do
        local above = not s.stemUp
        local y = above and (s.minPos * 0.5 - 1.0) or (s.maxPos * 0.5 + 1.0)
        arc(ops, s.x + s.headW / 2, y, endX - 0.3, y, above and -1.0 or 1.0, 0.2)
    end

    -- Tuplet numbers
    local seenTuplet = {}
    for _, c in ipairs(chordsInSys) do
        local t = c.tuplet
        if t and not seenTuplet[t] then
            seenTuplet[t] = true
            local members = {}
            for _, c2 in ipairs(chordsInSys) do if c2.tuplet == t then members[#members + 1] = c2 end end
            local xa, xb = members[1].x, members[#members].x + members[#members].headW
            local up = members[1].stemUp
            local y
            if up then
                y = math.huge
                for _, c2 in ipairs(members) do y = math.min(y, (c2.stemTip or c2.minPos * 0.5) - 0.9, c2.minPos * 0.5 - 1.2) end
            else
                y = -math.huge
                for _, c2 in ipairs(members) do y = math.max(y, (c2.stemTip or c2.maxPos * 0.5) + 1.8, c2.maxPos * 0.5 + 2.2) end
            end
            local digit = "tuplet" .. tostring(t.actual):sub(1, 1)
            if G[digit] then
                local w = G[digit].bbox[3] * 0.8
                glyph(ops, digit, (xa + xb) / 2 - w / 2, y, 0.8)
            end
            local sameBeam = members[1].beam and members[#members].beam == members[1].beam
            if not sameBeam then
                local by = y - 0.6
                local w = 1.0
                local mid = (xa + xb) / 2
                line(ops, xa, by + (up and 0.5 or -0.5), xa, by, 0.1)
                line(ops, xa, by, mid - w, by, 0.1)
                line(ops, mid + w, by, xb, by, 0.1)
                line(ops, xb, by, xb, by + (up and 0.5 or -0.5), 0.1)
            end
        end
    end

    -- Chord symbols: one row above the notes of this system
    local top = bounds(ops, 1)
    local rowY = math.min(-1.6, top - 0.6)
    for _, hv in ipairs(harmonies) do
        text(ops, M.harmonyText(hv.h, M.chordStyle), hv.x, rowY, CHORD_SIZE, "roman", "left")
    end
    local nextY = rowY - CHORD_SIZE * 0.85
    if #harmonies == 0 then nextY = math.min(-1.0, top - 0.4) end

    -- Items above: level 1 (texts, markers), 2 (rehearsal, tempo, signs), 3 (voltas)
    table.sort(aboveItems, function(a, b) return (a.level or 1) < (b.level or 1) end)
    local levelY = { nextY - 0.3, nextY - 0.3, nextY - 0.3 }
    local voltaY
    for _, it in ipairs(aboveItems) do
        if it.kind == "volta" then
            voltaY = voltaY or (nextY - 1.6)
            local y = voltaY
            rect(ops, it.x, y, it.x2 - it.x, 0.11)
            if not it.continued then rect(ops, it.x, y, 0.11, 1.4) end
            if it.closed then rect(ops, it.x2 - 0.11, y, 0.11, 1.4) end
            if not it.continued then text(ops, it.text or "", it.x + 0.4, y + 1.45, 1.6, "bold", "left") end
        end
    end
    local baseY = (voltaY and voltaY - 0.5) or nextY - 0.4
    for _, it in ipairs(aboveItems) do
        if it.kind == "rehearsal" then
            -- white letter on a black box: easy to spot when looking for a section
            local size = REHEARSAL_SIZE
            local w = textWidth(it.text, size, "bold") + 1.0
            local y = baseY
            local bx = it.x - 0.4
            local top = y - size * 0.72 - 0.45
            rect(ops, bx, top, w, (y + 0.45) - top)
            text(ops, it.text, bx + 0.5, y, size, "bold", "left", "white")
            it.used = w + 0.4
        end
    end
    -- Texts on the baseY row; the tempo shares it unless it would collide
    local taken = {}
    for _, it in ipairs(aboveItems) do
        if it.kind == "rehearsal" then taken[#taken + 1] = { it.x - 0.4, it.x - 0.4 + it.used } end
    end
    for _, it in ipairs(aboveItems) do
        if it.kind == "text" and not it.tempo then
            local x = it.x
            for _, r in ipairs(aboveItems) do
                if r.kind == "rehearsal" and math.abs(r.x - it.x) < 1.0 and it.align ~= "right" then x = r.x + r.used end
            end
            local w = textWidth(it.text, it.size, it.font)
            if it.align == "right" and x - w < 0 then x = w end -- keep inside the line
            text(ops, it.text, x, baseY, it.size, it.font, it.align)
            if it.align == "right" then taken[#taken + 1] = { x - w, x }
            else taken[#taken + 1] = { x, x + w } end
        end
    end
    for _, it in ipairs(aboveItems) do
        if it.tempo then
            local x1, x2 = it.x, it.x + textWidth(it.text, it.size, it.font)
            local free = true
            for _, r in ipairs(taken) do
                if x1 < r[2] + 0.8 and x2 > r[1] - 0.8 then free = false end
            end
            text(ops, it.text, it.x, free and baseY or baseY - 3.2, it.size, it.font, it.align)
            taken[#taken + 1] = { x1, x2 }
        end
    end
    -- Below items
    local _, bottom = bounds(ops, 1)
    for _, it in ipairs(belowItems) do
        text(ops, it.text, it.x, math.max(bottom, 4) + it.size, it.size, it.font, "left")
    end

    sys.ops = ops
    local lo, hi = bounds(ops, 1)
    sys.top, sys.bottom = math.min(lo, -1), math.max(hi, 5)
end

---------------------------------------------------------------------------
-- Title block and emitting pixels
---------------------------------------------------------------------------

local function titleSizes(score, sp, opts)
    local base = math.min(opts.width, opts.height)
    local titlePx = math.max(math.min(3.0 * sp, base / 18), base / 36)
    local smallPx = math.max(math.min(1.6 * sp, base / 40), base / 70)
    return titlePx, smallPx
end

function M.titleHeight(score, sp, opts)
    local titlePx = titleSizes(score, sp, opts)
    return titlePx * 1.1 + sp * 0.6
end

--- One-line header: transposition label on the left, title in the middle,
-- composer(s) on the right; the title shrinks if it does not fit between them.
-- Drawn in pixel coordinates; returns its height.
function M.title(out, score, x, y, w, sp, opts)
    local titlePx, smallPx = titleSizes(score, sp, opts)
    local ops = {} -- built in pixels; emitted with a scale of 1
    local baseline = y + titlePx * 0.85
    local left = opts.label or ""
    local right = opts.composerLine or score.composer or ""
    right = right:gsub("%s*\n%s*", ", ")
    local labelPx = smallPx
    local leftW = left ~= "" and textWidth(left, labelPx, "roman") or 0
    local rightW = right ~= "" and textWidth(right, smallPx, "italic") or 0
    if rightW > w * 0.4 then -- very long composer credit: smaller
        local k = w * 0.4 / rightW
        rightW = rightW * k
        smallPx = smallPx * k
    end
    if left ~= "" then text(ops, left, x, baseline, labelPx, "roman", "left") end
    if right ~= "" then text(ops, right, x + w, baseline, smallPx, "italic", "right") end
    local pad = smallPx
    local lo, hi = x + leftW + pad, x + w - rightW - pad
    local title = score.title or ""
    local size = titlePx
    local tw = textWidth(title, size, "roman")
    if tw > hi - lo then
        size = size * (hi - lo) / tw
        tw = hi - lo
    end
    local cx = x + w / 2
    cx = math.max(lo + tw / 2, math.min(hi - tw / 2, cx))
    text(ops, title, cx, baseline, size, "roman", "center")
    M.emit(out, ops, 0, 0, 1)
    return M.titleHeight(score, sp, opts)
end

--- Convert system ops (sp, staff-relative) to page pixels.
function M.emit(out, ops, x0, y0, sp)
    for _, op in ipairs(ops) do
        local k = op[1]
        if k == "rect" then
            out[#out + 1] = { "rect", x0 + op[2] * sp, y0 + op[3] * sp, op[4] * sp, op[5] * sp }
        elseif k == "poly" then
            local pts = {}
            for i = 1, #op[2], 2 do
                pts[i] = x0 + op[2][i] * sp
                pts[i + 1] = y0 + op[2][i + 1] * sp
            end
            out[#out + 1] = { "poly", pts }
        elseif k == "glyph" then
            out[#out + 1] = { "glyph", op[2], x0 + op[3] * sp, y0 + op[4] * sp, op[5] * sp * 4 }
        elseif k == "text" then
            out[#out + 1] = { "text", op[2], x0 + op[3] * sp, y0 + op[4] * sp, op[5] * sp, op[6], op[7] }
        end
    end
end

M.chordStyle = "written"

--- Text sizes from the score's style (MuseScore: a font size of 5 pt is one staff
-- space when the text scales with the staff, as it does by default).
function M.applyStyle(style)
    style = style or {}
    local spatiumMm = tonumber(style.spatium) or 1.75
    local function size(name, defaultPt, lo, hi)
        local pt = tonumber(style[name .. "FontSize"]) or defaultPt
        local sp
        if style[name .. "FontSpatiumDependent"] == "0" then
            sp = pt * 0.3528 / spatiumMm -- fixed size in points
        else
            sp = pt / 5
        end
        return math.max(lo, math.min(hi, sp))
    end
    CHORD_SIZE = size("chordSymbolA", 10, 1.6, 3.2)
    TEXT_SIZE = size("staffText", 10, 1.5, 2.6)
    TEMPO_SIZE = size("tempo", 12, 1.6, 3.0)
    REHEARSAL_SIZE = size("rehearsalMark", 14, 2.2, 3.6)
end

return M
