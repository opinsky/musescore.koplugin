--[[--
Bottom settings panel for scores, like the one KOReader shows for PDFs: a row of
tabs at the bottom (rotation, layout, transposition, staff, settings), each with
rows of options. Built on KOReader's ConfigDialog.

Most choices lay the score out again, which reloads the document: the panel is
closed first and opened again on the same tab once the score is back.
]]

local ConfigDialog = require("ui/widget/configdialog")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Pitch = require("msczlib/pitch")

local ScorePanel = {
    last_tab = 1,     -- tab shown when the panel opens (kept across reloads)
    reopen_tab = nil, -- set before a reload, to open the panel again afterwards
}

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

--- Icon name for one of the plugin's own icons, or the fallback when it is missing.
-- KOReader looks icons up by name under resources/icons/mdlight, so the name is a
-- path relative to that folder.
local function pluginIcon(name, fallback)
    local file = plugin_dir .. "/icons/" .. name .. ".svg"
    if lfs.attributes(file, "mode") ~= "file" then return fallback end
    local rel = plugin_dir .. "/icons/" .. name
    if rel:sub(1, 1) == "/" then
        local cwd = lfs.currentdir() or "/"
        local depth = 0
        for _ in cwd:gmatch("[^/]+") do depth = depth + 1 end
        rel = string.rep("../", depth) .. rel:sub(2)
    end
    return "../../../" .. rel
end

local CLEFS = {
    { "auto", _("Auto") }, { "G", _("Treble") }, { "F", _("Bass") },
    { "C3", _("Alto") }, { "C4", _("Tenor") }, { "C1", _("Soprano") },
}
-- Keep this list a multiple of its row_count (2): KOReader centres a short last row
-- but maps taps as if it were left-aligned, so its buttons pick the wrong clef.

local KEYS = { -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6 }

-- Options whose choice can be held to make it the default for new scores
local DEFAULTABLE = { mode = true, transposition = true, chords = true, clef = true, octave = true }

local function split(list)
    local labels, values = {}, {}
    for i, v in ipairs(list) do values[i], labels[i] = v[1], v[2] end
    return labels, values
end

