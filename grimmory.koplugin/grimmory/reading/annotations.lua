local DocumentRegistry = require("document/documentregistry")

local GrimmoryCFIResolver = require("grimmory/cfi_resolver")


---@param value integer
---@return string
local function to_annotation_datetime(value)
    if value == nil then
        return nil
    end

    local parsed = os.date("!*t", value)
    return string.format(
        "%04d-%02d-%02d %02d:%02d:%02dZ",
        parsed.year,
        parsed.month,
        parsed.day,
        parsed.hour,
        parsed.min,
        parsed.sec
    )
end

---@param document_path string
---@param callback (fun(resolver: GrimmoryCFIResolver): nil)
local function with_cfi_resolver(document_path, callback)
    local document = (
        DocumentRegistry:hasProvider(document_path) and
        DocumentRegistry:openDocument(document_path)
    )

    if not document then return false end
    local ok, converted = pcall(function()
        if document.loadDocument and not document:loadDocument(true) then return false end
        callback(GrimmoryCFIResolver:new(document))
        return true
    end)
    document:close()
    return ok and converted
end

local KOREADER_COLOR_MAP = {
    yellow = "#FFC107",
    green = "#4ADE80",
    cyan = "#38BDF8",
    pink = "#F472B6",
    orange = "#FB923C",
    red = "#FB523C",
    purple = "#F452FC",
    blue = "#0248F8",
    gray = "#AAAAAA",
    white = "#FAFAFA",
}

local GRIMMORY_COLOR_MAP = {
    ["#FFC107"] = "yellow",
    ["#4ADE80"] = "green",
    ["#38BDF8"] = "cyan",
    ["#F472B6"] = "pink",
    ["#FB923C"] = "orange",
    ["#FB523C"] = "red",
    ["#F452FC"] = "purple",
    ["#0248F8"] = "blue",
    ["#AAAAAA"] = "gray",
    ["#FAFAFA"] = "white",
}

local KOREADER_STYLE_MAP = {
    lighten    = "highlight",
    underscore = "underline",
    strikeout  = "strikethrough",
}

local GRIMMORY_STYLE_MAP = {
    highlight = "lighten",
    underline = "underscore",
    strikethrough = "strikeout",
}

local DEFAULT_KOREADER_COLOR = "yellow"
local DEFAULT_KOREADER_STYLE = "lighten"
local DEFAULT_GRIMMORY_COLOR = KOREADER_COLOR_MAP[DEFAULT_KOREADER_COLOR]
local DEFAULT_GRIMMORY_STYLE = KOREADER_STYLE_MAP[DEFAULT_KOREADER_STYLE]

---@class GrimmoryReadingAnnotations
---@field doc_metadata GrimmoryDocMetadata
local GrimmoryReadingAnnotations = {}

