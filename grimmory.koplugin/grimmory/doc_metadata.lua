local Cache = require("cache")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local util = require("util")

local GrimmoryLogger = require("grimmory/logger")
local logger = GrimmoryLogger:new()

local function apply_dom_version(settings)
    -- Hack to prevent us from getting a weird message from koreader
    -- There may be another way but this seems to be the simplest
    -- and we only set it if it's not already set.
    settings:saveSetting(
        "cre_dom_version",
        settings:readSetting("cre_dom_version", 20200223)
    )
end

---@class GrimmoryDocMetadata
---@field private props_cache any
---@field private ui any
local DocMetadata = {}

function DocMetadata:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    o:init()
    return o
end

function DocMetadata:init()
    self.props_cache = Cache:new({ slots = 1024 })
end

function DocMetadata:purge(path)
    local settings = self:getDocSettings(path)

    if settings ~= nil then
        settings:purge()
    end
end

function DocMetadata:getDocSettings(path, fresh)
    if self.ui and self.ui.document ~= nil and self.ui.document.file ~= nil then
        if self.ui.document.file == path and self.ui.doc_settings then
            if fresh then
                local settings = DocSettings:open(path)

                self.ui.doc_settings.data = settings.data
            end

            return self.ui.doc_settings
        end
    end

    return DocSettings:open(path)
end

function DocMetadata:getDocProps(path)
    local book_md5 = util.partialMD5(path)

    local cache_value = self.props_cache:get(book_md5)
    if cache_value ~= nil then
        logger:dbg("Props Cache Hit", path)
        return cache_value
    end

    local settings = self:getDocSettings(path)

    local props = settings:readSetting("doc_props")

    if props ~= nil then
        self.props_cache:insert(book_md5, props)
        return props
    end

    logger:dbg("Falling back to reading document directly")

    -- If still no book_props, open the document to get them
    local document = DocumentRegistry:hasProvider(path) and DocumentRegistry:openDocument(path)
    if document then
        local loaded = true
        if document.loadDocument then -- CreDocument
            -- load only metadata
            if not document:loadDocument(false) then
                -- failed loading, calling other methods would segfault
                loaded = false
            end
        end

        if loaded then
            props = document:getProps()
        end
        document:close()
    end

    if props ~= nil then
        self.props_cache:insert(book_md5, props)
        return props
    end

    logger:dbg("No props can be found")

    self.props_cache:insert(book_md5, {})
    return {}
end

function DocMetadata:getIdentifiers(path)
    local props = self:getDocProps(path)
    if type(props.identifiers) ~= "string" or props.identifiers == "" then
        return {}
    end

    local identifiers = {}

    for key, value in props.identifiers:gmatch("([^\n]+):([^\n:]+)") do
        identifiers[key:lower()] = value
    end

    return identifiers
end

function DocMetadata:getIdentifier(path, typeOrTypes)
    local identifiers = self:getIdentifiers(path)

    if type(typeOrTypes) ~= "table" then
        typeOrTypes = { typeOrTypes }
    end

    for _, key in ipairs(typeOrTypes) do
        if identifiers[key] then
            return identifiers[key]
        end
    end

    return nil
end

function DocMetadata:getISBN(path)
    return self:getIdentifier(
        path,
        {
            "isbn13",
            "urn:isbn13",
            "isbn10",
            "isbn",
            "urn:isbn",
        }
    )
end

function DocMetadata:getASIN(path)
    return self:getIdentifier(
        path,
        { "amazon", "urn:amazon", "mobi-asin" }
    )
end

function DocMetadata:getTitle(path)
    return self:getDocProps(path).title
end

function DocMetadata:getAuthor(path)
    return self:getDocProps(path).authors
end

---@param path string
---@param book Book
function DocMetadata:isBook(path, book)
    local isbn = self:getISBN(path)
    local asin = self:getASIN(path)

    if isbn and isbn == book.metadata.isbn10 then
        return true
    end

    if isbn and isbn == book.metadata.isbn13 then
        return true
    end

    if asin and asin == book.metadata.asin then
        return true
    end

    return false
