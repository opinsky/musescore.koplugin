--[[--
Sections and play order.

sections(staff)  -> list of { label = "A", measure = index } from rehearsal marks.
playOrder(staff) -> list of measure indices in performance order, following repeats,
                    voltas, D.C./D.S., To Coda and Fine.
form(staff)      -> e.g. { "A", "A", "B", "B", "A", "C", "C", "A" }: the sections in the
                    order they are played.
]]

local M = {}

function M.sections(staff)
    local out = {}
    for _, m in ipairs(staff.measures) do
        for _, ev in ipairs(m.events) do
            if ev.kind == "rehearsal" and ev.text and ev.text ~= "" then
                out[#out + 1] = { label = ev.text, measure = m.index }
            end
        end
    end
    return out
end

local function symbols(text)
    local out = {}
    for sym in (text or ""):gmatch("{(%w+)}") do
        if sym ~= "segno" and sym ~= "varsegno" then out[#out + 1] = sym end
    end
    return out
end

--- "To Coda" style markers: where the music leaves for the coda after a D.S./D.C.
local function isToMarker(mk)
    local t = (mk.type or ""):lower()
    if t == "tocoda" or t == "tocodasym" or t == "da_coda" then return true end
    return (mk.text or ""):match("^To") ~= nil
end

M.isToMarker = isToMarker

-- Measure index for each jump-target label (segno, coda signs), skipping "To" markers.
local function markerIndex(staff)
    local byLabel = {}
    for _, m in ipairs(staff.measures) do
        for _, mk in ipairs(m.marker) do
            if not isToMarker(mk) then
                for _, key in ipairs({ mk.label, mk.type }) do
                    if key and not byLabel[key] then byLabel[key] = m.index end
                end
            end
        end
    end
    return byLabel
end

-- For each measure under a volta: its endings, and whether it is the group's last ending.
local function voltaMap(staff)
    local map, starts = {}, {}
    for _, m in ipairs(staff.measures) do
        for _, v in ipairs(m.voltas) do starts[#starts + 1] = { at = m.index, v = v } end
    end
    for k, s in ipairs(starts) do
        local maxHere = 0
        for _, e in ipairs(s.v.endings) do maxHere = math.max(maxHere, e) end
        local isLast = true
        local nxt = starts[k + 1]
        if nxt and nxt.at <= s.at + (s.v.measures or 1) + 1 then
            for _, e in ipairs(nxt.v.endings) do
                if e > maxHere then isLast = false end
            end
        end
        for i = 0, (s.v.measures or 1) - 1 do
            local idx = s.at + i
            map[idx] = map[idx] or { endings = {}, last = false }
            for _, e in ipairs(s.v.endings) do map[idx].endings[e] = true end
            map[idx].last = map[idx].last or isLast
        end
    end
    return map
end

local function shares(a, b)
    if #a == 0 or #b == 0 then return true end
    for _, x in ipairs(a) do
        for _, y in ipairs(b) do if x == y then return true end end
    end
    return false
end

-- The coda sign a jump continues at. Prefer the one whose symbol matches the jump
-- text ("D.S. al {codaSquare}" -> the {codaSquare} sign): arrangers often leave
-- continueAt pointing at the first coda when they add a second one.
local function codaTarget(staff, jump)
    if #jump.syms == 0 then return nil end
    local found
    for _, m in ipairs(staff.measures) do
        do
            for _, mk in ipairs(m.marker) do
                if not isToMarker(mk) then
                    local ms = symbols(mk.text)
                    if #ms > 0 and shares(jump.syms, ms) then
                        if found and found ~= m.index then return nil end -- ambiguous
                        found = m.index
                    end
                end
            end
        end
    end
    return found
end

function M.playOrder(staff)
    local ms = staff.measures
    local n = #ms
    local labels = markerIndex(staff)
    local voltas = voltaMap(staff)
    local order = {}
    local passes = {}       -- endRepeat measure -> times played so far
    local jumped = {}       -- jump measure -> taken
    local jump              -- active jump after D.C./D.S.: { until, continueAt, from, syms, repeats }
    local repeatStart = 1
    local pass = 1
    local i = 1
    local guard = 0
    while i >= 1 and i <= n do
        guard = guard + 1
        if guard > 20 * n + 100 then break end -- malformed repeat structure
        local m = ms[i]
        if m.startRepeat and repeatStart ~= i then
            repeatStart = i
            pass = 1
        end
        local v = voltas[i]
        local play = true
        if v then
            if jump and not jump.repeats then
                play = v.last
            else
                play = v.endings[pass] == true
            end
        end
        local nextI = i + 1
        if play then
            order[#order + 1] = i
            local stop = false
            if jump then
                for _, mk in ipairs(m.marker) do
                    local t = (mk.type or mk.label or ""):lower()
                    if t == "fine" and (jump["until"] == "end" or jump["until"] == "fine") then
                        stop = true
                    elseif jump["until"] and jump["until"] ~= "end" and mk.label == jump["until"]
                            and isToMarker(mk) and shares(jump.syms, symbols(mk.text)) then
                        nextI = codaTarget(staff, jump) or labels[jump.continueAt] or (jump.from + 1)
                        jump = nil -- in the coda, repeats are played again
                        break
                    end
                end
            end
            if stop then break end
            if nextI == i + 1 and m.endRepeat and (not jump or jump.repeats) then
                local played = (passes[i] or 1)
                if played < m.endRepeat then
                    passes[i] = played + 1
                    pass = pass + 1
                    nextI = repeatStart
                else
                    passes[i] = nil
                end
            end
            if nextI == i + 1 and m.jump and not jumped[i] then
                local to = m.jump.jumpTo
                local target = (to == "start") and 1 or labels[to]
                if target then
                    jumped[i] = true
                    jump = { ["until"] = m.jump.playUntil, continueAt = m.jump.continueAt, from = i,
                             syms = symbols(m.jump.text), repeats = m.jump.playRepeats }
                    pass = 1
                    passes = {}
                    repeatStart = target
                    nextI = target
                end
            end
        end
        i = nextI
    end
    return order
end

--- Sections in play order. A section is counted when its first (rehearsal-marked)
-- measure is played, or when a backward jump (repeat, D.C., D.S.) lands inside it.
-- Forward jumps into a coda do not start a new section.
function M.form(staff, order)
    order = order or M.playOrder(staff)
    local sectionOf, isStart = {}, {}
    local cur
    for _, m in ipairs(staff.measures) do
        for _, ev in ipairs(m.events) do
            if ev.kind == "rehearsal" and ev.text and ev.text ~= "" then
                cur = ev.text
                isStart[m.index] = true
            end
        end
        sectionOf[m.index] = cur
    end
    local form, prev = {}, nil
    for _, idx in ipairs(order) do
        local s = sectionOf[idx]
        if s and (isStart[idx] or prev == nil or idx < prev) then
            form[#form + 1] = s
        end
        prev = idx
    end
    return form
end

return M
