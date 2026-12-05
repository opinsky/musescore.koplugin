--[[--
Display title and authors for KOReader's file browser and book info.

title:   the score's own title. When the file name is that title plus extra words
         ("Flor do Abacate contra", "Atlantico JB"), the extra words are added in
         parentheses so variants of one tune stay distinguishable:
         "Flor do Abacate (contra)", "Atlântico (JB)".
authors: composer lines; KOReader treats each line as one author, so a line in
         parentheses ("(as played by Jacob do Bandolim)") is joined to the line before.
]]

local M = {}

local FOLD = {
    ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a", ["é"] = "e", ["ê"] = "e", ["è"] = "e",
    ["í"] = "i", ["ï"] = "i", ["ó"] = "o", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o", ["ú"] = "u", ["ü"] = "u",
    ["ç"] = "c", ["ñ"] = "n",
    ["Á"] = "a", ["À"] = "a", ["Â"] = "a", ["Ã"] = "a", ["É"] = "e", ["Ê"] = "e", ["Í"] = "i", ["Ó"] = "o",
    ["Ô"] = "o", ["Õ"] = "o", ["Ú"] = "u", ["Ç"] = "c",
}

--- Lowercase ASCII words of a string (accents and combining marks removed).
local function words(s)
    s = s:gsub("\204[\128-\191]", "")          -- combining accents U+0300-U+033F (NFD file names)
    s = s:gsub("[\195][\128-\191]", function(c) return FOLD[c] or c end)
    s = s:lower()
    local out = {}
    for w in s:gmatch("[%w]+") do out[#out + 1] = w end
    return out
end

--- Extra words at the end of the file name that the title does not have, in their
-- original spelling, or nil.
function M.variantSuffix(title, fileName)
    local tw, fw = words(title), words(fileName)
    if #fw <= #tw then return nil end
    for i = 1, #tw do
        if tw[i] ~= fw[i] then return nil end
    end
    -- Take the original text of the remaining words from the file name
    local rest = {}
    local n = 0
    for w in fileName:gmatch("[^%s%-%,%.%(%)]+") do
        n = n + 1
        if n > #tw then rest[#rest + 1] = w end
    end
    if #rest == 0 then return nil end
    return table.concat(rest, " ")
end

function M.displayTitle(title, fileName, titleFromFile)
    if not title or titleFromFile then return fileName end
    title = title:gsub("%s*\n%s*", " ")
    local suffix = M.variantSuffix(title, fileName)
    if suffix then return title .. " (" .. suffix .. ")" end
    return title
end

--- Composer text -> authors, one per line (KOReader lists each line as an author).
-- Lines in parentheses or with a colon ("Transcrição e Edição: ...") are credits and
-- stay attached to the name before them; names joined by "e", "&" or commas are
-- split into separate authors.
function M.authors(composer, plain)
    if not composer or composer == "" then return nil end
    local text = composer:gsub("\r", "")
    local names, credit = {}, {}
    local joined = {}
    for line in text:gmatch("[^\n]+") do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" then
            if line:match("^%(") or line:find(":") then
                credit[#credit + 1] = line:match("^%((.*)%)$") or line
            else
                joined[#joined + 1] = line
            end
        end
    end
    local all = table.concat(joined, " ")
    all = all:gsub("%s+&%s+", ","):gsub("%s+e%s+", ","):gsub("%s+and%s+", ",")
    for name in all:gmatch("[^,]+") do
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        if name ~= "" then names[#names + 1] = name end
    end
    if #names == 0 then return nil end
    if plain then return table.concat(names, ", ") end
    if #credit > 0 then
        names[#names] = names[#names] .. " (" .. table.concat(credit, "; ") .. ")"
    end
    return table.concat(names, "\n")
end

--- Composer names on one line, without arrangement credits (for the page header).
function M.composerLine(composer)
    return M.authors(composer, true)
end

return M
