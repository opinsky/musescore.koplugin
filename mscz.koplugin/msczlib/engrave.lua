--[[--
Engraving decisions that do not depend on horizontal position: staff positions,
accidentals, note heads, stem directions, beam groups, flags, ties.

Staff positions ("pos") are in half staff-spaces below the top staff line:
top line = 0, middle line = 4, bottom line = 8.
]]

local Pitch = require("msczlib/pitch")

local M = {}

-- Diatonic position (C4 = 28) of the top staff line, and where the clef glyph sits.
M.CLEFS = {
    G    = { top = 38, glyph = "gClef",    pos = 6, label = "Treble" },
    G8vb = { top = 31, glyph = "gClef8vb", pos = 6, label = "Treble 8vb" },
    G8va = { top = 45, glyph = "gClef8va", pos = 6, label = "Treble 8va" },
    F    = { top = 26, glyph = "fClef",    pos = 2, label = "Bass" },
    F8vb = { top = 19, glyph = "fClef8vb", pos = 2, label = "Bass 8vb" },
    C1   = { top = 36, glyph = "cClef",    pos = 8, label = "Soprano" },
    C3   = { top = 32, glyph = "cClef",    pos = 4, label = "Alto (viola)" },
    C4   = { top = 30, glyph = "cClef",    pos = 2, label = "Tenor" },
}
-- MuseScore clef type names that map onto ours
local CLEF_ALIASES = { G2 = "G", ["G8vb"] = "G8vb", G_8vb = "G8vb", ["G8va"] = "G8va", F4 = "F", F = "F",
    F8vb = "F8vb", F_8vb = "F8vb", C3 = "C3", C4 = "C4", C1 = "C1", G = "G" }
function M.clefInfo(name)
    return M.CLEFS[CLEF_ALIASES[name or "G"] or name] or M.CLEFS.G
end

local SHARP_ORDER = { 13, 14, 15, 16, 17, 18, 19 } -- F C G D A E B as natural TPCs
local SHARPS_TREBLE = { 0, 3, -1, 2, 5, 1, 4 }      -- F5 C5 G5 D5 A4 E5 B4
local FLATS_TREBLE = { 4, 1, 5, 2, 6, 3, 7 }        -- B4 E5 A4 D5 G4 C5 F4

--- Staff positions of a key signature's accidentals for a clef.
function M.keyPositions(key, clef)
    local shift = (clef.top - 38) % 7
    if shift > 3 then shift = shift - 7 end
    local list, out = key > 0 and SHARPS_TREBLE or FLATS_TREBLE, {}
    for i = 1, math.abs(key) do
        local p = list[i] + shift
        if p < -2 then p = p + 7 elseif p > 8 then p = p - 7 end
        out[i] = p
    end
    return out
end

--- Alteration of each diatonic step (0 = C .. 6 = B) in a key.
local function keyAlters(key)
    local alt = { [0] = 0, 0, 0, 0, 0, 0, 0 }
    if key > 0 then
        for i = 1, key do alt[Pitch.step(SHARP_ORDER[i] + 0)] = 1 end
    elseif key < 0 then
        for i = 1, -key do alt[Pitch.step(SHARP_ORDER[8 - i])] = -1 end
    end
    return alt
end
M.keyAlters = keyAlters

local HEAD = { whole = "noteheadWhole", breve = "noteheadWhole", half = "noteheadHalf" }
local FLAGS = { eighth = 1, ["16th"] = 2, ["32nd"] = 3, ["64th"] = 4, ["128th"] = 5 }
M.FLAGS = FLAGS
local REST = { measure = "restWhole", whole = "restWhole", breve = "restWhole", half = "restHalf",
    quarter = "restQuarter", eighth = "rest8th", ["16th"] = "rest16th", ["32nd"] = "rest32nd", ["64th"] = "rest64th" }
local ACC = { [-2] = "accidentalDoubleFlat", [-1] = "accidentalFlat", [0] = "accidentalNatural",
    [1] = "accidentalSharp", [2] = "accidentalDoubleSharp" }

--- Beat length in ticks for default beaming.
local function beatTicks(ts)
    local unit = 1920 / ts.d
    if ts.d >= 8 and ts.n % 3 == 0 and ts.n > 3 then return unit * 3 end
    if ts.d == 2 then return 480 end -- beam by quarter in cut time
    return unit
end

