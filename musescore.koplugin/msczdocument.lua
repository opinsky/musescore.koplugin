--[[--
KOReader document provider for MuseScore files (.mscz, .mscx).

The score is laid out for the current screen size (one page = one screen) and
drawn directly into Blitbuffers, so KOReader's paging, table of contents and
bookmarks work as for any paged document.
]]

local Blitbuffer = require("ffi/blitbuffer")
local DocCache = require("document/doccache")
local DocSettings = require("docsettings")
local Document = require("document/document")
local DrawContext = require("ffi/drawcontext")
local Geom = require("ui/geometry")
local TileCacheItem = require("document/tilecacheitem")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Engine = require("msczlib/engine")
local BBCanvas = require("msczlib/bbcanvas")
local Cache = require("msczlib/cache")
local Names = require("msczlib/names")

local MsczDocument = Document:extend{
    provider = "msczdocument",
    provider_name = "MuseScore",
    is_color_capable = false,
    dc_null = DrawContext.new(),
    -- settings handed over by the plugin before a reload, by file path
    pending_settings = {},
}

MsczDocument.DEFAULTS = {
    mode = "fit1",            -- fit1 | fit2 | sections
    transposition = nil,      -- nil (as the file) | concert | Bb | Eb
    concertKey = false,       -- false (original key) | fifths -6..6, concert pitch
    chordsConcert = false,
    clef = "auto",
    octave = 0,
}

local function screenSize()
    local Screen = require("device").screen
    return Screen:getWidth(), Screen:getHeight()
end

