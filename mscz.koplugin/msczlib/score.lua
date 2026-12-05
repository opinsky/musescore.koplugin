--[[--
Builds a score model from a parsed .mscx document (MuseScore 4.x; 3.x mostly works).

Model (times are ticks, quarter = 480):
score = {
  meta = { title, composer, ... }, style = { concertPitch = bool, chordStyle, ... },
  parts = { { name, instrumentId, transpose = { chromatic, diatonic } } },
  staves = { { part = n, measures = { measure, ... } } },
}
measure = {
  index, number (printed bar number), tick, len, timesig = {n, d} | nil (only on change),
  key = { concert, actual } | nil (only on change), irregular, startRepeat, endRepeat (count),
  marker = { type, label, text } list, jump = { text, jumpTo, playUntil, continueAt, playRepeats },
  voltas = { { endings = {1,2}, text, measures } } (started here), lineBreak, pageBreak,
  events = { ... } sorted by tick,
}
event kinds: chord, rest, harmony, rehearsal, text, tempo, clef, key, timesig, tuplet markers.
]]

local Xml = require("msczlib/xml")
local Chords = require("msczlib/chords")

local M = {}

local DIV = 480 -- internal ticks per quarter

local DURATION = {
    long = 16, breve = 8, whole = 4, half = 2, quarter = 1, eighth = 0.5,
    ["16th"] = 0.25, ["32nd"] = 0.125, ["64th"] = 0.0625, ["128th"] = 0.03125,
}

local function frac(s)
    local n, d = s:match("^%s*(%-?%d+)/(%d+)%s*$")
    if n then return tonumber(n) * 4 * DIV / tonumber(d) end
end

--- Ticks for a durationType with dots (no tuplet).
local function durTicks(dtype, dots)
    local q = DURATION[dtype]
    if not q then return nil end
    local t = q * DIV
    local add = t
    for _ = 1, dots or 0 do
        add = add / 2
        t = t + add
    end
    return t
end
M.durTicks = durTicks