--- Engrave the measures of one staff in place (display fields must be set by
-- Transpose.apply first). opts.clef overrides the clef.
function M.engraveStaff(staff, opts)
    opts = opts or {}
    local clef = M.clefInfo(opts.clef)
    local clefName = opts.clef or "G"
    local key = 0
    local ts = { n = 4, d = 4 }
    local prevNotesByPitch = {}     -- for ties: dPitch -> note waiting for its tie end
    for mi, m in ipairs(staff.measures) do
        m.clefAtStart = clefName
        m.keyAtStart = key
        local alters = keyAlters(key)
        local accState = {}         -- diatonic -> alteration shown in this measure
        local chords = {}
        -- Two or more voices with visible notes/rests: voice 1 (and 3) stems up,
        -- voice 2 (and 4) down, rests moved out of the way, beams per voice.
        m.multiVoice = false
        for _, ev in ipairs(m.events) do
            if (ev.kind == "chord" or ev.kind == "rest") and not ev.invisible and (ev.voice or 1) > 1 then
                m.multiVoice = true
            end
        end
        for _, ev in ipairs(m.events) do
            if ev.kind == "clef" then
                if not opts.clef then
                    local c = ev.dClef or "G"
                    if ev.tick == 0 then
                        m.clefAtStart = c
                    else
                        ev.clefChange = c
                    end
                    clefName = c
                    clef = M.clefInfo(c)
                end
            elseif ev.kind == "key" then
                if ev.tick == 0 then
                    if mi == 1 or ev.dKey ~= key then m.keyChange = ev.dKey end
                    m.keyAtStart = ev.dKey
                end
                key = ev.dKey
                alters = keyAlters(key)
            elseif ev.kind == "timesig" then
                ts = { n = ev.n, d = ev.d, subtype = ev.subtype }
                m.timesigChange = ts
            end
            local function engraveChord(c, grace)
                c.heads = {}
                for _, n in ipairs(c.notes) do
                    local dia = Pitch.diatonic(n.dPitch, n.dTpc)
                    local pos = clef.top - dia
                    local alt = Pitch.alter(n.dTpc)
                    local cur = accState[dia]
                    if cur == nil then cur = alters[Pitch.step(n.dTpc)] end
                    local acc
                    if n.tieEnd and prevNotesByPitch[n.dPitch] then
                        -- continuation of a tie: no accidental, but it sets the state
                        accState[dia] = alt
                    elseif alt ~= cur or n.accidental and n.accBracket == 1 then
                        acc = ACC[alt]
                        accState[dia] = alt
                    end
                    local head = { pos = pos, glyph = HEAD[c.durationType] or "noteheadBlack",
                                   acc = acc, note = n }
                    c.heads[#c.heads + 1] = head
                    if n.tieStart then prevNotesByPitch[n.dPitch] = { head = head, chord = c } end
                    if n.tieEnd and prevNotesByPitch[n.dPitch] then
                        local start = prevNotesByPitch[n.dPitch]
                        start.head.tieTo = { head = head, chord = c }
                        prevNotesByPitch[n.dPitch] = nil
                    end
                end
                table.sort(c.heads, function(a, b) return a.pos > b.pos end) -- bottom first
                local minPos, maxPos = 99, -99
                for _, h in ipairs(c.heads) do
                    minPos = math.min(minPos, h.pos); maxPos = math.max(maxPos, h.pos)
                end
                c.minPos, c.maxPos = minPos, maxPos
                c.flags = FLAGS[c.durationType] or 0
                c.hasStem = c.durationType ~= "whole" and c.durationType ~= "breve" and c.durationType ~= "measure"
                if grace then c.small = true end -- (score "small" notes keep their flag)
                if c.stemDir == "up" then c.stemUp = true
                elseif c.stemDir == "down" then c.stemUp = false
                elseif m.multiVoice then c.stemUp = (c.voice or 1) % 2 == 1
                else c.stemUp = (maxPos - 4) > (4 - minPos) or (maxPos - 4) == (4 - minPos) and false end
                if grace then c.stemUp = true end
                -- Seconds: displace the upper note of a step to the other side of the stem
                for i = 2, #c.heads do
                    if c.heads[i - 1].pos - c.heads[i].pos == 1 and not c.heads[i - 1].shifted then
                        c.heads[i].shifted = true
                    end
                end
            end
            ev.measure = m
            if ev.kind == "chord" then
                if ev.graces then
                    for _, g in ipairs(ev.graces) do engraveChord(g, true) end
                end
                engraveChord(ev, false)
                chords[#chords + 1] = ev
            elseif ev.kind == "rest" then
                ev.glyph = REST[ev.durationType] or "restQuarter"
                chords[#chords + 1] = ev
            end
        end
        m.key = key
        m.clefEnd = clefName
        m.timesig = ts
        if m.multiVoice then
            -- beam each voice on its own
            local byVoice, order = {}, {}
            for _, c in ipairs(chords) do
                local v = c.voice or 1
                if not byVoice[v] then byVoice[v] = {}; order[#order + 1] = v end
                byVoice[v][#byVoice[v] + 1] = c
            end
            local all = {}
            for _, v in ipairs(order) do
                M.beamMeasure(m, byVoice[v], ts, v % 2 == 1)
                for _, g in ipairs(m.beams) do all[#all + 1] = g end
            end
            m.beams = all
        else
            M.beamMeasure(m, chords, ts)
        end
    end
end

--- Group chords into beams and settle stem directions per group.
function M.beamMeasure(m, items, ts, voiceUp)
    local beat = beatTicks(ts)
    local groups, cur = {}, nil
    local function close()
        if cur and #cur >= 2 then groups[#groups + 1] = cur end
        if cur and #cur == 1 then cur[1].beam = nil end
        cur = nil
    end
    for _, c in ipairs(items) do
        local beamable = c.kind == "chord" and c.flags > 0 and not c.invisible
        local mode = c.beamMode
        if not beamable or mode == "no" then
            close()
        else
            local startNew = false
            if cur == nil then
                startNew = true
            elseif mode == "begin" then
                startNew = true
            elseif mode == "mid" or mode == "begin32" or mode == "begin64" or mode == "end" then
                startNew = false
            else
                -- automatic: stay within one beat
                local first = cur[1]
                if math.floor(c.tick / beat) ~= math.floor(first.tick / beat) then startNew = true end
            end
            if startNew then
                close()
                cur = {}
            end
            cur[#cur + 1] = c
            if mode == "end" then close() end
        end
    end
    close()
    m.beams = groups
    for _, g in ipairs(groups) do
        local minPos, maxPos, forced = 99, -99, nil
        for _, c in ipairs(g) do
            minPos = math.min(minPos, c.minPos); maxPos = math.max(maxPos, c.maxPos)
            if c.stemDir == "up" then forced = true elseif c.stemDir == "down" then forced = false end
        end
        local up = (maxPos - 4) > (4 - minPos)
        if voiceUp ~= nil then up = voiceUp end
        if forced ~= nil then up = forced end
        for _, c in ipairs(g) do
            c.stemUp = up
            c.beam = g
        end
        g.up = up
    end
end

return M
