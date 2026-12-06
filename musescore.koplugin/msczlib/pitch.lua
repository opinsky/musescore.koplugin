--[[--
Pitch spelling and transposition on the line of fifths.

MuseScore spells every note with a TPC (tonal pitch class): its position on the
line of fifths, with C = 14, G = 15, F = 13, F# = 20, Bb = 12. Transposing by an
interval is a fixed shift in TPC plus a shift in MIDI pitch, which keeps the
spelling right (concert Eb for a Bb clarinet is written F, not E#).
]]

local M = {}

M.LETTERS = { "F", "C", "G", "D", "A", "E", "B" }
-- Diatonic step (C = 0 ... B = 6) for each letter, indexed like LETTERS.
local LETTER_STEP = { F = 3, C = 0, G = 4, D = 1, A = 5, E = 2, B = 6 }

--- Letter name for a TPC ("C".."B").
function M.letter(tpc)
    return M.LETTERS[(tpc + 1) % 7 + 1]
end

--- Alteration for a TPC: -2 (double flat) .. +2 (double sharp).
function M.alter(tpc)
    return math.floor((tpc + 1) / 7) - 2
end

--- Diatonic step 0..6 (C..B) for a TPC.
function M.step(tpc)
    return LETTER_STEP[M.letter(tpc)]
end

--- Pitch class 0..11 for a TPC.
function M.pitchClass(tpc)
    return ((tpc - 14) * 7) % 12
end

--- Absolute diatonic position (C4 = 28, D4 = 29 ...) of a MIDI pitch spelled as tpc.
-- The octave comes from the pitch minus the alteration, so B#3 (MIDI 60) is in octave 3.
function M.diatonic(pitch, tpc)
    local natural = pitch - M.alter(tpc)
    local octave = math.floor(natural / 12) - 1
    return octave * 7 + M.step(tpc)
end

--- Name such as "Bb" or "F#" (ASCII accidentals).
function M.name(tpc)
    local a = M.alter(tpc)
    local acc = a > 0 and string.rep("#", a) or string.rep("b", -a)
    return M.letter(tpc) .. acc
end

--- TPC shift (in fifths) for an interval given as MuseScore stores it:
-- chromatic semitones and diatonic steps (clarinet in Bb: -2 / -1).
-- Returns the smallest shift that matches both, e.g. -2/-1 -> -2, -9/-5 -> -3.
function M.fifthsForInterval(chromatic, diatonic)
    local best
    for d = -30, 30 do
        if (7 * d - chromatic) % 12 == 0 and (4 * d - diatonic) % 7 == 0 then
            if best == nil or math.abs(d) < math.abs(best) then best = d end
        end
    end
    return best or 0
end

--- Interval (chromatic, diatonic) from a semitone count, using the usual spelling:
-- 1 = minor 2nd, 2 = major 2nd, 3 = minor 3rd, 6 = augmented 4th, ...
local DIATONIC_FOR_SEMITONES = { [0] = 0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6, 6 }
function M.intervalFromSemitones(semis)
    local oct = math.floor(semis / 12)
    local r = semis % 12
    return semis, DIATONIC_FOR_SEMITONES[r] + oct * 7
end

local FLAT, SHARP = "\u{266D}", "\u{266F}"
local MAJOR = { [-6] = "G" .. FLAT, [-5] = "D" .. FLAT, [-4] = "A" .. FLAT, [-3] = "E" .. FLAT,
    [-2] = "B" .. FLAT, [-1] = "F", [0] = "C", "G", "D", "A", "E", "B", "F" .. SHARP }
local MINOR = { [-6] = "E" .. FLAT, [-5] = "B" .. FLAT, [-4] = "F", [-3] = "C", [-2] = "G", [-1] = "D",
    [0] = "A", "E", "B", "F" .. SHARP, "C" .. SHARP, "G" .. SHARP, "D" .. SHARP }

--- Name of a key signature (fifths, -6..6) as major and relative minor: "F / Dm".
function M.keyName(fifths, minorOnly)
    if not MAJOR[fifths] then return "?" end
    if minorOnly then return MINOR[fifths] .. "m" end
    return MAJOR[fifths] .. " / " .. MINOR[fifths] .. "m"
end

--- Interval that moves a key with `from` fifths to the key with `to` fifths, by
-- the shorter way (at most a tritone up or down): chromatic, diatonic, fifths.
function M.keyShift(from, to)
    local f = to - from
    local semis = (7 * f) % 12
    if semis > 6 or (semis == 6 and f < 0) then semis = semis - 12 end
    local dia = (4 * f) % 7
    -- diatonic steps in the same direction and octave as the semitones
    if semis < 0 and dia > 0 then dia = dia - 7 end
    if semis > 0 and dia == 0 and f ~= 0 then dia = 7 end
    return semis, dia, f
end

--- Key signature after shifting by `fifths`, kept within -6..6 (so +7 = C# becomes Db).
-- Returns the new key and the extra fifths applied to keep it in range (0 or +/-12),
-- which notes in that key must get too so their spelling matches.
function M.shiftKey(key, fifths)
    local k = key + fifths
    local wrap = 0
    if k > 6 then wrap = -12 elseif k < -6 then wrap = 12 end
    return k + wrap, wrap
end

--- Clamp a TPC into the valid -1..33 range by moving it 12 fifths (enharmonic respelling).
function M.normalize(tpc)
    while tpc > 33 do tpc = tpc - 12 end
    while tpc < -1 do tpc = tpc + 12 end
    return tpc
end

--- Respell a transposed TPC without double sharps or flats: below Fb (6) or above
-- B# (26) it moves 12 fifths to the same pitch with one accidental or none
-- (F## -> G, Bbb -> A).
function M.simplify(tpc)
    tpc = M.normalize(tpc)
    if tpc < 6 then return tpc + 12 end
    if tpc > 26 then return tpc - 12 end
    return tpc
end

return M
