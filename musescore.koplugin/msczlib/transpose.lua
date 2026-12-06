--[[--
Display transposition: decides, for the current settings, how every note, key
signature and chord symbol is spelled. The model keeps concert pitch; this module
writes display fields next to it:

  note.dPitch, note.dTpc      written MIDI pitch and spelling
  key event .dKey             key signature shown
  harmony .dRoot, .dBass      chord symbol spelling
  clef event .dClef           clef shown

Settings:
  notes   = "file" (as the file's instrument reads it) | "concert" | preset key from M.presets
  chords  = "follow" (same as the notes) | "concert"
  shift   = semitones to transpose the whole piece (sounding), default 0
  shiftFifths = the same interval on the line of fifths (e.g. from M.keyShift);
            when absent it is derived from shift with the usual spelling
  octave  = extra octaves for the notes, default 0
  clef    = nil (automatic) | "G" | "G8vb" | "F" | "C3" | "C4"
]]

local Pitch = require("msczlib/pitch")

local M = {}

-- Sounding interval (chromatic, diatonic) of the written part, MuseScore convention.
M.presets = {
    { key = "C",      label = "C (concert)",                      chromatic = 0,   diatonic = 0 },
    { key = "Bb",     label = "B\u{266D} (clarinet, trumpet, soprano sax)", chromatic = -2, diatonic = -1 },
    { key = "Eb",     label = "E\u{266D} (alto sax)",             chromatic = -9,  diatonic = -5 },
    { key = "BbTen",  label = "B\u{266D} tenor sax",              chromatic = -14, diatonic = -8 },
    { key = "EbBari", label = "E\u{266D} baritone sax",           chromatic = -21, diatonic = -12 },
    { key = "F",      label = "F (horn)",                         chromatic = -7,  diatonic = -4 },
    { key = "A",      label = "A (clarinet in A)",                chromatic = -3,  diatonic = -2 },
    { key = "C8vb",   label = "C, octave lower (guitar)",         chromatic = -12, diatonic = -7 },
}
M.presetByKey = {}
for _, p in ipairs(M.presets) do M.presetByKey[p.key] = p end

-- Instruments whose file may lack <transposeChromatic>; MuseScore then uses its
-- built-in instrument definition. Matched against <instrumentId> and <Instrument id>.
local KNOWN = {
    ["wind.reed.clarinet.bflat"] = "Bb", ["bb-clarinet"] = "Bb",
    ["wind.reed.clarinet.a"] = "A", ["a-clarinet"] = "A",
    ["wind.reed.clarinet.eflat"] = { chromatic = 3, diatonic = 2 }, ["eb-clarinet"] = { chromatic = 3, diatonic = 2 },
    ["wind.reed.clarinet.bass"] = { chromatic = -14, diatonic = -8 }, ["bass-clarinet"] = { chromatic = -14, diatonic = -8 },
    ["wind.reed.saxophone.soprano"] = "Bb", ["soprano-saxophone"] = "Bb",
    ["wind.reed.saxophone.alto"] = "Eb", ["alto-saxophone"] = "Eb",
    ["wind.reed.saxophone.tenor"] = "BbTen", ["tenor-saxophone"] = "BbTen",
    ["wind.reed.saxophone.baritone"] = "EbBari", ["baritone-saxophone"] = "EbBari",
    ["brass.trumpet.bflat"] = "Bb", ["bb-trumpet"] = "Bb",
    ["brass.flugelhorn"] = "Bb", ["flugelhorn"] = "Bb",
    ["brass.cornet"] = "Bb", ["bb-cornet"] = "Bb",
    ["brass.french-horn"] = "F", ["horn"] = "F",
    ["pluck.guitar.acoustic"] = "C8vb", ["pluck.guitar.nylon-string"] = "C8vb",
    ["pluck.guitar.electric"] = "C8vb", ["guitar-nylon"] = "C8vb", ["guitar-steel"] = "C8vb",
    ["pluck.guitar.7-string"] = "C8vb",
    ["pluck.bass.electric"] = "C8vb", ["bass-guitar"] = "C8vb",
    ["wind.flutes.flute.piccolo"] = { chromatic = 12, diatonic = 7 },
    ["pluck.cavaquinho"] = "C", ["pluck.mandolin"] = "C", ["pluck.bandolim"] = "C",
}

local NAME_HINTS = { -- lower-cased trackName / longName fragments
    { "tenor sax", "BbTen" }, { "sax tenor", "BbTen" }, { "sax. tenor", "BbTen" },
    { "baritone sax", "EbBari" }, { "sax bar", "EbBari" },
    { "alto sax", "Eb" }, { "sax alto", "Eb" }, { "sax. alto", "Eb" },
    { "soprano sax", "Bb" }, { "sax soprano", "Bb" },
    { "clarinet in a", "A" }, { "clarinete em l", "A" },
    { "clarinet", "Bb" }, { "clarinete", "Bb" }, { "trumpet", "Bb" }, { "trompete", "Bb" },
    { "flugel", "Bb" }, { "horn in f", "F" }, { "trompa", "F" },
}

local function resolve(v)
    if type(v) == "string" then
        local p = M.presetByKey[v]
        return { chromatic = p.chromatic, diatonic = p.diatonic }
    end
    return v
end

--- The written-part interval of a part, with where it came from.
-- Order: explicit tags, instrument id, note spellings (tpc vs tpc2), name.
function M.partInterval(score, partIndex)
    local part = score.parts[partIndex]
    if part.transposeTags and (part.transpose.chromatic ~= 0 or part.transpose.diatonic ~= 0) then
        return part.transpose, "tags"
    end
    for _, id in ipairs({ part.instrumentId or "", part.instrumentKey or "" }) do
        if KNOWN[id] then return resolve(KNOWN[id]), "instrument" end
    end
    -- Infer from the spelling difference in the notes
    local counts = {}
    for _, st in ipairs(score.staves) do
        if st.part == partIndex then
            for _, m in ipairs(st.measures) do
                for _, ev in ipairs(m.events) do
                    if ev.notes then
                        for _, n in ipairs(ev.notes) do
                            if n.tpc and n.tpc2 then
                                local d = n.tpc2 - n.tpc
                                counts[d] = (counts[d] or 0) + 1
                            end
                        end
                    end
                end
            end
        end
    end
    local best, bestN = 0, 0
    for d, n in pairs(counts) do if n > bestN then best, bestN = d, n end end
    if best ~= 0 then
        -- written = concert + best fifths; sounding interval is the opposite, taken downwards
        local chrom = -((best * 7) % 12)
        local dia = -((best * 4) % 7)
        return { chromatic = chrom, diatonic = dia }, "spelling"
    end
    local name = ((part.name or "") .. " " .. (part.longName or "")):lower()
    for _, h in ipairs(NAME_HINTS) do
        if name:find(h[1], 1, true) then return resolve(h[2]), "name" end
    end
    return { chromatic = 0, diatonic = 0 }, "none"
end

--- Fifths shift from concert spelling to the spelling stored for chord symbols.
-- MuseScore stores chord roots in the view the score was saved in: concert pitch,
-- or (style concertPitch = 0) written for the part's instrument.
local function chordStoreFifths(score, interval)
    if score.concertPitch then return 0 end
    return -Pitch.fifthsForInterval(interval.chromatic, interval.diatonic)
end

local CLEF_FOR_OCTAVE = { G = "G", F = "F" }

--- Spelling of a stored TPC moved `delta` fifths. A moved note or chord gets no
-- double sharps or flats; an unmoved one keeps the spelling written in the file.
local function respell(tpc, delta)
    if delta == 0 then return tpc end
    return Pitch.simplify(tpc + delta)
end

--- Apply settings; fills display fields in the model. Returns a summary table.
function M.apply(score, settings)
    settings = settings or {}
    local summary = { parts = {} }
    for pi, _ in ipairs(score.parts) do
        local fileInt, source = M.partInterval(score, pi)
        local target
        local useFileSpelling = false
        if settings.notes == nil or settings.notes == "file" then
            target = fileInt
            useFileSpelling = (settings.shift or 0) == 0 and (settings.shiftFifths or 0) == 0
        elseif settings.notes == "concert" then
            target = { chromatic = 0, diatonic = 0 }
        else
            target = resolve(settings.notes)
        end
        local shiftC, shiftD = Pitch.intervalFromSemitones(settings.shift or 0)
        local shiftF = settings.shiftFifths or Pitch.fifthsForInterval(shiftC, shiftD)
        -- concert -> displayed: transpose the piece by shift, then write for target
        local noteF = shiftF - Pitch.fifthsForInterval(target.chromatic, target.diatonic)
        local noteSemis = shiftC - target.chromatic + 12 * (settings.octave or 0)
        if useFileSpelling then noteF = -Pitch.fifthsForInterval(fileInt.chromatic, fileInt.diatonic) end
        local storeF = chordStoreFifths(score, fileInt)
        summary.parts[pi] = { interval = fileInt, source = source, target = target }

        for _, st in ipairs(score.staves) do
            if st.part == pi then
                local wrap = 0
                for _, m in ipairs(st.measures) do
                    for _, ev in ipairs(m.events) do
                        if ev.kind == "key" then
                            if useFileSpelling then
                                ev.dKey, wrap = ev.actual, 0
                            else
                                ev.dKey, wrap = Pitch.shiftKey(ev.concert, noteF)
                            end
                        end
                    end
                    for _, ev in ipairs(m.events) do
                        if ev.notes then
                            for _, n in ipairs(ev.notes) do
                                n.dPitch = n.pitch + noteSemis
                                if useFileSpelling then
                                    n.dTpc = n.tpc2
                                else
                                    n.dTpc = respell(n.tpc, noteF + wrap)
                                end
                            end
                            if ev.graces then
                                for _, g in ipairs(ev.graces) do
                                    for _, n in ipairs(g.notes or {}) do
                                        n.dPitch = n.pitch + noteSemis
                                        n.dTpc = useFileSpelling and n.tpc2 or respell(n.tpc, noteF + wrap)
                                    end
                                end
                            end
                        elseif ev.kind == "harmony" and ev.root then
                            local f
                            if settings.chords == "concert" then
                                -- concert pitch, in the chosen key
                                f = shiftF
                            else
                                f = noteF + wrap
                            end
                            ev.dRoot = respell(ev.root, f - storeF)
                            ev.dBass = ev.bass and respell(ev.bass, f - storeF)
                        elseif ev.kind == "clef" then
                            local auto = (settings.notes == "concert") and ev.concert or ev.transposing
                            ev.dClef = settings.clef or auto or "G"
                        end
                    end
                end
            end
        end
    end
    return summary
end

M.CLEF_FOR_OCTAVE = CLEF_FOR_OCTAVE

return M
