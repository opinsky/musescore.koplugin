--[[--
MuseScore reader plugin: opens .mscz/.mscx files and adds a "Score" menu with
layout, transposition, chord and staff options.
]]

local DocumentRegistry = require("document/documentregistry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local MsczDocument = require("msczdocument")
local Pitch = require("msczlib/pitch")
require("msczlib/bbcanvas").setFontDir(plugin_dir .. "/fonts")

-- Register the document provider once, when the plugin is loaded.
if not DocumentRegistry.known_providers[MsczDocument.provider] then
    MsczDocument:register(DocumentRegistry)
end

-- Clefs with short names, for the quick panel
local CLEFS_SHORT = {
    { "auto", _("Automatic") }, { "G", _("Treble") },
    { "G8vb", _("Treble 8vb") }, { "F", _("Bass") },
    { "C3", _("Alto") }, { "C4", _("Tenor") },
    { "C1", _("Soprano") },
}

local Mscz = WidgetContainer:extend{
    name = "mscz",
    is_doc_only = false,
}

function Mscz:init()
    -- Remembered now: when the reader closes, the document is gone before the
    -- settings are saved (see onSaveSettings).
    self.showing_score = self:isScore()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    -- The file browser may have been built before our provider existed
    if self.ui and self.ui.file_chooser and not Mscz.refreshed_file_chooser then
        Mscz.refreshed_file_chooser = true
        UIManager:nextTick(function()
            if self.ui.file_chooser then self.ui.file_chooser:refreshPath() end
        end)
    end
end

-- Touch zones on the score page: a long press anywhere, or a tap on the
-- transposition label at the top left, opens the quick settings panel. Registered
-- once the reader is ready, so the zones they take over (text selection, menu
-- taps) exist.
function Mscz:onReaderReady()
    if not self.showing_score then return end
    local menu_taps = { "readermenu_tap", "readermenu_ext_tap", "readerconfigmenu_tap",
                        "readerconfigmenu_ext_tap", "tap_forward", "tap_backward" }
    self.ui:registerTouchZones({
        {
            id = "mscz_header_tap",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 0.3, ratio_h = 0.045 },
            overrides = menu_taps,
            handler = function() return self:showQuickPanel() end,
        },
        {
            id = "mscz_hold",
            ges = "hold",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = { "readerhighlight_hold" },
            handler = function()
                self.hold_opened = true
                return self:showQuickPanel()
            end,
        },
        {
            id = "mscz_hold_release",
            ges = "hold_release",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = { "readerhighlight_hold_release" },
            handler = function()
                local mine = self.hold_opened
                self.hold_opened = false
                return mine
            end,
        },
    })
end

local function mark(on, text) return on and ("\u{2713} " .. text) or text end

