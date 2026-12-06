--[[--
Chord symbols: parse MuseScore's extension text into parts, and render them in one
consistent style whatever spelling the arranger typed (dim / o / º, 0 / m7b5 / ø,
7/9 / 7(add9) / 7(9), M7 / maj7 / 7M ...).

A parsed chord is:
  { quality = "maj"|"min"|"dim"|"hdim"|"aug"|"sus2"|"sus4"|"5",
    seventh = nil|"7"|"maj7"|"6"|"dim7",
    alts = { "9", "b9", "#11", "13", "b5", "#5", "b6" ... },  -- sorted, no duplicates
    raw = original text, unknown = true when the text could not be understood }
]]

local Pitch = require("msczlib/pitch")

local M = {}

local FLAT, SHARP = "\u{266D}", "\u{266F}"

-- Render styles. "choro" follows Brazilian lead-sheet habits.
M.styles = {
    choro = {
        maj = "", min = "m", dim = "\u{00BA}", aug = "(" .. SHARP .. "5)",
        sus2 = "sus2", sus4 = "sus4", power = "5",
        seventh = "7", maj7 = "7M", six = "6",
        hdim = "m7(" .. FLAT .. "5)", dim7 = "\u{00BA}",
        open = "(", close = ")", sep = ",",
    },
}

--- Normalize accidentals in user text: unicode flats/sharps and "b"/"#" before digits.
local function asciiAcc(s)
    return (s:gsub("\u{266D}", "b"):gsub("\u{266F}", "#"))
end

--- Parse MuseScore's chord extension text (the part after the root).
function M.parse(name)
    name = name or ""
    local c = { quality = "maj", alts = {}, raw = name }
    local s = asciiAcc(name):gsub("%s+", "")

    local function take(pat)
        local m = s:match("^" .. pat)
        if m then s = s:sub(#m + 1); return m end
    end

    -- Quality prefix
    if take("0") or take("\u{00F8}") or take("\u{00D8}") then
        c.quality, c.seventh = "hdim", "7"
        take("7")
    elseif take("dim") or take("o") or take("\u{00BA}") or take("\u{00B0}") then
        c.quality = "dim"
        if take("7") then c.seventh = "dim7" end
    elseif take("aug") or take("%+") then
        c.quality = "aug"
    elseif take("min") or take("mi") or (s:match("^m") and not s:match("^maj") and take("m")) or take("%-") then
        c.quality = "min"
    end

    -- Main extension: 6, 7, maj7/M7/7M, 9/11/13 (implying a 7th)
    if take("maj7") or take("Maj7") or take("M7") or take("ma7") or take("7M") or take("\u{0394}7") or take("\u{0394}") then
        c.seventh = "maj7"
    elseif take("6/9") or take("69") then
        c.seventh = "6"; c.alts[#c.alts + 1] = "9"
    elseif take("6") then
        c.seventh = "6"
    elseif take("7") then
        if c.seventh == nil then c.seventh = "7" end
    elseif s:match("^1[13]") or s:match("^9") then
        local n = take("1[13]") or take("9")
        c.seventh = c.seventh or "7"
        c.alts[#c.alts + 1] = n
    end
    if take("M") then c.seventh = "maj7" end -- "7M" after a 7

    -- sus
    local sus = take("sus4") or take("sus2") or take("sus")
    if sus then c.quality = (sus == "sus2") and "sus2" or "sus4" end

    -- Alterations / additions, in any mix of (), commas, slashes, "add"
    while #s > 0 do
        if take("[%(%),/%s]") or take("add") then
            -- separators
        else
            local a = take("[b#]?1[13]") or take("[b#]?[2-9]")
            if a then
                c.alts[#c.alts + 1] = a
            elseif take("sus4") or take("sus") then
                c.quality = "sus4"
            elseif take("alt") then
                c.alts[#c.alts + 1] = "alt"
            else
                c.unknown = true
                break
            end
        end
    end

    -- Folding: m with 7 and b5 is half-diminished; dim with 7 is dim7
    if c.quality == "min" and c.seventh == "7" then
        for i, a in ipairs(c.alts) do
            if a == "b5" then
                table.remove(c.alts, i)
                c.quality = "hdim"
                break
            end
        end
    end
    if c.quality == "maj" and c.seventh == nil then
        for i, a in ipairs(c.alts) do
            if a == "#5" and #c.alts == 1 then
                table.remove(c.alts, i); c.quality = "aug"; break
            end
        end
    end

    -- Sort alterations by degree, drop duplicates
    local seen, alts = {}, {}
    for _, a in ipairs(c.alts) do
        if not seen[a] then seen[a] = true; alts[#alts + 1] = a end
    end
    table.sort(alts, function(x, y)
        local nx, ny = tonumber(x:match("%d+")), tonumber(y:match("%d+"))
        if nx ~= ny then return nx < ny end
        return x < y
    end)
    c.alts = alts
    return c
end

local function accText(s)
    return (s:gsub("b", FLAT):gsub("#", SHARP))
end

--- Root/bass note name with unicode accidentals.
function M.noteName(tpc)
    local a = Pitch.alter(tpc)
    local acc = a > 0 and string.rep(SHARP, a) or string.rep(FLAT, -a)
    return Pitch.letter(tpc) .. acc
end

--- Render the part of a chord after the root, in a style.
function M.suffix(c, style)
    style = style or M.styles.choro
    if c.unknown then return accText(c.raw) end
    local out = {}
    local q = c.quality
    if q == "hdim" then
        out[#out + 1] = style.hdim
    elseif q == "dim" then
        out[#out + 1] = (c.seventh == "dim7") and style.dim7 or style.dim
    else
        if q == "min" then out[#out + 1] = style.min
        elseif q == "aug" then -- rendered as an alteration below
        end
        if c.seventh == "7" then out[#out + 1] = style.seventh
        elseif c.seventh == "maj7" then out[#out + 1] = style.maj7
        elseif c.seventh == "6" then out[#out + 1] = style.six
        end
        if q == "sus2" then out[#out + 1] = style.sus2
        elseif q == "sus4" then out[#out + 1] = style.sus4 end
    end
    local alts = {}
    for _, a in ipairs(c.alts) do alts[#alts + 1] = accText(a) end
    if q == "aug" then table.insert(alts, 1, SHARP .. "5") end
    if #alts > 0 then
        out[#out + 1] = style.open .. table.concat(alts, style.sep) .. style.close
    end
    return table.concat(out)
end

--- Full chord text, e.g. "F♯m7(♭5)/C".
function M.render(h, style)
    if not h.root then return h.text or "" end
    local s = M.noteName(h.root) .. M.suffix(h.parsed or M.parse(h.name), style)
    if h.bass then s = s .. "/" .. M.noteName(h.bass) end
    return s
end

return M
