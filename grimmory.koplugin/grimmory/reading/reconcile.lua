-- Each retry starts with the server's current state. No mutation is acknowledged
-- locally until the entire book has been read back and verified.
local Reconcile = {}

local function index(rows)
    local by_id, by_range = {}, {}
    for _, row in ipairs(rows) do
        if not row.id or not row.cfi or by_id[row.id] or by_range[row.cfi] then
            return nil
        end
        by_id[row.id], by_range[row.cfi] = row, row
    end
    return by_id, by_range
end

local function same(a, b)
    return a and b and (a.note or "") == (b.note or "") and a.style == b.style
        and (a.color or ""):upper() == (b.color or ""):upper()
end

local function plan(local_rows, remote, changes)
    local by_id, by_range = index(remote)
    if not by_id then return nil, "invalid response" end
    local writes, seen, locations = {}, {}, {}
    for _, row in ipairs(local_rows) do
        if locations[row.cfi] or (row.id and seen[row.id]) then return nil, "duplicate highlight" end
        locations[row.cfi] = true
        local old = row.previous
        local existing = by_id[row.id]
        if row.id then
            seen[row.id] = true
            if changes.deleted[tostring(row.id)] then return nil, "deletion conflict" end
            if old and (old.text ~= row.text or (old.pos0 and not row.matches(old))) then
                return nil, "highlight range or text changed"
            end
            if changes.modified[row.id] or (old and not same(row, old.local_values)) then
                if not existing then return nil, "removed on server" end
                -- Grimmory's PUT cannot move or retarget a highlight.
                if not row.matches(existing) or row.text ~= existing.text then
                    return nil, "highlight range or text changed"
                end
                -- Keep server colors and styles that KOReader cannot represent.
                if old then
                    for _, field in ipairs({"color", "style"}) do
                        if row[field] == old.local_values[field] then row[field] = old.server_values[field] end
                    end
                end
                if not same(row, existing) then
                    if old and not same(existing, old.server_values) then return nil, "concurrent edits" end
                    writes[#writes + 1] = {op = "update", row = row}
                end
            end
        else
            existing = by_range[row.cfi]
            if not existing then
                for _, candidate in ipairs(remote) do
                    if row.matches(candidate) then
                        if existing then return nil, "ambiguous highlight" end
                        existing = candidate
                    end
                end
            end
            if existing then
                -- A previous POST may have committed before its response was lost.
                if row.text ~= existing.text or not same(row, existing) then
                    return nil, "different highlight at this location"
                end
            else
                writes[#writes + 1] = {op = "create", row = row}
            end
        end
    end
    for id in pairs(changes.modified) do
        if not seen[id] and not changes.deleted[tostring(id)] and by_id[id] then
            return nil, "missing local edit"
        end
    end
    for key, deletion in pairs(changes.deleted) do
        local existing = by_id[tonumber(key)]
        if existing then
            if deletion.previous and not same(existing, deletion.previous.server_values) then
                return nil, "edited on server before deletion"
            end
            writes[#writes + 1] = {op = "delete", row = existing}
        end
    end
    return writes
end

function Reconcile.sync(api, reader, metadata, path, book_id)
    local changes = metadata:annotationChanges(path)
    local ok, remote = api:getAnnotations(book_id)
    if not ok then return false, "read failed" end
    local rows = reader:getAnnotations(path)
    if not rows or not reader:convertRemote(path, remote) then return false, "conversion failed" end
    local writes, reason = plan(rows, remote, changes)
    if not writes then return false, reason end

    for _, write in ipairs(writes) do
        local a = write.row
        if write.op == "delete" then
            ok = api:deleteAnnotation(a.id)
        elseif write.op == "update" then
            ok = api:updateAnnotation(a.id, a.color, a.style, a.note or "")
        else
            ok = api:createAnnotation(book_id, a.cfi, a.chapter, a.text, a.color, a.style, a.note)
        end
        if not ok then return false, write.op .. " failed" end
    end
    if #writes > 0 then
        ok, remote = api:getAnnotations(book_id)
        if not ok then return false, "read-back failed" end
        if not reader:convertRemote(path, remote) then return false, "conversion failed" end
        local remaining = plan(rows, remote, changes)
        if not remaining or #remaining > 0 then return false, "write not confirmed" end
    end
    return reader:applyAnnotations(path, remote, changes)
end

return Reconcile