--- Folder for cached layouts (inside KOReader's cache folder).
function MsczDocument.cacheDir()
    local DataStorage = require("datastorage")
    return DataStorage:getDataDir() .. "/cache/mscz-layouts"
end

function MsczDocument:init()
    self.render_mode = 0
    self.info.has_pages = true
    self.info.configurable = false
    local attr = lfs.attributes(self.file) or {}
    self.mod_time = attr.modification or 0
    self.fileinfo = { path = self.file, size = attr.size or 0, mtime = self.mod_time }
    self.cache_dir = MsczDocument.cacheDir()
    self.state = {} -- holds the parsed score once needed (a cache hit does not parse)
    local ok, meta = pcall(Engine.metaFor, self.fileinfo, self.cache_dir, self.state)
    if not ok then
        error("Failed to open MuseScore file: " .. tostring(meta))
    end
    self.meta = meta
    -- Base Document:close() calls self._document:close()
    self._document = { close = function() BBCanvas.clear() end }
    self.is_open = true
    self:relayout(self:loadSettings())
end

--- The parsed score (parsed on first use).
function MsczDocument:getScoreDoc()
    self.state.doc = self.state.doc or Engine.open(self.file)
    return self.state.doc
end

--- Settings: pending (from the plugin) > this file's sidecar > global defaults.
function MsczDocument:loadSettings()
    local s = {}
    for k, v in pairs(MsczDocument.DEFAULTS) do s[k] = v end
    local global = G_reader_settings and G_reader_settings:readSetting("mscz_defaults")
    if global then for k, v in pairs(global) do s[k] = v end end
    local pending = MsczDocument.pending_settings[self.file]
    local own = pending
    if not own and DocSettings:hasSidecarFile(self.file) then
        own = DocSettings:open(self.file):readSetting("mscz")
    end
    if own then for k, v in pairs(own) do s[k] = v end end
    -- Free transposition was removed: such scores open at concert pitch
    if s.transposition == "free" then s.transposition = "concert" end
    s.semitones = nil
    -- The 8vb clefs were removed from the choices: the plain clef an octave up
    -- draws the same notes (the file's own 8vb clef still shows under Auto)
    local plain = { G8vb = "G", F8vb = "F" }
    if plain[s.clef] then s.clef, s.octave = plain[s.clef], (s.octave or 0) + 1 end
    MsczDocument.pending_settings[self.file] = nil
    return s
end

--- Layout options for settings at a screen size.
function MsczDocument:layoutOptions(settings, w, h)
    local opts = { width = w, height = h }
    for k, v in pairs(settings) do opts[k] = v end
    if opts.transposition == nil then opts.transposition = self.meta.fileTransposition end
    return opts
end

function MsczDocument:relayout(settings)
    self.settings = settings
    local w, h = screenSize()
    self.page_w, self.page_h = w, h
    local opts = self:layoutOptions(settings, w, h)
    local t0 = os.clock()
    local ok, entry, hit = pcall(Engine.layoutFor, self.fileinfo, opts, self.cache_dir, self.state)
    if not ok then
        logger.err("mscz: layout failed:", entry)
        error(entry)
    end
    logger.dbg("mscz:", hit and "cached layout" or "laid out", #entry.result.pages, "page(s) in",
        os.clock() - t0, "s")
    self.result = entry.result
    self.info.number_of_pages = #entry.result.pages
    -- Identifies this exact view (settings, screen size, file version). Page tiles
    -- in KOReader's memory cache are keyed with it: a reload with other settings
    -- creates a new document object, and a plain counter would repeat and bring
    -- back the previous view's pages.
    self.layout_id = Cache.fileName(Cache.key(self.fileinfo.path, self.fileinfo.size, self.fileinfo.mtime, opts))
end

--- Lay out and cache every common combination (both orientations, all layout
-- modes, concert/Bb/Eb, chords following or in concert) for this score.
-- progress(done, total) is called after each one. Returns laid out, already cached.
function MsczDocument:prepareAll(progress)
    local w, h = screenSize()
    local combos = Engine.allCombinations(self:layoutOptions(self.settings, w, h), w, h)
    local made, cached = 0, 0
    for i, opts in ipairs(combos) do
        local ok, _, hit = pcall(Engine.layoutFor, self.fileinfo, opts, self.cache_dir, self.state)
        if ok and hit then cached = cached + 1 elseif ok then made = made + 1
        else logger.warn("mscz: could not prepare", opts.mode, opts.transposition) end
        if progress then progress(i, #combos) end
    end
    return made, cached
end

function MsczDocument.clearCache()
    Cache.clear(MsczDocument.cacheDir())
end

function MsczDocument:isLandscapeLayout()
    return self.page_w > self.page_h
end

function MsczDocument:getNativePageDimensions(pageno)
    return Geom:new{ w = self.page_w, h = self.page_h }
end

function MsczDocument:getUsedBBox(pageno)
    return { x0 = 0, y0 = 0, x1 = self.page_w, y1 = self.page_h }
end

function MsczDocument:getPageCount()
    return self.info.number_of_pages
end

--- Title and authors from the score itself (not the file name), for the file
-- browser, book info, history and the reader's title.
function MsczDocument:getDocumentProps()
    local m = self.meta
    local fileName = self.file:match("([^/]+)%.[^./]+$") or self.file
    local desc = {}
    if m.instrument then desc[#desc + 1] = m.instrument end
    if m.form and #m.form > 0 then desc[#desc + 1] = "Form: " .. table.concat(m.form, " ") end
    return {
        title = Names.displayTitle(m.title, fileName, m.titleFromFile),
        authors = Names.authors(m.composer),
        keywords = "MuseScore",
        description = table.concat(desc, " \u{00B7} "),
    }
end

function MsczDocument:getToc()
    local toc = {}
    for _, t in ipairs(self.result.toc) do
        toc[#toc + 1] = { title = "Section " .. t.title, page = t.page, depth = 1 }
    end
    return toc
end

function MsczDocument:getCoverPageImage()
    local okDoc, doc = pcall(self.getScoreDoc, self)
    local png = okDoc and doc.score.thumbnail
    if not png then return nil end
    local RenderImage = require("ui/renderimage")
    local ok, bb = pcall(RenderImage.renderImageData, RenderImage, png, #png)
    return ok and bb or nil
end

-- No text layer: these keep highlight/dictionary lookups from failing.
function MsczDocument:getPageText() return {} end
function MsczDocument:getTextBoxes() return nil end
function MsczDocument:getWordFromPosition() return nil end
function MsczDocument:getTextFromPositions() return nil end
function MsczDocument:getPageLinks() return nil end

function MsczDocument:getFullPageHash(pageno, zoom, rotation, gamma, saturation)
    return Document.getFullPageHash(self, pageno, zoom, rotation, gamma, saturation)
        .. "|mscz" .. self.layout_id .. "|" .. self.page_w .. "x" .. self.page_h
end

function MsczDocument:getPagePartHash(pageno, zoom, rotation, gamma, saturation, rect)
    return Document.getPagePartHash(self, pageno, zoom, rotation, gamma, saturation, rect)
        .. "|mscz" .. self.layout_id .. "|" .. self.page_w .. "x" .. self.page_h
end

--- Render a page (or part of it) into a cached tile.
function MsczDocument:renderPage(pageno, rect, zoom, rotation, gamma, saturation, hinting)
    local is_prescaled = rect and rect.scaled_rect ~= nil or false
    local hash
    if is_prescaled then
        hash = self:getPagePartHash(pageno, zoom, rotation, gamma, saturation, rect)
    else
        hash = self:getFullPageHash(pageno, zoom, rotation, gamma, saturation)
    end
    local tile = DocCache:check(hash, TileCacheItem)
    if tile then return tile end

    local page_size = self:getPageDimensions(pageno, zoom, rotation)
    local size = is_prescaled and rect.scaled_rect or page_size
    if not is_prescaled and not DocCache:willAccept(size.w * size.h + 512) and rect then
        hash = hash .. "|" .. tostring(rect)
        size = rect
    end
    tile = TileCacheItem:new{
        persistent = false,
        doc_path = self.file,
        created_ts = os.time(),
        excerpt = size,
        pageno = pageno,
        bb = Blitbuffer.new(size.w, size.h),
    }
    tile.size = tonumber(tile.bb.stride) * tile.bb.h + 512
    local page = self.result.pages[pageno]
    if page then
        local ok, err = pcall(BBCanvas.drawPage, tile.bb, page.ops, zoom, size.x or 0, size.y or 0)
        if not ok then logger.err("mscz: drawing page", pageno, "failed:", err) end
    else
        tile.bb:fill(Blitbuffer.COLOR_WHITE)
    end
    DocCache:insert(hash, tile)
    return tile
end

function MsczDocument:register(registry)
    registry:addProvider("mscz", "application/x-musescore", self, 100)
    registry:addProvider("mscx", "application/x-musescore+xml", self, 100)
end

return MsczDocument
