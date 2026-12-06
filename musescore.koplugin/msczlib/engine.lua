--[[--
Entry point shared by the KOReader document and the desktop tools.

  local doc = Engine.open(path)
  local result = Engine.render(doc, {
      width = px, height = px, mode = "fit1"|"fit2"|"sections",
      transposition = "concert"|"Bb"|"Eb", concertKey = fifths (-6..6) or nil (original),
      chordsConcert = bool, clef = "auto"|"G"|"G8vb"|"F"|"C3"|"C4", octave = N,
  })
  result.pages[i].ops  -- drawing operations in pixels
  result.toc           -- { { title = "A", page = 1 }, ... }
]]

local Mscz = require("msczlib/mscz")
local Transpose = require("msczlib/transpose")
local Engrave = require("msczlib/engrave")
local Names = require("msczlib/names")
local Layout = require("msczlib/layout")
local Roadmap = require("msczlib/roadmap")
local Draw = require("msczlib/draw")
local Pitch = require("msczlib/pitch")
local Cache = require("msczlib/cache")
local KeyDetect = require("msczlib/keydetect")

local M = {}

function M.open(path)
    local score = Mscz.load(path)
    local staff = score.staves[1]
    local doc = { score = score, path = path }
    doc.form = Roadmap.form(staff)
    doc.sections = Roadmap.sections(staff)
    local interval = Transpose.partInterval(score, staff.part)
    doc.fileFifths = Pitch.fifthsForInterval(interval.chromatic, interval.diatonic)
    -- The transposition matching the file's own instrument
    if doc.fileFifths == -2 then doc.fileTransposition = "Bb"
    elseif doc.fileFifths == -3 then doc.fileTransposition = "Eb"
    elseif doc.fileFifths == 0 then doc.fileTransposition = "concert"
    else doc.fileTransposition = "file" end
    -- The concert key the piece starts in (fifths)
    doc.concertKey = 0
    for _, m in ipairs(staff.measures) do
        local found
        for _, ev in ipairs(m.events) do
            if ev.kind == "key" then doc.concertKey, found = ev.concert, true; break end
        end
        if found or m.events[1] and m.events[1].notes then break end
    end
    -- Major or relative minor, from part A
    local storeF = score.concertPitch and 0 or -doc.fileFifths
    doc.keyMinor = KeyDetect.isMinor(staff, doc.concertKey, storeF, doc.sections)
    return doc
end

local FLAT = "\u{266D}"

--- Short description of the settings for the title block.
function M.label(doc, opts)
    local t = opts.transposition or doc.fileTransposition
    local s
    if t == "concert" then s = "Concert pitch"
    elseif t == "Bb" then s = "B" .. FLAT .. " instruments"
    elseif t == "Eb" then s = "E" .. FLAT .. " instruments"
    else s = "" end
    local key = M.keyText(opts.concertKey or doc.concertKey, doc.keyMinor)
    local parts = { s, (t == "concert" and "Key: " or "Concert key: ") .. key }
    if opts.chordsConcert and t ~= "concert" then parts[#parts + 1] = "Chords in concert" end
    return table.concat(parts, " - ")
end

--- "D minor", "B♭ major" for a key signature (fifths) and mode.
function M.keyText(fifths, minor)
    local name = Pitch.keyName(fifths, minor)
    if minor then return name:gsub("m$", "") .. " minor" end
    return name:match("^%S+") .. " major"
end

--- Map the user-facing options onto Transpose settings.
local function transposeSettings(doc, opts)
    local t = opts.transposition or doc.fileTransposition
    local s = { octave = opts.octave or 0, chords = opts.chordsConcert and "concert" or "follow" }
    if opts.concertKey and opts.concertKey ~= doc.concertKey then
        local c, _, f = Pitch.keyShift(doc.concertKey, opts.concertKey)
        s.shift, s.shiftFifths = c, f
    end
    if t == "free" then
        s.notes = "concert" -- removed option, from old settings
    elseif t == doc.fileTransposition then
        s.notes = "file" -- keep the arranger's own enharmonic spelling
    else
        s.notes = t
    end
    if opts.clef and opts.clef ~= "auto" then s.clef = opts.clef end
    return s
end

function M.render(doc, opts)
    local score = doc.score
    local ts = transposeSettings(doc, opts)
    Transpose.apply(score, ts)
    Engrave.engraveStaff(score.staves[1], { clef = ts.clef })
    Draw.chordStyle = opts.chordStyle or "written"
    Draw.applyStyle(score.style)
    return Layout.layout(score, {
        width = opts.width, height = opts.height, mode = opts.mode or "fit1",
        form = doc.form, label = M.label(doc, opts),
        composerLine = Names.composerLine(doc.score.composer),
    })
end

--- What the document needs about a score without parsing it again.
function M.meta(doc)
    local score = doc.score
    local part = score.parts[score.staves[1].part] or {}
    return {
        title = score.title, titleFromFile = score.titleFromFile, composer = score.composer, form = doc.form,
        fileTransposition = doc.fileTransposition, instrument = part.name, concertKey = doc.concertKey, keyMinor = doc.keyMinor,
        version = score.version,
    }
end

--- Score metadata, cached per file so a cache hit never needs to parse the score.
function M.metaFor(file, cacheDir, state)
    local key = table.concat({ "meta" .. Cache.VERSION, file.path, tostring(file.size), tostring(file.mtime) }, "|")
    if cacheDir then
        local entry = Cache.load(cacheDir, key)
        if entry then return entry.meta end
    end
    state.doc = state.doc or M.open(file.path)
    local meta = M.meta(state.doc)
    if cacheDir then Cache.save(cacheDir, key, { meta = meta }) end
    return meta
end

--- Layout for one combination of settings, from the disk cache when possible.
-- state is a table kept by the caller: state.doc holds the parsed score once it
-- had to be parsed (a cache hit does not parse the file at all).
-- file = { path, size, mtime }. Returns entry { meta, result }, fromCache.
function M.layoutFor(file, opts, cacheDir, state)
    local key = Cache.key(file.path, file.size, file.mtime, opts)
    if cacheDir then
        local entry = Cache.load(cacheDir, key)
        if entry then return entry, true end
    end
    state.doc = state.doc or M.open(file.path)
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    if o.transposition == nil then o.transposition = state.doc.fileTransposition end
    local result = M.render(state.doc, o)
    local pages = {}
    for i, p in ipairs(result.pages) do pages[i] = { ops = p.ops, sp = p.sp } end
    local entry = { meta = M.meta(state.doc), result = { pages = pages, toc = result.toc, mode = result.mode } }
    if cacheDir then Cache.save(cacheDir, key, entry) end
    return entry, false
end

--- The combinations "Prepare all views" lays out: both orientations, every layout
-- mode, concert / Bb / Eb, chords following the notes or in concert. Key, clef,
-- octave and chord style come from `base`.
function M.allCombinations(base, w, h)
    local dims = { { math.min(w, h), math.max(w, h) }, { math.max(w, h), math.min(w, h) } }
    local trans = { "concert", "Bb", "Eb" }
    local out = {}
    for _, d in ipairs(dims) do
        for _, mode in ipairs({ "fit1", "fit2", "sections" }) do
            for _, t in ipairs(trans) do
                for _, cc in ipairs({ false, true }) do
                    if not (cc and t == "concert") then
                        local o = {}
                        for k, v in pairs(base) do o[k] = v end
                        o.width, o.height, o.mode, o.transposition, o.chordsConcert = d[1], d[2], mode, t, cc
                        out[#out + 1] = o
                    end
                end
            end
        end
    end
    return out
end

return M