function GrimmoryReadingAnnotations:new(doc_metadata)
    local o = {
        doc_metadata = doc_metadata,
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

local function normalize_xpointer(xpointer)
    if xpointer == nil then
        return ""
    end

    -- /p[1]/ -> /p/
    xpointer = xpointer:gsub("%[1%]", "")

    -- /text().0 -> /text()
    xpointer = xpointer:gsub("%.0$", "")

    return xpointer
end

---@param a string
---@param b string
---@return bool
local function is_same_xpointer(a, b)
    return normalize_xpointer(a) == normalize_xpointer(b)
end

local function values(row)
    return {note = row.note, color = row.color, style = row.style}
end

local function local_values(row)
    return {
        note = row.note,
        color = KOREADER_COLOR_MAP[row.color] or DEFAULT_GRIMMORY_COLOR,
        style = KOREADER_STYLE_MAP[row.drawer] or DEFAULT_GRIMMORY_STYLE,
    }
end

function GrimmoryReadingAnnotations:convertRemote(path, rows)
    return with_cfi_resolver(path, function(resolver)
        for _, a in ipairs(rows) do
            local first, last = resolver:cfiRangeToXPointers(a.cfi)
            assert(type(first) == "string" and first ~= "" and type(last) == "string" and last ~= "")
            a.pos0, a.pos1 = first, last
        end
    end)
end

function GrimmoryReadingAnnotations:applyAnnotations(path, remote, changes)
    if not changes and not self:convertRemote(path, remote) then return false, "conversion failed" end
    local result, previous, unlinked = {}, {}, {}
    for _, a in ipairs(self.doc_metadata:getAnnotations(path)) do
        if a.grimmory_id then
            previous[a.grimmory_id] = a
        else
            result[#result + 1] = a
            if a.pos0 and a.pos1 then unlinked[#unlinked + 1] = a end
        end
    end
    for _, row in ipairs(remote) do
        local old = previous[row.id]
        local dest = {}
        if not old then
            for i, a in ipairs(unlinked) do
                if is_same_xpointer(a.pos0, row.pos0) and is_same_xpointer(a.pos1, row.pos1) then
                    old = table.remove(unlinked, i)
                    for j, item in ipairs(result) do
                        if item == old then result[j] = dest; break end
                    end
                    break
                end
            end
        end
        if not old or old.grimmory_id then result[#result + 1] = dest end
        for k, v in pairs(old or {}) do dest[k] = v end
        dest.grimmory_id = row.id
        dest.datetime = to_annotation_datetime(row.created_at) or dest.datetime
        dest.datetime_updated = to_annotation_datetime(row.updated_at)
        dest.color = GRIMMORY_COLOR_MAP[(row.color or ""):upper()] or DEFAULT_KOREADER_COLOR
        dest.drawer = GRIMMORY_STYLE_MAP[row.style] or DEFAULT_KOREADER_STYLE
        dest.chapter, dest.text, dest.note = row.chapter, row.text, row.note ~= "" and row.note or nil
        dest.page, dest.pos0, dest.pos1 = row.pos0, row.pos0, row.pos1
        if changes then
            dest.grimmory_base = {
                server_values = values(row), local_values = local_values(dest), text = dest.text,
                pos0 = dest.pos0, pos1 = dest.pos1,
            }
        end
    end
    if changes then
        if #unlinked > 0 then return false, "unmatched local highlight" end
        return self.doc_metadata:commitAnnotations(path, result, changes)
    end
    self.doc_metadata:setAnnotations(path, result)
    return true
end

---@return GrimmoryAnnotation[] annotations
function GrimmoryReadingAnnotations:getAnnotations(book_path)
    -- Get annotations for book
    local annotations = self.doc_metadata:getAnnotations(book_path)

    local grimmory_annotations = {}

    local converted = with_cfi_resolver(
        book_path,
        function(cfi_resolver)
            for _, annotation in ipairs(annotations) do
                -- Annotations without pos0 / pos1 are bookmarks
                if annotation.pos0 or annotation.pos1 or annotation.grimmory_id then
                    assert(annotation.pos0 and annotation.pos1)
                    local first, last = annotation.pos0, annotation.pos1
                    ---@type GrimmoryAnnotation
                    local grimmory_annotation = {
                        id = annotation.grimmory_id,
                        book_id = -1,
                        cfi = cfi_resolver:xpointerRangeToCFI(annotation.pos0, annotation.pos1),
                        chapter = annotation.chapter,
                        text = annotation.text,
                        note = annotation.note,
                        color = KOREADER_COLOR_MAP[annotation.color] or DEFAULT_GRIMMORY_COLOR,
                        style = KOREADER_STYLE_MAP[annotation.drawer] or DEFAULT_GRIMMORY_STYLE,
                    }

                    local row = grimmory_annotation
                    assert(type(row.cfi) == "string" and row.cfi ~= "")
                    row.previous = annotation.grimmory_base
                    row.matches = function(other)
                        return row.cfi == other.cfi or (is_same_xpointer(first, other.pos0)
                            and is_same_xpointer(last, other.pos1))
                    end
                    table.insert(grimmory_annotations, row)
                end
            end
        end
    )

    if converted then return grimmory_annotations end
end

return GrimmoryReadingAnnotations