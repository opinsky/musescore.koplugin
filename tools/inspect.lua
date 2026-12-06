#!/usr/bin/env luajit
-- Desktop tool: print what the plugin understands of a score.
-- Usage: luajit tools/inspect.lua file.mscz [notes=file|concert|Bb|Eb...] [chords=follow|concert] [shift=N]
local root = arg[0]:match("^(.*)/tools/[^/]+$") or "."
package.path = root .. "/musescore.koplugin/?.lua;" .. package.path

local Mscz = require("msczlib/mscz")
local Transpose = require("msczlib/transpose")
local Roadmap = require("msczlib/roadmap")
local Chords = require("msczlib/chords")

local path = assert(arg[1], "usage: inspect.lua file.mscz [key=value ...]")
local settings = {}
for i = 2, #arg do
    local k, v = arg[i]:match("^(%w+)=(.*)$")
    if k then settings[k] = tonumber(v) or v end
end

local score = Mscz.load(path)
local summary = Transpose.apply(score, settings)
print(("Title: %s   Composer: %s   MuseScore %s   concertPitch=%s"):format(
    score.title, tostring(score.composer), score.version, tostring(score.concertPitch)))
for i, p in ipairs(score.parts) do
    local s = summary.parts[i]
    print(("Part %d: %s [%s] interval %d/%d (from %s)"):format(i, tostring(p.name), tostring(p.instrumentId),
        s.interval.chromatic, s.interval.diatonic, s.source))
end
local staff = score.staves[1]
print(("Measures: %d"):format(#staff.measures))
local secs = {}
for _, s in ipairs(Roadmap.sections(staff)) do secs[#secs + 1] = s.label .. "@" .. staff.measures[s.measure].number end
print("Sections: " .. table.concat(secs, " "))
local order = Roadmap.playOrder(staff)
local nums = {}
for _, i in ipairs(order) do nums[#nums + 1] = staff.measures[i].number end
print("Play order (" .. #order .. "): " .. table.concat(nums, " "))
print("Form: " .. table.concat(Roadmap.form(staff, order), " "))

-- Markers / jumps
for _, m in ipairs(staff.measures) do
    for _, mk in ipairs(m.marker) do
        print(("  m%d marker type=%s label=%s text=%s"):format(m.number, tostring(mk.type), tostring(mk.label), tostring(mk.text)))
    end
    if m.jump then
        print(("  m%d jump %s to=%s until=%s continue=%s"):format(m.number, m.jump.text, m.jump.jumpTo,
            tostring(m.jump.playUntil), tostring(m.jump.continueAt)))
    end
    for _, v in ipairs(m.voltas) do
        print(("  m%d volta %s endings=%s span=%d"):format(m.number, tostring(v.text), table.concat(v.endings, ","), v.measures))
    end
    if m.startRepeat then print(("  m%d |:"):format(m.number)) end
    if m.endRepeat then print(("  m%d :| x%d"):format(m.number, m.endRepeat)) end
end

-- First 8 measures: key, chords and notes
local Pitch = require("msczlib/pitch")
for mi = 1, math.min(tonumber(settings.bars) or 8, #staff.measures) do
    local m = staff.measures[mi]
    local parts = {}
    for _, ev in ipairs(m.events) do
        if ev.kind == "key" then parts[#parts + 1] = "[key " .. ev.dKey .. "]"
        elseif ev.kind == "harmony" then parts[#parts + 1] = "<" .. Chords.render({ root = ev.dRoot, bass = ev.dBass, parsed = ev.parsed, text = ev.text }) .. ">"
        elseif ev.kind == "rehearsal" then parts[#parts + 1] = "§" .. ev.text
        elseif ev.kind == "chord" then
            local ns = {}
            for _, n in ipairs(ev.notes) do
                ns[#ns + 1] = Pitch.name(n.dTpc) .. (math.floor((n.dPitch - Pitch.alter(n.dTpc)) / 12) - 1)
            end
            parts[#parts + 1] = table.concat(ns, "+") .. (ev.grace and "(g)" or "")
        elseif ev.kind == "rest" then parts[#parts + 1] = "r"
        end
    end
    print(("m%d: %s"):format(m.number, table.concat(parts, " ")))
end
