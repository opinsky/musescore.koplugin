--[[--
Major or minor: which of the two keys sharing the key signature a piece is in.

Looks at part A only (the measures before the second rehearsal mark), which in
choro and similar forms sets the home key: chord symbols on the tonic (with the
right quality), dominant sevenths leading to it, the first and last chords of the
part, and the last melody note of the part.
]]

local M = {}

-- TPC (MuseScore line of fifths): C = 14, G = 15, F = 13, ...
local function same(a, b) return a and b and (a - b) % 12 == 0 end

--- staff: score staff; keyFifths: concert key signature at the start;
-- storeF: fifths to subtract from stored chord roots to get concert roots.
-- Returns true when the piece is in the minor key.
function M.isMinor(staff, keyFifths, storeF, sections)
    local majT, minT = 14 + keyFifths, 17 + keyFifths
    local lastIndex = #staff.measures
    if sections and #sections >= 2 then lastIndex = sections[2].measure - 1 end

    local chords, lastNote = {}, nil
    for _, m in ipairs(staff.measures) do
        if m.index > lastIndex then break end
        for _, ev in ipairs(m.events) do
            if ev.kind == "harmony" and ev.root and ev.parsed then
                chords[#chords + 1] = { root = ev.root - (storeF or 0), q = ev.parsed.quality, seventh = ev.parsed.seventh }
            elseif ev.notes and #ev.notes > 0 and (ev.voice or 1) == 1 then
                lastNote = ev.notes[1].tpc
            end
        end
    end

    local maj, min = 0, 0
    for i, c in ipairs(chords) do
        local w = (i == 1 and 2) or (i == #chords and 3) or 1
        if same(c.root, majT) and c.q == "maj" and c.seventh ~= "7" then maj = maj + w end
        if same(c.root, minT) and c.q == "min" then min = min + w end
        -- dominant seventh of either tonic
        if c.q == "maj" and c.seventh == "7" then
            if same(c.root, majT + 1) then maj = maj + 0.5 * w end
            if same(c.root, minT + 1) then min = min + 0.5 * w end
        end
    end
    if same(lastNote, majT) then maj = maj + 1.5 end
    if same(lastNote, minT) then min = min + 1.5 end
    return min > maj
end

return M