--- Quick settings panel: transposition, chords, layout, staff, rotation and the
-- sections of the score, as buttons over the page.
function Mscz:showQuickPanel()
    if not self:isScore() then return false end
    local ButtonDialog = require("ui/widget/buttondialog")
    local Event = require("ui/event")
    local doc = self.ui.document
    local s = self:settings()
    local tr = s.transposition or doc.meta.fileTransposition
    local dialog
    local function act(fn) return function() UIManager:close(dialog); fn() end end
    local function set(changes) return act(function() self:apply(changes) end) end

    local buttons = {
        {
            { text = mark(tr == "concert", _("Concert")), callback = set({ transposition = "concert" }) },
            { text = mark(tr == "Bb", "B\u{266D}"), callback = set({ transposition = "Bb" }) },
            { text = mark(tr == "Eb", "E\u{266D}"), callback = set({ transposition = "Eb" }) },
            { text = mark(s.concertKey and s.concertKey ~= doc.meta.concertKey, _("Key…")),
              callback = act(function() self:showKeyPanel() end) },
        },
        {
            { text = mark(not s.chordsConcert, _("Chords transposed")), callback = set({ chordsConcert = false }) },
            { text = mark(s.chordsConcert, _("Chords in concert")), callback = set({ chordsConcert = true }) },
        },
        {
            { text = mark(s.mode == "fit1", _("1 page")), callback = set({ mode = "fit1" }) },
            { text = mark(s.mode == "fit2", _("2 pages")), callback = set({ mode = "fit2" }) },
            { text = mark(s.mode == "sections", _("Sections")), callback = set({ mode = "sections" }) },
        },
        {
            { text = _("Staff…"), callback = act(function() self:showStaffPanel() end) },
            { text = doc.page_w > doc.page_h and _("Portrait") or _("Landscape"),
              callback = act(function()
                  UIManager:nextTick(function() self.ui:handleEvent(Event:new("SwapRotation")) end)
              end) },
        },
    }
    -- Section jumps, when the sections are on more than one page
    local toc = doc.result.toc or {}
    local pages = {}
    for _, t in ipairs(toc) do pages[t.page] = true end
    if next(pages) and next(pages, next(pages)) then
        local row
        for i, t in ipairs(toc) do
            if (i - 1) % 6 == 0 then row = {}; buttons[#buttons + 1] = row end
            row[#row + 1] = {
                text = t.title,
                callback = act(function() self.ui:handleEvent(Event:new("GotoPage", t.page)) end),
            }
        end
    end
    dialog = ButtonDialog:new{
        title = doc.meta.title,
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
    return true
end

function Mscz:showStaffPanel()
    local ButtonDialog = require("ui/widget/buttondialog")
    local s = self:settings()
    local dialog
    local function set(changes) return function() UIManager:close(dialog); self:apply(changes) end end
    local buttons, row = {}, nil
    for i, c in ipairs(CLEFS_SHORT) do
        if (i - 1) % 2 == 0 then row = {}; buttons[#buttons + 1] = row end
        row[#row + 1] = { text = mark((s.clef or "auto") == c[1], c[2]), callback = set({ clef = c[1] }) }
    end
    local o = s.octave or 0
    buttons[#buttons + 1] = {
        { text = mark(o == -1, _("8va lower")), callback = set({ octave = -1 }) },
        { text = mark(o == 0, _("As written")), callback = set({ octave = 0 }) },
        { text = mark(o == 1, _("8va higher")), callback = set({ octave = 1 }) },
    }
    dialog = ButtonDialog:new{ title = _("Staff"), title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

function Mscz:isScore()
    return self.ui and self.ui.document and self.ui.document.provider == MsczDocument.provider
end

function Mscz:settings()
    return self.ui.document.settings
end

--- Store new settings for this file and lay the score out again.
function Mscz:apply(changes)
    local s = {}
    for k, v in pairs(self:settings()) do s[k] = v end
    for k, v in pairs(changes) do s[k] = v end
    if s.transposition == nil then s.transposition = self.ui.document.meta.fileTransposition end
    self.ui.doc_settings:saveSetting("mscz", s)
    MsczDocument.pending_settings[self.ui.document.file] = s
    UIManager:nextTick(function()
        self.ui:reloadDocument(nil, true)
    end)
end

-- KOReader restores a paged document's rotation from "kopt_rotation_mode" when it
-- opens it, but that setting is saved by the bottom configuration panel, which
-- scores do not have. Save it here, so the rotation survives the reload after a
-- rotation or a settings change, and the score reopens in the same orientation.
function Mscz:onSaveSettings()
    -- On close, KOReader closes the document before saving settings, so don't
    -- look at self.ui.document here.
    if not self.showing_score or not self.ui.doc_settings or G_reader_settings:isTrue("lock_rotation") then
        return
    end
    local Screen = require("device").screen
    self.ui.doc_settings:saveSetting("kopt_rotation_mode", Screen:getRotationMode())
end

-- Re-layout when the screen is rotated, so the score fits the new orientation.
function Mscz:onSetDimensions(dimen)
    if not self:isScore() then return end
    local doc = self.ui.document
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    if w ~= doc.page_w or h ~= doc.page_h then
        if self.reload_scheduled then return end
        self.reload_scheduled = true
        MsczDocument.pending_settings[doc.file] = doc.settings
        UIManager:scheduleIn(0.3, function()
            self.reload_scheduled = false
            if self:isScore() then self.ui:reloadDocument(nil, true) end
        end)
    end
end

local function radio(self, key, value, text)
    return {
        text = text,
        checked_func = function()
            local v = self:settings()[key]
            if key == "transposition" and v == nil then v = self.ui.document.meta.fileTransposition end
            return v == value
        end,
        radio = true,
        callback = function() self:apply({ [key] = value }) end,
    }
end

local CLEFS = {
    { "auto", _("Automatic (as in the file)") },
    { "G", _("Treble") },
    { "G8vb", _("Treble, octave lower (8vb)") },
    { "F", _("Bass") },
    { "C3", _("Alto (viola)") },
    { "C4", _("Tenor") },
    { "C1", _("Soprano") },
}

function Mscz:prepareAll()
    local InfoMessage = require("ui/widget/infomessage")
    local msg = InfoMessage:new{ text = _("Preparing all views…"), dismissable = false }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local t0 = os.time()
    local made, cached = self.ui.document:prepareAll()
    UIManager:close(msg)
    UIManager:show(InfoMessage:new{
        text = T(_("Views ready: %1 laid out now, %2 already cached (%3 s)."), made, cached, os.time() - t0),
        timeout = 4,
    })
end

-- Keys offered for "Key change", as fifths (D♭ … F♯), concert pitch.
local KEYS = { -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6 }

--- Key name for the menus, the piece's own mode first: "Dm / F" for a minor piece.
function Mscz:keyLabel(k)
    local Pitch = require("msczlib/pitch")
    if self.ui.document.meta.keyMinor then
        return Pitch.keyName(k, true) .. " / " .. Pitch.keyName(k):match("^%S+")
    end
    return Pitch.keyName(k)
end

local WRITTEN_SHIFT = { Bb = 2, Eb = 3 } -- written key = concert key + these fifths

--- The key the player reads for concert key k, or nil at concert pitch.
function Mscz:readKey(k)
    local Pitch = require("msczlib/pitch")
    local s = self:settings()
    local shift = WRITTEN_SHIFT[s.transposition or self.ui.document.meta.fileTransposition]
    if not shift then return nil end
    local w = Pitch.shiftKey(k, shift)
    if self.ui.document.meta.keyMinor then return Pitch.keyName(w, true) end
    return Pitch.keyName(w):match("^%S+")
end

--- Key button text: concert key, and the key read on the instrument.
function Mscz:keyButtonText(k)
    local r = self:readKey(k)
    return r and (self:keyLabel(k) .. "  \u{2192} " .. r) or self:keyLabel(k)
end

--- The concert key shown (fifths): the chosen one, or the score's own.
function Mscz:currentKey()
    local k = self:settings().concertKey
    if k == nil or k == false then return self.ui.document.meta.concertKey or 0 end
    return k
end

--- Key change panel: pick the concert key; the instrument transposition still applies.
function Mscz:showKeyPanel()
    local ButtonDialog = require("ui/widget/buttondialog")
    local original = self.ui.document.meta.concertKey or 0
    local cur = self:currentKey()
    local dialog
    local function set(k)
        return function()
            UIManager:close(dialog)
            self:apply({ concertKey = (k ~= original) and k or false })
        end
    end
    local buttons, row = {}, nil
    for i, k in ipairs(KEYS) do
        if (i - 1) % 3 == 0 then row = {}; buttons[#buttons + 1] = row end
        row[#row + 1] = { text = mark(cur == k, self:keyButtonText(k)), callback = set(k) }
    end
    buttons[#buttons + 1] = {
        { text = mark(cur == original, T(_("Original key (%1)"), self:keyButtonText(original))), callback = set(original) },
    }
    dialog = ButtonDialog:new{
        title = self:readKey(0) and _("Concert key  \u{2192}  key you read") or _("Concert key"),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function Mscz:keyMenuItems()
    local original = self.ui.document.meta.concertKey or 0
    local items = {}
    local function item(k, text)
        return {
            text = text,
            radio = true,
            checked_func = function() return self:currentKey() == k end,
            callback = function() self:apply({ concertKey = (k ~= original) and k or false }) end,
        }
    end
    items[1] = item(original, T(_("Original key (%1)"), self:keyButtonText(original)))
    items[1].separator = true
    for _, k in ipairs(KEYS) do items[#items + 1] = item(k, self:keyButtonText(k)) end
    return items
end

function Mscz:addToMainMenu(menu_items)
    if not self:isScore() then return end
    local clefItems = {}
    for _, c in ipairs(CLEFS) do clefItems[#clefItems + 1] = radio(self, "clef", c[1], c[2]) end
    clefItems[#clefItems].separator = true
    clefItems[#clefItems + 1] = radio(self, "octave", 1, _("Octave higher"))
    clefItems[#clefItems + 1] = radio(self, "octave", 0, _("No octave change"))
    clefItems[#clefItems + 1] = radio(self, "octave", -1, _("Octave lower"))

    menu_items.mscz = {
        text = _("Score"),
        sorting_hint = "typeset",
        sub_item_table = {
            {
                text_func = function()
                    local doc = self.ui.document
                    return doc.page_w > doc.page_h and _("Switch to portrait") or _("Switch to landscape")
                end,
                help_text = _("Rotates the screen; the score is laid out again for the new orientation."),
                callback = function()
                    local Event = require("ui/event")
                    UIManager:nextTick(function() self.ui:handleEvent(Event:new("SwapRotation")) end)
                end,
                separator = true,
            },
            {
                text = _("Layout"),
                sub_item_table = {
                    radio(self, "mode", "fit1", _("Fit on one page")),
                    radio(self, "mode", "fit2", _("Fit on two pages")),
                    radio(self, "mode", "sections", _("One section per page")),
                },
            },
            {
                text_func = function()
                    local s = self:settings()
                    local t = s.transposition or self.ui.document.meta.fileTransposition
                    local names = { concert = _("Concert"), Bb = "B\u{266D}", Eb = "E\u{266D}" }
                    return T(_("Transposition: %1"), names[t] or _("as in file"))
                end,
                sub_item_table = {
                    radio(self, "transposition", "concert", _("Concert pitch (C)")),
                    radio(self, "transposition", "Bb", _("B\u{266D} instruments (clarinet, trumpet, soprano/tenor sax)")),
                    radio(self, "transposition", "Eb", _("E\u{266D} instruments (alto/baritone sax)")),
                },
            },
            {
                text_func = function()
                    return T(_("Key change: %1 (concert)"), self:keyLabel(self:currentKey()))
                end,
                help_text = _("Transpose the piece to another key, chosen in concert pitch. The transposition for your instrument is added: a piece moved to concert C reads in D for B\u{266D} instruments."),
                sub_item_table_func = function() return self:keyMenuItems() end,
            },
            {
                text = _("Keep chords in concert pitch"),
                help_text = _("Show the notes for your instrument but the chord symbols at concert pitch, so players of C instruments (guitar, cavaquinho, piano) can read along."),
                checked_func = function() return self:settings().chordsConcert end,
                callback = function() self:apply({ chordsConcert = not self:settings().chordsConcert }) end,
            },
            {
                text = _("Staff"),
                sub_item_table = clefItems,
                separator = true,
            },
            {
                text = _("Use these settings for new scores"),
                keep_menu_open = true,
                callback = function()
                    local s = {}
                    for k, v in pairs(self:settings()) do s[k] = v end
                    s.concertKey = nil -- a key change is for this score only
                    G_reader_settings:saveSetting("mscz_defaults", s)
                    UIManager:show(require("ui/widget/notification"):new{ text = _("Saved as default for new scores.") })
                end,
            },
            {
                text = _("Prepare all views"),
                help_text = _("Lay out this score in advance for both orientations, every layout mode, concert/B\u{266D}/E\u{266D} and both chord options, so switching is instant."),
                keep_menu_open = true,
                callback = function() self:prepareAll() end,
            },
            {
                text = _("Clear cached layouts"),
                keep_menu_open = true,
                callback = function()
                    MsczDocument.clearCache()
                    UIManager:show(require("ui/widget/notification"):new{ text = _("Cached layouts cleared.") })
                end,
                separator = true,
            },
            {
                text = _("About this score"),
                keep_menu_open = true,
                callback = function()
                    local m = self.ui.document.meta
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{
                        text = T(_("%1\n%2\n\nInstrument: %3\nForm: %4\nSaved with MuseScore %5"),
                            m.title or "", m.composer or "", m.instrument or "?",
                            table.concat(m.form or {}, " "), m.version or "?"),
                    })
                end,
            },
        },
    }
end

logger.dbg("mscz: plugin loaded from", plugin_dir)

return Mscz