end

---@param path string
function DocMetadata:clearProgress(path)
    local settings = self:getDocSettings(path)

    apply_dom_version(settings)

    settings:delSetting("percent_finished")
    settings:delSetting("last_xpointer")
    settings:delSetting("last_page")

    settings:flush()
end

---@param path string
---@param percent number | nil
---@param xpointer string | nil
---@param page number | nil
function DocMetadata:setProgress(path, percent, xpointer, page)
    local settings = self:getDocSettings(path)

    apply_dom_version(settings)

    if percent ~= nil then
        settings:saveSetting("percent_finished", percent / 100)
    end

    if xpointer ~= nil then
        settings:saveSetting("last_xpointer", xpointer)
    end

    if page ~= nil then
        settings:saveSetting("last_page", page)
    end

    settings:flush()
end

function DocMetadata:getAnnotations(path)
    local settings = self:getDocSettings(path)

    return settings:readSetting("annotations") or {}
end

function DocMetadata:setAnnotations(path, annotations)
    local settings = self:getDocSettings(path)

    settings:saveSetting("annotations_externally_modified", true)
    settings:saveSetting("annotations", annotations)

    settings:flush()
end

-- Persist the edit and its intent together. Missing IDs from pre-upgrade sidecars
-- are not proof of deletion. Only KOReader's explicit removal event is.
function DocMetadata:markAnnotationChange(path, annotation, removed)
    local settings = self:getDocSettings(path)
    if self.ui and self.ui.annotation and self.ui.annotation.annotations then
        settings:saveSetting("annotations", self.ui.annotation.annotations)
    end
    local id = annotation.grimmory_id
    if id then
        local dirty = settings:readSetting("modified_grimmory_annotations") or {}
        local deleted = settings:readSetting("grimmory_deletions") or {}
        local found = false
        for _, v in ipairs(dirty) do if v == id then found = true end end
        if not found then dirty[#dirty + 1] = id end
        deleted[tostring(id)] = removed and {previous = annotation.grimmory_base} or nil
        settings:saveSetting("modified_grimmory_annotations", dirty)
        settings:saveSetting("grimmory_deletions", deleted)
    end
    settings:saveSetting("grimmory_pending", true)
    settings:saveSetting("grimmory_revision", (settings:readSetting("grimmory_revision") or 0) + 1)
    return settings:flush()
end

function DocMetadata:hasPendingAnnotations(path)
    if not DocSettings:hasSidecarFile(path) then return false end
    local settings = self:getDocSettings(path)
    if settings:readSetting("grimmory_pending") then return true end
    if next(settings:readSetting("modified_grimmory_annotations") or {}) then return true end
    for _, a in ipairs(settings:readSetting("annotations") or {}) do
        if a.pos0 and a.pos1 and not a.grimmory_id then return true end
    end
    return false
end

function DocMetadata:annotationChanges(path)
    local settings = self:getDocSettings(path)
    local modified = {}
    for _, id in ipairs(settings:readSetting("modified_grimmory_annotations") or {}) do
        modified[id] = true
    end
    return {
        modified = modified,
        deleted = settings:readSetting("grimmory_deletions") or {},
        revision = settings:readSetting("grimmory_revision") or 0,
    }
end

function DocMetadata:commitAnnotations(path, rows, changes)
    -- The worker may have forked before the user made another edit.
    local settings = DocSettings:open(path)
    if (settings:readSetting("grimmory_revision") or 0) ~= changes.revision then
        return false, "local edits during sync"
    end
    settings:saveSetting("annotations", rows)
    settings:saveSetting("annotations_externally_modified", true)
    settings:delSetting("modified_grimmory_annotations")
    settings:delSetting("grimmory_deletions")
    settings:delSetting("grimmory_pending")
    if not settings:flush() then return false, "sidecar write failed" end
    if self.ui and self.ui.document and self.ui.document.file == path and self.ui.doc_settings then
        self.ui.doc_settings.data = settings.data
    end
    return true
end

return DocMetadata
