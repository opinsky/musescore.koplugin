--[[--
Minimal XML parser for MuseScore files.

Produces a tree of nodes: { tag = "Note", attr = { ... }, kids = { node | string, ... } }.
Mixed content is kept in order (MuseScore text such as `D.S. al <sym>coda</sym>`).
Whitespace-only text between elements is dropped. No DTD or namespace support:
MuseScore files need neither.
]]

local M = {}

local Node = {}
Node.__index = Node

local entities = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function utf8char(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000),
            0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function unescape(s)
    if not s:find("&", 1, true) then return s end
    return (s:gsub("&(#?[%w]+);", function(e)
        if e:sub(1, 2) == "#x" then return utf8char(tonumber(e:sub(3), 16)) end
        if e:sub(1, 1) == "#" then return utf8char(tonumber(e:sub(2))) end
        return entities[e] or ("&" .. e .. ";")
    end))
end
M.unescape = unescape

local function parseAttrs(s)
    local attr = {}
    for k, q, v in s:gmatch("([%w_:%-%.]+)%s*=%s*(['\"])(.-)%2") do
        attr[k] = unescape(v)
    end
    return attr
end

--- Parse an XML string; returns the root element node.
function M.parse(src)
    local root = setmetatable({ tag = "#document", attr = {}, kids = {} }, Node)
    local stack = { root }
    local pos, len = 1, #src
    while pos <= len do
        local lt = src:find("<", pos, true)
        if not lt then lt = len + 1 end
        if lt > pos then
            local text = src:sub(pos, lt - 1)
            if text:find("%S") then
                local cur = stack[#stack]
                cur.kids[#cur.kids + 1] = unescape(text)
            end
        end
        if lt > len then break end
        local c = src:sub(lt + 1, lt + 1)
        if c == "?" then
            pos = assert(src:find("?>", lt, true), "unterminated PI") + 2
        elseif src:sub(lt, lt + 3) == "<!--" then
            pos = assert(src:find("-->", lt, true), "unterminated comment") + 3
        elseif src:sub(lt, lt + 8) == "<![CDATA[" then
            local e = assert(src:find("]]>", lt, true), "unterminated CDATA")
            local cur = stack[#stack]
            cur.kids[#cur.kids + 1] = src:sub(lt + 9, e - 1)
            pos = e + 3
        elseif c == "!" then
            pos = assert(src:find(">", lt, true), "unterminated declaration") + 1
        elseif c == "/" then
            local e = assert(src:find(">", lt, true), "unterminated end tag")
            local name = src:sub(lt + 2, e - 1):match("^%s*(.-)%s*$")
            local cur = table.remove(stack)
            if cur.tag ~= name then
                error(("mismatched tag: <%s> closed by </%s>"):format(cur.tag, name))
            end
            pos = e + 1
        else
            -- Start tag; attribute values may contain '>' so scan quoted strings.
            local i, q = lt + 1, nil
            while i <= len do
                local ch = src:sub(i, i)
                if q then
                    if ch == q then q = nil end
                elseif ch == '"' or ch == "'" then
                    q = ch
                elseif ch == ">" then
                    break
                end
                i = i + 1
            end
            local body = src:sub(lt + 1, i - 1)
            local selfclose = body:sub(-1) == "/"
            if selfclose then body = body:sub(1, -2) end
            local name, rest = body:match("^([^%s/>]+)(.*)$")
            local node = setmetatable({ tag = name, attr = parseAttrs(rest or ""), kids = {} }, Node)
            local cur = stack[#stack]
            cur.kids[#cur.kids + 1] = node
            if not selfclose then stack[#stack + 1] = node end
            pos = i + 1
        end
    end
    if #stack ~= 1 then error("unclosed tag <" .. stack[#stack].tag .. ">") end
    for _, k in ipairs(root.kids) do
        if type(k) == "table" then return k end
    end
    error("no root element")
end

--- First child element with this tag.
function Node:child(tag)
    for _, k in ipairs(self.kids) do
        if type(k) == "table" and k.tag == tag then return k end
    end
end

--- Iterator over child elements (optionally only those with this tag).
function Node:each(tag)
    local i = 0
    return function()
        while true do
            i = i + 1
            local k = self.kids[i]
            if k == nil then return nil end
            if type(k) == "table" and (tag == nil or k.tag == tag) then return k end
        end
    end
end

--- Concatenated plain text of this node (direct text children only).
function Node:text()
    local out = {}
    for _, k in ipairs(self.kids) do
        if type(k) == "string" then out[#out + 1] = k end
    end
    return table.concat(out)
end

--- Text of the first child with this tag, or nil.
function Node:childText(tag)
    local c = self:child(tag)
    return c and c:text() or nil
end

--- Number value of the first child with this tag, or default.
function Node:childNum(tag, default)
    local t = self:childText(tag)
    return t and tonumber(t) or default
end

--- Depth-first search for all descendants with this tag.
function Node:findAll(tag, out)
    out = out or {}
    for _, k in ipairs(self.kids) do
        if type(k) == "table" then
            if k.tag == tag then out[#out + 1] = k end
            k:findAll(tag, out)
        end
    end
    return out
end

return M