--- One row of choices. `values` are what current() returns and what is applied.
local function choice(name, name_text, labels, values, current, extra)
    local o = {
        name = name,
        name_text = name_text,
        toggle = labels,
        values = values,
        args = values,
        event = "MsczPanel_" .. name,
        alternate = false, -- a tap picks the item tapped, also with two items
        current_func = current,
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return o
end

--- One row of buttons that do something (nothing stays selected).
local function actions(name, name_text, labels)
    local args = {}
    for i = 1, #labels do args[i] = i end
    return {
        name = name,
        name_text = name_text,
        toggle = labels,
        values = {},
        args = args,
        event = "MsczPanel_" .. name,
        alternate = false,
    }
end

--- The tabs and their options for the score shown by `mscz` (the plugin).
function ScorePanel.options(mscz)
    local doc = mscz.ui.document
    local s = doc.settings
    local function tr() return s.transposition or doc.meta.fileTransposition end

    -- Rotation
    local rotation = {
        icon = "appbar.rotation",
        options = {
            choice("orientation", _("Orientation"), { _("Portrait"), _("Landscape") },
                { "portrait", "landscape" },
                function() return doc.page_w > doc.page_h and "landscape" or "portrait" end),
        },
    }

    -- Layout and sections
    local layout_options = {
        choice("mode", _("Pages"), { _("1 page"), _("2 pages"), _("1 section / page") },
            { "fit1", "fit2", "sections" }, function() return s.mode end),
    }
    local toc = doc.result.toc or {}
    local pages = {}
    for _, t in ipairs(toc) do pages[t.page] = true end
    if next(pages) and next(pages, next(pages)) then
        local labels, values = {}, {}
        for i, t in ipairs(toc) do labels[i], values[i] = t.title, i end
        layout_options[#layout_options + 1] = choice("section", _("Go to section"), labels, values,
            function() return mscz:currentSection() end,
            { row_count = math.ceil(#toc / 8) })
    end
    local layout = { icon = "appbar.pageview", options = layout_options }

    -- Transposition, key and chords
    local original = doc.meta.concertKey or 0
    local key_labels = {}
    for i, k in ipairs(KEYS) do
        local name = doc.meta.keyMinor and Pitch.keyName(k, true) or Pitch.keyName(k):match("^%S+")
        key_labels[i] = (k == original) and (name .. " \u{2022}") or name
    end
    local transpose = {
        icon = pluginIcon("mscz.transpose", "appbar.textsize"),
        options = {
            choice("transposition", _("Instrument"), { _("Concert (C)"), "B\u{266D}", "E\u{266D}" },
                { "concert", "Bb", "Eb" }, tr),
            choice("key", _("Concert key (\u{2022} original)"), key_labels, KEYS,
                function() return mscz:currentKey() end, { row_count = 2 }),
            choice("chords", _("Chord symbols"), { _("Transposed"), _("In concert") },
                { "transposed", "concert" },
                function() return s.chordsConcert and "concert" or "transposed" end),
        },
    }

    -- Staff
    local clef_labels, clef_values = split(CLEFS)
    local staff = {
        icon = pluginIcon("mscz.staff", "appbar.pagefit"),
        options = {
            choice("clef", _("Clef"), clef_labels, clef_values,
                function() return s.clef or "auto" end, { row_count = 2 }),
            choice("octave", _("Octave"), { "\u{2212}2", "\u{2212}1", "0", "+1", "+2" },
                { -2, -1, 0, 1, 2 }, function() return s.octave or 0 end),
        },
    }

    -- Settings
    local settings = {
        icon = "appbar.settings",
        options = {
            actions("defaults", _("New scores"), { _("Use these settings") }),
            actions("cache", _("Layouts"), { _("Prepare all views"), _("Clear cache") }),
            actions("info", _("Score"), { _("About this score") }),
        },
    }

    return {
        prefix = "mscz_panel",
        rotation, layout, transpose, staff, settings,
    }
end

--- Show the panel on tab `tab` (default: the last one used).
function ScorePanel.show(mscz, tab)
    ScorePanel.close(mscz)
    local options = ScorePanel.options(mscz)
    local dialog = ConfigDialog:new{
        document = mscz.ui.document,
        ui = mscz.ui,
        configurable = {},
        config_options = options,
        is_always_active = true,
        covers_footer = true,
        close_callback = function()
            if mscz.panel then ScorePanel.last_tab = mscz.panel.panel_index end
            mscz.panel = nil
        end,
    }
    -- Holding a choice makes it the default for new scores
    function dialog:onMakeDefault(name, name_text, values, labels, position)
        if not DEFAULTABLE[name] then return end
        mscz:confirmDefault(name, name_text, values[position], labels[position])
    end
    mscz.panel = dialog
    dialog:onShowConfigPanel(math.min(tab or ScorePanel.last_tab, #options))
    UIManager:show(dialog)
    return true
end

function ScorePanel.close(mscz)
    local dialog = mscz.panel
    if dialog then
        ScorePanel.last_tab = dialog.panel_index
        mscz.panel = nil
        UIManager:close(dialog)
    end
end

--- Before a reload: close the panel and have it opened again on the same tab.
function ScorePanel.closeForReload(mscz)
    if mscz.panel then
        ScorePanel.reopen_tab = mscz.panel.panel_index
        ScorePanel.close(mscz)
    end
end

--- After a reload: open the panel again if it was open.
function ScorePanel.reopen(mscz)
    local tab = ScorePanel.reopen_tab
    if not tab then return end
    ScorePanel.reopen_tab = nil
    UIManager:nextTick(function()
        if mscz:isScore() then ScorePanel.show(mscz, tab) end
    end)
end

--- Event handlers for the panel's options, added to the plugin.
function ScorePanel.addHandlers(Mscz)
    local function setting(key, map)
        return function(self, v)
            if map then v = map(v) end
            self:panelApply({ [key] = v })
            return true
        end
    end
    Mscz.onMsczPanel_mode = setting("mode")
    Mscz.onMsczPanel_transposition = setting("transposition")
    Mscz.onMsczPanel_chords = setting("chordsConcert", function(v) return v == "concert" end)
    Mscz.onMsczPanel_clef = setting("clef")
    Mscz.onMsczPanel_octave = setting("octave")
    Mscz.onMsczPanel_key = function(self, k)
        local original = self.ui.document.meta.concertKey or 0
        self:panelApply({ concertKey = (k ~= original) and k or false })
        return true
    end
    Mscz.onMsczPanel_orientation = function(self, v)
        local doc = self.ui.document
        if (v == "landscape") ~= (doc.page_w > doc.page_h) then
            ScorePanel.closeForReload(self)
            UIManager:nextTick(function() self.ui:handleEvent(Event:new("SwapRotation")) end)
        end
        return true
    end
    Mscz.onMsczPanel_section = function(self, i)
        local t = (self.ui.document.result.toc or {})[i]
        if t then
            self.panel_section = i
            self.ui:handleEvent(Event:new("GotoPage", t.page))
        end
        return true
    end
    Mscz.onMsczPanel_defaults = function(self)
        self:saveDefaults()
        return true
    end
    Mscz.onMsczPanel_cache = function(self, i)
        if i == 1 then self:prepareAll() else self:clearCache() end
        return true
    end
    Mscz.onMsczPanel_info = function(self)
        self:showAbout()
        return true
    end
end

return ScorePanel