--- Plain text of a MuseScore text node (<text>), with <sym> names kept as {sym}.
local function richText(node)
    if not node then return nil end
    local out, syms = {}, {}
    local function walk(n)
        for _, k in ipairs(n.kids) do
            if type(k) == "string" then
                out[#out + 1] = k
            elseif k.tag == "sym" then
                local s = k:text()
                syms[#syms + 1] = s
                out[#out + 1] = "{" .. s .. "}"
            elseif k.tag == "br" then
                out[#out + 1] = "\n"
            elseif k.tag ~= "font" then
                walk(k)
            end
        end
    end
    walk(node)
    local s = table.concat(out):gsub("^%s+", ""):gsub("%s+$", "")
    return s, syms
end
M.richText = richText

local function parseHarmony(h)
    -- MuseScore 4.4+ wraps root/name/bass in <harmonyInfo>; older files have
    -- <root>, <name>, <base> directly in <Harmony>.
    local info = h:child("harmonyInfo") or h
    local root = info:childNum("root")
    local bass = info:childNum("bass") or info:childNum("base")
    local name = info:childText("name") or ""
    local text = info:childText("text") or h:childText("text")
    local hy = { kind = "harmony", root = root, bass = bass, name = name,
                 text = text and richText(h:child("text")) or nil }
    -- Polychords / multiple harmonyInfo: keep only the first for now.
    if root then hy.parsed = Chords.parse(name) end
    return hy
end

local function parseNote(n)
    local note = {
        pitch = n:childNum("pitch"),
        tpc = n:childNum("tpc"),
        tpc2 = n:childNum("tpc2"),
    }
    note.tpc = note.tpc or n:childNum("tpc1")
    note.small = n:childNum("small", 0) == 1
    if note.tpc2 == nil then note.tpc2 = note.tpc end
    local acc = n:child("Accidental")
    if acc then
        note.accidental = acc:childText("subtype")
        note.accBracket = acc:childNum("bracket")
    end
    for sp in n:each("Spanner") do
        if sp.attr.type == "Tie" and sp:child("Tie") then note.tieStart = true end
        if sp.attr.type == "Tie" and sp:child("prev") then note.tieEnd = true end
    end
    -- MuseScore 3 style <Tie> directly in the note
    if n:child("Tie") then note.tieStart = true end
    if n:childNum("visible") == 0 then note.invisible = true end
    return note
end

local function stableSort(list, less)
    for i = 2, #list do
        local v, j = list[i], i - 1
        while j >= 1 and less(v, list[j]) do
            list[j + 1] = list[j]; j = j - 1
        end
        list[j + 1] = v
    end
end

local GRACE = { acciaccatura = true, appoggiatura = true, grace4 = true, grace16 = true,
                grace32 = true, grace8after = true, grace16after = true, grace32after = true }

local function readMeasure(mnode, ctx, idx)
    local m = {
        index = idx, tick = ctx.tick, events = {}, marker = {}, voltas = {},
        startRepeat = mnode:child("startRepeat") ~= nil,
        endRepeat = mnode:childNum("endRepeat"),
        irregular = mnode:childNum("irregular") == 1,
        noOffset = mnode:childNum("noOffset"),
    }
    local nominal = ctx.timesig.n * 4 * DIV / ctx.timesig.d
    m.len = mnode.attr.len and frac(mnode.attr.len) or nil

    for k in mnode:each() do
        if k.tag == "Marker" then
            local text = richText(k:child("text"))
            m.marker[#m.marker + 1] = { type = k:childText("markerType") or k:childText("subtype"),
                                        label = k:childText("label"), text = text }
        elseif k.tag == "Jump" then
            m.jump = { text = richText(k:child("text")), jumpTo = k:childText("jumpTo"),
                       playUntil = k:childText("playUntil"), continueAt = k:childText("continueAt"),
                       playRepeats = k:childNum("playRepeats") == 1 }
        elseif k.tag == "LayoutBreak" then
            local st = k:childText("subtype")
            if st == "line" then m.lineBreak = true
            elseif st == "page" then m.pageBreak = true
            elseif st == "section" then m.sectionBreak = true end
        end
    end

    local voiceNo = 0
    local maxTick = 0
    for v in mnode:each("voice") do
        voiceNo = voiceNo + 1
        local t = 0
        local tuplet -- { ratio actual/normal, id }
        local graceQueue = {}
        local function add(ev)
            ev.voice = voiceNo
            ev.tick = ev.tick or t
            m.events[#m.events + 1] = ev
        end
        for e in v:each() do
            local tag = e.tag
            if tag == "Chord" or tag == "Rest" then
                local dtype = e:childText("durationType")
                local dots = e:childNum("dots", 0)
                local d
                if dtype == "measure" then
                    d = e:childText("duration") and frac(e:childText("duration")) or (m.len or nominal)
                else
                    d = durTicks(dtype, dots)
                end
                local ev = { kind = tag == "Chord" and "chord" or "rest", durationType = dtype, dots = dots,
                             beamMode = e:childText("BeamMode"), stemDir = e:childText("StemDirection") }
                if e:childNum("visible") == 0 then ev.invisible = true end
                if e:childNum("small", 0) == 1 then ev.small = true end
                local isGrace
                for g in pairs(GRACE) do
                    if e:child(g) then isGrace = g end
                end
                if tag == "Chord" then
                    ev.notes = {}
                    local allSmall = true
                    for n in e:each("Note") do
                        local note = parseNote(n)
                        ev.notes[#ev.notes + 1] = note
                        if not note.small then allSmall = false end
                    end
                    -- "small" notes (cue-sized, e.g. optional or second-time notes)
                    if allSmall and #ev.notes > 0 then ev.small = true end
                    for a in e:each("Articulation") do
                        ev.articulations = ev.articulations or {}
                        ev.articulations[#ev.articulations + 1] = a:childText("subtype")
                    end
                    for sp in e:each("Spanner") do
                        if sp.attr.type == "Slur" then
                            if sp:child("Slur") then ev.slurStart = (ev.slurStart or 0) + 1 end
                            if sp:child("prev") then ev.slurEnd = (ev.slurEnd or 0) + 1 end
                        end
                    end
                end
                if isGrace then
                    ev.grace = isGrace
                    graceQueue[#graceQueue + 1] = ev
                else
                    if tuplet then
                        d = d * tuplet.normal / tuplet.actual
                        ev.tuplet = tuplet
                        tuplet.count = tuplet.count + 1
                    end
                    ev.duration = d
                    add(ev)
                    if #graceQueue > 0 then
                        ev.graces = graceQueue
                        for _, g in ipairs(graceQueue) do g.tick = ev.tick end
                        graceQueue = {}
                    end
                    t = t + d
                end
            elseif tag == "Tuplet" then
                tuplet = { normal = e:childNum("normalNotes", 2), actual = e:childNum("actualNotes", 3),
                           baseNote = e:childText("baseNote"), count = 0,
                           number = e:child("Number") and richText(e:child("Number"):child("text")) }
            elseif tag == "endTuplet" then
                tuplet = nil
            elseif tag == "location" then
                local f = e:childText("fractions")
                if f then t = t + frac(f) end
            elseif tag == "BarLine" then
                m.barline = e:childText("subtype")
            elseif tag == "Breath" then
                add({ kind = "breath", symbol = e:childText("symbol") })
            elseif tag == "Fermata" then
                add({ kind = "fermata", subtype = e:childText("subtype") })
            elseif tag == "Harmony" then
                add(parseHarmony(e))
            elseif tag == "RehearsalMark" then
                add({ kind = "rehearsal", text = richText(e:child("text")) })
            elseif tag == "StaffText" or tag == "SystemText" or tag == "Expression" then
                add({ kind = "text", text = richText(e:child("text")),
                      placement = e:childText("placement"), style = tag })
            elseif tag == "Tempo" then
                add({ kind = "tempo", text = richText(e:child("text")), tempo = e:childNum("tempo") })
            elseif tag == "Dynamic" then
                add({ kind = "dynamic", subtype = e:childText("subtype") })
            elseif tag == "Clef" then
                add({ kind = "clef", concert = e:childText("concertClefType"),
                      transposing = e:childText("transposingClefType") or e:childText("concertClefType"),
                      header = e:childNum("isHeader") == 1 })
            elseif tag == "KeySig" then
                local key = { kind = "key", concert = e:childNum("concertKey") or e:childNum("accidental"),
                              actual = e:childNum("actualKey") }
                key.concert = key.concert or 0
                key.actual = key.actual or key.concert
                add(key)
                if voiceNo == 1 then ctx.key = key end
            elseif tag == "TimeSig" then
                local ts = { kind = "timesig", n = e:childNum("sigN", 4), d = e:childNum("sigD", 4),
                             subtype = e:childNum("subtype") }
                add(ts)
                if voiceNo == 1 then
                    ctx.timesig = { n = ts.n, d = ts.d }
                    nominal = ts.n * 4 * DIV / ts.d
                end
            elseif tag == "Spanner" then
                if e.attr.type == "Volta" then
                    local vn = e:child("Volta")
                    if vn then
                        local endings = {}
                        for num in (vn:childText("endings") or ""):gmatch("%d+") do
                            endings[#endings + 1] = tonumber(num)
                        end
                        local nextLoc = e:child("next") and e:child("next"):child("location")
                        m.voltas[#m.voltas + 1] = {
                            endings = endings, text = vn:childText("beginText"),
                            measures = nextLoc and nextLoc:childNum("measures", 1) or 1,
                            -- MuseScore 4 writes endHookType only when set; the default is no end hook
                            open = vn:childNum("endHookType", 0) == 0,
                        }
                    end
                end
            end
        end
        if t > maxTick then maxTick = t end
    end
    stableSort(m.events, function(a, b) return a.tick < b.tick end)
    m.len = m.len or nominal
    m.timesigNominal = { n = ctx.timesig.n, d = ctx.timesig.d }
    m.actualLen = maxTick
    ctx.tick = ctx.tick + m.len
    return m
end

--- Build the model from .mscx source text plus optional score_style.mss text.
function M.fromMscx(mscxText, styleText)
    local doc = Xml.parse(mscxText)
    assert(doc.tag == "museScore", "not a MuseScore file")
    local score = {
        version = doc.attr.version,
        meta = {}, style = {}, parts = {}, staves = {},
    }
    local s = assert(doc:child("Score"), "no <Score>")
    for mt in s:each("metaTag") do score.meta[mt.attr.name] = mt:text() end

    -- Style: embedded <Style> (MS3) or score_style.mss (MS4)
    local styleNode = s:child("Style")
    if styleText then
        local ok, sdoc = pcall(Xml.parse, styleText)
        if ok then styleNode = sdoc:child("Style") or styleNode end
    end
    if styleNode then
        for k in styleNode:each() do score.style[k.tag] = k:text() end
    end
    score.concertPitch = score.style.concertPitch == "1"

    local staffPart = {}
    for p in s:each("Part") do
        local inst = p:child("Instrument")
        local part = {
            name = p:childText("trackName"),
            instrumentId = inst and inst:childText("instrumentId"),
            instrumentKey = inst and inst.attr.id,
            longName = inst and inst:childText("longName"),
            transposeTags = inst and inst:child("transposeChromatic") ~= nil,
            transpose = {
                chromatic = inst and inst:childNum("transposeChromatic", 0) or 0,
                diatonic = inst and inst:childNum("transposeDiatonic", 0) or 0,
            },
        }
        score.parts[#score.parts + 1] = part
        for _ in p:each("Staff") do staffPart[#staffPart + 1] = #score.parts end
    end

    for st in s:each("Staff") do
        local staff = { part = staffPart[#score.staves + 1] or 1, measures = {}, frames = {} }
        local ctx = { tick = 0, timesig = { n = 4, d = 4 }, key = nil }
        local number = 0
        local gap
        for k in st:each() do
            if k.tag == "HBox" then
                -- horizontal frame (usually before a coda): a gap in the staff
                gap = (gap or 0) + (k:childNum("width", 5) or 5)
            elseif k.tag == "Measure" then
                local m = readMeasure(k, ctx, #staff.measures + 1)
                m.gapBefore, gap = gap, nil
                if not m.irregular then number = number + 1 end
                m.number = math.max(number, 1)
                if m.noOffset then number = number + m.noOffset end
                staff.measures[#staff.measures + 1] = m
            elseif k.tag == "VBox" then
                for t in k:each("Text") do
                    local style, text = t:childText("style"), richText(t:child("text"))
                    staff.frames[#staff.frames + 1] = { style = style, text = text }
                    if style == "title" and not score.meta.titleText then score.meta.titleText = text end
                    if style == "composer" and not score.meta.composerText then score.meta.composerText = text end
                    if style == "subtitle" and not score.meta.subtitleText then score.meta.subtitleText = text end
                end
            end
        end
        score.staves[#score.staves + 1] = staff
    end
    local meta = score.meta
    score.title = meta.titleText or (meta.workTitle ~= "" and meta.workTitle ~= "Untitled score" and meta.workTitle) or nil
    score.composer = meta.composerText or (meta.composer ~= "" and meta.composer) or nil
    return score
end

return M
