--[[--
Horizontal spacing, line breaking and page layout.

All layout is done in staff spaces (sp). The page size is given in pixels; the
staff space in pixels is chosen to fit the requested number of pages, then every
drawing operation is converted to pixels.

Modes:
  "fit1"     whole score on one page
  "fit2"     whole score on two pages (split at a section boundary if possible)
  "sections" one page per section (A, B, C ...), each as large as it fits

In the fit modes, lines are balanced over the whole score (a section may start
mid-line, as in MuseScore). A horizontal frame (HBox) in the score, or a jump to
a coda without one, leaves a gap in the staff, after which the staff restarts
with clef and key signature.
]]

local Smufl = require("msczlib/smufl")
local Draw = require("msczlib/draw")
local Roadmap = require("msczlib/roadmap")
local Engrave = require("msczlib/engrave")

local G = Smufl.glyphs
local M = {}

local function gw(name) -- glyph width in sp
    local b = G[name].bbox
    return b[3] - b[1]
end

---------------------------------------------------------------------------
-- Measure spacing
---------------------------------------------------------------------------

--- Ideal space (sp) after a note of duration d ticks.
local function durSpace(d)
    local q = d / 480
    return 1.1 + 2.0 * q ^ 0.6
end

--- Compute segments (distinct ticks) and their minimal widths for a measure.
local function spaceMeasure(m)
    local segs, byTick = {}, {}
    local function seg(t)
        local s = byTick[t]
        if not s then
            s = { tick = t, items = {}, pre = 0, head = 0, post = 0, harmony = {} }
            byTick[t] = s
            segs[#segs + 1] = s
        end
        return s
    end
    for _, ev in ipairs(m.events) do
        if ev.kind == "chord" or ev.kind == "rest" then
            local s = seg(ev.tick)
            s.items[#s.items + 1] = ev
            local headW, pre, post = 1.3, 0, 0
            if ev.kind == "rest" then
                headW = gw(ev.glyph)
            else
                headW = gw(ev.heads[1].glyph)
                local accs = 0
                for _, h in ipairs(ev.heads) do
                    if h.acc then accs = accs + 1 end
                    if h.shifted then post = math.max(post, headW) end
                end
                if accs > 0 then pre = 0.3 + math.min(accs, 3) * 1.0 end
                if ev.flags > 0 and ev.stemUp and not ev.beam then post = math.max(post, 0.9) end
                if ev.graces then pre = pre + #ev.graces * 1.25 + 0.2 end
            end
            if (ev.dots or 0) > 0 then post = math.max(post, 0.4 + 0.6 * ev.dots) end
            s.pre = math.max(s.pre, pre)
            s.head = math.max(s.head, headW)
            s.post = math.max(s.post, post)
            s.dur = math.min(s.dur or 1e9, ev.duration or 480)
        elseif ev.kind == "harmony" then
            seg(ev.tick).harmony[#seg(ev.tick).harmony + 1] = ev
        end
    end
    table.sort(segs, function(a, b) return a.tick < b.tick end)
    -- Segments with only a chord symbol (a chord change in the middle of a long
    -- note) keep their own time slot, so the symbol sits at its beat.
    local width = 0.9 -- space after barline
    for i, s in ipairs(segs) do
        local nextTick = segs[i + 1] and segs[i + 1].tick or m.len
        local d = math.max(nextTick - s.tick, 1)
        if s.items[1] and s.items[1].durationType == "measure" then d = 480 end
        s.space = math.max(durSpace(d), s.head + s.post + 0.45)
        s.minSpace = s.head + s.post + 0.35
        -- chord symbol text needs room until the next chord symbol
        width = width + s.pre
        s.x = width
        width = width + s.space
    end
    -- Chord symbols must not overlap: push following segments if needed
    local lastEnd = -1e9
    for _, s in ipairs(segs) do
        if #s.harmony > 0 then
            local w = 0
            for _, h in ipairs(s.harmony) do w = w + Draw.harmonyWidth(h) + 0.6 end
            if s.x < lastEnd then
                local push = lastEnd - s.x
                s.space = s.space -- (kept for clarity)
                for _, t in ipairs(segs) do if t.x >= s.x then t.x = t.x + push end end
                width = width + push
            end
            lastEnd = s.x + w
        end
    end
    if #segs == 0 then width = 4 end
    m.segs = segs
    -- the last chord symbol must end before the next measure's first one
    if m.endRepeat then width = width + 0.9 end -- room for the repeat dots
    m.minWidth = math.max(width + 0.3, lastEnd + 0.8, 3)
    m.harmonyEnd = lastEnd
end

--- Width of a restarted staff after a gap: clef and key signature.
local function gapHeaderWidth(m)
    local w = 0.8 + gw(Engrave.clefInfo(m.clefAtStart).glyph) + 0.6
    if (m.keyAtStart or 0) ~= 0 then w = w + math.abs(m.keyAtStart) * 1.0 + 0.4 end
    return w
end

--- Width of what a measure needs before its notes (gap before a coda, start
-- repeat, key/time changes). first: the measure starts the line (no gap).
local function measurePrefix(m, first)
    local w = 0
    local gap = not first and m.gap
    if gap then w = w + m.gap + gapHeaderWidth(m) end
    if m.startRepeat then w = w + 1.7 end
    if m.keyChange and m.index > 1 and not gap then w = w + math.max(math.abs(m.keyChange), 1) * 1.0 + 1.3 end
    if m.timesigChange and m.index > 1 then w = w + 2.4 end
    return w
end

--- Gaps in the staff: an HBox before a measure (its width in sp), or before a
-- coda that is reached by a jump (D.S./D.C. al Coda) when the score has no HBox.
local function markGaps(staff)
    for i, m in ipairs(staff.measures) do
        m.gap = nil
        if i > 1 then
            if m.gapBefore then
                m.gap = math.max(2, math.min(8, m.gapBefore))
            elseif staff.measures[i - 1].jump then
                for _, mk in ipairs(m.marker) do
                    if not Roadmap.isToMarker(mk) and (mk.type or mk.label or ""):lower():find("coda") then
                        m.gap = 4
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- System headers
---------------------------------------------------------------------------

local function headerWidth(m, first)
    local w = 0.8 + gw(Engrave.clefInfo(m.clefAtStart).glyph) + 0.6
    if (m.keyAtStart or 0) ~= 0 then
        local k = m.keyAtStart or 0
        w = w + math.abs(k) * 1.0 + 0.4
    end
    if first or m.timesigChange then w = w + 2.4 end
    return w
end

---------------------------------------------------------------------------
-- Line breaking: balanced systems per chunk (section)
---------------------------------------------------------------------------

local function breakChunk(measures, width, firstOfScore, indent, fill_last)
    local n = #measures
    -- best[i] = minimal cost to lay out measures 1..i
    local best, from = { [0] = 0 }, {}
    for i = 1, n do
        best[i] = math.huge
        local w = 0
        for j = i, 1, -1 do
            local m = measures[j]
            w = w + m.minWidth + measurePrefix(m, false)
            local hw = headerWidth(measures[j], firstOfScore and j == 1)
            local lineW = w - measurePrefix(m, false) + measurePrefix(m, true)
            local fill = (lineW + hw + ((firstOfScore and j == 1) and indent or 0)) / width
            if fill > 1.0 and j < i then break end
            local cost
            if fill > 1.0 then
                cost = 1e6 * fill -- a single overfull measure: must accept
            else
                local slack = 1 - fill
                -- the last line may be looser, unless it is stretched to the edge too
                if i == n and not fill_last then slack = slack * 0.5 end
                cost = slack * slack * 100 + 1
            end
            if best[j - 1] + cost < best[i] then
                best[i] = best[j - 1] + cost
                from[i] = j
            end
        end
    end
    local systems, i = {}, n
    while i > 0 do
        local j = from[i]
        local sys = {}
        for k = j, i do sys[#sys + 1] = measures[k] end
        table.insert(systems, 1, sys)
        i = j - 1
    end
    return systems
end

--- Split the staff into chunks that start on a new line: each section, with any
-- measures before the first rehearsal mark (pickup, intro) kept with the first chunk.
local function chunks(staff)
    local secs = Roadmap.sections(staff)
    local starts = {}
    for _, s in ipairs(secs) do starts[s.measure] = s.label end
    local out, cur = {}, nil
    for _, m in ipairs(staff.measures) do
        if starts[m.index] and cur and #cur.measures > 0 and not (#out == 0 and cur.label == nil and #cur.measures <= 1) then
            out[#out + 1] = cur
            cur = nil
        end
        if not cur then cur = { label = starts[m.index], measures = {} } end
        if starts[m.index] and not cur.label then cur.label = starts[m.index] end
        cur.measures[#cur.measures + 1] = m
    end
    if cur then out[#out + 1] = cur end
    return out
end
M.chunks = chunks

---------------------------------------------------------------------------
-- Full layout for a staff-space size
---------------------------------------------------------------------------

--- Position the measures of a line across the system width. Only the notes are
-- stretched; gaps, repeat signs and signatures keep their width.
local function placeLine(line, widthSp, isFirst, isLast, fill)
    local hw = headerWidth(line[1], isFirst)
    local natural, fixed = 0, 0
    for mi, m in ipairs(line) do
        natural = natural + m.minWidth
        fixed = fixed + measurePrefix(m, mi == 1)
    end
    local avail = widthSp - hw - fixed
    local stretch = avail / natural
    if isLast and not fill and natural / avail < 0.65 then stretch = math.min(stretch, 1.35) end
    local x = hw
    for mi, m in ipairs(line) do
        local pre = measurePrefix(m, mi == 1)
        local w = m.minWidth * stretch + pre
        m.drawGap = mi > 1 and m.gap or nil
        m.layoutX = x
        m.layoutW = w
        m.notesX = x + pre
        local scale = (w - pre) / m.minWidth
        for _, s in ipairs(m.segs) do s.lx = m.notesX + s.x * scale end
        x = x + w
    end
    return hw, stretch, x
end

--- Vertical extent of each measure on its own (drawn once per layout). A system's
-- height is estimated from its measures' extents while searching for the staff
-- size, so only the final layout is actually drawn.
local function measureExtents(score, staff, ctx)
    for _, m in ipairs(staff.measures) do
        local line = { m }
        local hw, stretch, used = placeLine(line, m.minWidth + measurePrefix(m, true) + headerWidth(m, m == ctx.firstMeasure),
            m == ctx.firstMeasure, false)
        local sys = { measures = line, header = hw, width = used, stretch = stretch, usedWidth = used,
                      first = m == ctx.firstMeasure, chunkStart = false }
        Draw.system(score, sys, ctx)
        m.extTop, m.extBottom = sys.top, sys.bottom
    end
end

--- Lay out systems for chunks at width (sp). With measureOnly, systems get estimated
-- heights and nothing is drawn; otherwise each system is drawn (sys.ops).
local function layoutSystems(score, chunkList, widthSp, ctx, measureOnly)
    local systems = {}
    for _, chunk in ipairs(chunkList) do
        local lines = breakChunk(chunk.measures, widthSp, ctx.firstMeasure == chunk.measures[1], ctx.indent, ctx.fill)
        for li, line in ipairs(lines) do
            local isFirst = line[1] == ctx.firstMeasure
            -- The first line of the score is indented, as in MuseScore
            local indent = isFirst and ctx.indent or 0
            local sys = { measures = line, width = widthSp - indent, first = isFirst, chunk = chunk, indent = indent,
                          chunkStart = (li == 1), lastOfScore = line[#line] == ctx.lastMeasure,
                          sectionStart = ctx.sectionAt[line[1].index] ~= nil }
            if measureOnly then
                local top, bottom = -1, 5
                for _, m in ipairs(line) do
                    top = math.min(top, m.extTop); bottom = math.max(bottom, m.extBottom)
                end
                sys.top, sys.bottom = top, bottom
            else
                sys.header, sys.stretch, sys.usedWidth = placeLine(line, widthSp - indent, isFirst, li == #lines, ctx.fill)
                Draw.system(score, sys, ctx)
            end
            systems[#systems + 1] = sys
        end
    end
    return systems
end

--- Stack systems into one page; returns total height in sp.
local function stackHeight(systems, withHeader)
    local h = withHeader and 0 or 0
    for i, s in ipairs(systems) do
        h = h + (s.bottom - s.top) + (i > 1 and 1.2 or 0)
    end
    return h
end

--- Lay out the score for page size (px) and mode. Returns { pages = { { ops } }, toc }.
function M.layout(score, opts)
    local W, H = opts.width, opts.height
    local mode = opts.mode or "fit1"
    local staff = score.staves[1]
    for _, m in ipairs(staff.measures) do spaceMeasure(m) end
    markGaps(staff)
    local sections = Roadmap.sections(staff)
    local sectionAt = {}
    for _, s in ipairs(sections) do sectionAt[s.measure] = s.label end
    local ctx = { firstMeasure = staff.measures[1], lastMeasure = staff.measures[#staff.measures],
                  score = score, opts = opts, sectionAt = sectionAt }
    -- Fit modes fill the page: every line reaches the right edge and the
    -- systems spread down to the bottom
    ctx.fill = mode ~= "sections"
    -- First-line indent from the score's style (MuseScore default: on, 5 sp)
    local st = score.style or {}
    ctx.indent = st.enableIndentationOnFirstSystem == "0" and 0
        or math.min(tonumber(st.firstSystemIndentationValue) or 5, 10)
    -- Almost no margin: the score uses the whole screen
    local margin = 2
    local innerW, innerH = W - 2 * margin, H - 2 * margin
    local allChunks
    if mode == "sections" then
        allChunks = chunks(staff)
    else
        allChunks = { { measures = staff.measures } }
    end
    measureExtents(score, staff, ctx)

    -- Try a staff space (px); returns pages (list of lists of systems) or nil if too big.
    -- With draw = false, heights are estimated and nothing is drawn.
    local function attempt(sp, chunkList, nPages, withTitle, draw)
        local widthSp = innerW / sp
        local systems = layoutSystems(score, chunkList, widthSp, ctx, not draw)
        local titleH = withTitle and Draw.titleHeight(score, sp, opts) / sp or 0
        local availSp = innerH / sp
        if nPages == 1 then
            local h = titleH + stackHeight(systems)
            return h <= availSp and { systems } or nil, h
        end
        -- Two pages: try splitting at chunk boundaries first, then anywhere
        local bestSplit, bestMax
        for pass = 1, 2 do
            for k = 1, #systems - 1 do
                if pass == 2 or systems[k + 1].sectionStart then
                    local a, b = {}, {}
                    for i = 1, k do a[#a + 1] = systems[i] end
                    for i = k + 1, #systems do b[#b + 1] = systems[i] end
                    local ha, hb = titleH + stackHeight(a), stackHeight(b)
                    if ha <= availSp and hb <= availSp then
                        local mx = math.max(ha, hb)
                        if not bestMax or mx < bestMax then bestMax, bestSplit = mx, k end
                    end
                end
            end
            if bestSplit then break end
        end
        if not bestSplit then return nil end
        local a, b = {}, {}
        for i = 1, bestSplit do a[#a + 1] = systems[i] end
        for i = bestSplit + 1, #systems do b[#b + 1] = systems[i] end
        return { a, b }
    end

    local function search(chunkList, nPages, withTitle)
        local maxSp = math.min(W, H) / (opts.maxStaffDivisor or 42)
        local minSp = math.max(6, math.min(W, H) / 220)
        local lo
        if attempt(maxSp, chunkList, nPages, withTitle, false) then
            lo = maxSp
        else
            local hi = maxSp
            lo = minSp
            for _ = 1, 14 do
                local mid = (lo + hi) / 2
                if attempt(mid, chunkList, nPages, withTitle, false) then lo = mid else hi = mid end
            end
        end
        -- Draw at the chosen size; the estimate can be slightly optimistic, so step
        -- down until the drawn systems really fit.
        for _ = 1, 8 do
            local final = attempt(lo, chunkList, nPages, withTitle, true)
            if final then return final, lo end
            if lo <= minSp then break end
            lo = math.max(minSp, lo * 0.985)
        end
        -- Does not fit even at the minimum size: overflow onto extra pages
        local systems = layoutSystems(score, chunkList, innerW / minSp, ctx, false)
        local titleSp = withTitle and Draw.titleHeight(score, minSp, opts) / minSp or 0
        return M.paginateOverflow(systems, innerH / minSp, titleSp), minSp
    end

    local result = { pages = {}, toc = {}, mode = mode }
    local pageSpecs = {}
    if mode == "sections" and #allChunks > 1 then
        for ci, ch in ipairs(allChunks) do
            local pages, sp = search({ ch }, 1, ci == 1)
            pageSpecs[#pageSpecs + 1] = { systems = pages[1], sp = sp, title = ci == 1 }
            for k = 2, #pages do pageSpecs[#pageSpecs + 1] = { systems = pages[k], sp = sp } end
        end
    else
        local n = (mode == "fit2") and 2 or 1
        local pages, sp = search(allChunks, n, true)
        if not pages and n == 2 then pages, sp = search(allChunks, 1, true) end
        local maxSp = math.min(W, H) / (opts.maxStaffDivisor or 42)
        for k, sysList in ipairs(pages) do
            -- Spread all leftover height, unless the music is already at its
            -- largest size (a short piece), where big gaps would look odd
            pageSpecs[#pageSpecs + 1] = { systems = sysList, sp = sp, title = k == 1,
                                          fill = sp < maxSp * 0.999 }
        end
    end

    -- Render each page to pixel operations
    for pi, spec in ipairs(pageSpecs) do
        local sp = spec.sp
        local ops = {}
        local y = margin
        if spec.title then
            y = y + Draw.title(ops, score, margin, y, innerW, sp, opts)
        end
        -- Distribute leftover vertical space a little between systems (max 1.5 sp each)
        local used = stackHeight(spec.systems) * sp
        local free = innerH - (y - margin) - used
        local extra = 0
        if #spec.systems > 1 then
            extra = free / (#spec.systems - 1)
            if not spec.fill then extra = math.min(extra, 2.5 * sp) end
        end
        if extra < 0 then extra = 0 end
        for i, sys in ipairs(spec.systems) do
            if i > 1 then y = y + 1.2 * sp + extra end
            local staffTop = y - sys.top * sp
            Draw.emit(ops, sys.ops, margin + (sys.indent or 0) * sp, staffTop, sp)
            -- Table of contents: the line where each section starts
            for _, m in ipairs(sys.measures) do
                local label = sectionAt[m.index]
                if label then result.toc[#result.toc + 1] = { title = label, page = pi, y = y } end
            end
            y = y + (sys.bottom - sys.top) * sp
        end
        result.pages[pi] = { ops = ops, sp = sp }
    end
    return result
end

--- Overflow: when even the minimum size does not fit, fill pages in order.
function M.paginateOverflow(systems, availSp, titleSp)
    local pages, cur, h = {}, {}, titleSp
    for _, s in ipairs(systems) do
        local sh = (s.bottom - s.top) + (#cur > 0 and 1.2 or 0)
        if #cur > 0 and h + sh > availSp then
            pages[#pages + 1] = cur
            cur, h = {}, 0
            sh = s.bottom - s.top
        end
        cur[#cur + 1] = s
        h = h + sh
    end
    if #cur > 0 then pages[#pages + 1] = cur end
    return pages
end

return M
