package.path = "grimmory.koplugin/?.lua;" .. package.path
local noop = function() end
local stub_logger = setmetatable({}, {__index = function() return noop end})
local loaded, data, output, remote, calls, failed, sync, enabled, doc, api
local path = "example.epub"

local function sidecar()
    return {
        readSetting = function(_, k) return data[k] end,
        saveSetting = function(_, k, v) data[k] = v end,
        delSetting = function(_, k) data[k] = nil end,
        flush = function() return "sidecar" end,
    }
end

local function load_modules()
    package.loaded["grimmory/logger"] = {new = function() return stub_logger end}
    package.loaded["document/documentregistry"] = {
        hasProvider = function() return true end,
        openDocument = function()
            return {close = noop, loadDocument = function() return loaded end}
        end,
    }
    package.loaded["grimmory/cfi_resolver"] = {new = function() return {
        xpointerRangeToCFI = function(_, a) return a end,
        cfiRangeToXPointers = function(_, cfi)
            if cfi == "bad" then error("unsupported range") end
            return cfi, "end"
        end,
    } end}
    package.loaded.docsettings = {open = sidecar, hasSidecarFile = function() return true end}
    package.loaded.cache = {new = noop}
    package.loaded.readcollection = {}
    package.loaded["ffi/MD5"] = {}
    package.loaded.util = {fileExists = function() return true end, partialMD5 = function() return "hash" end}
    for _, name in ipairs({"grimmory/doc_metadata", "grimmory/reading/annotations", "grimmory/synchronize"}) do
        package.loaded[name] = nil
    end
    doc = require("grimmory/doc_metadata"):new()
    sync = require("grimmory/synchronize"):new{
        api = api, doc_metadata = doc, reading_annotations = require("grimmory/reading/annotations"):new(doc),
        settings = {getSyncAnnotations = function() return enabled end},
        repository = {
            upsertBook = function() return true, 1, 10 end,
            linkedBooks = function() return {{path = path, id = 10, hash = "hash"}} end,
        },
        checkForHealthyServer = function() return true end,
        pushBookMetadata = noop, pullBookProgress = noop,
    }
end

local function run()
    output = {}
    sync:synchronizeBook(path, false, function(event)
        if event.state == "annotation-error" then output[#output + 1] = event.message end
    end)
end

local function edit(note)
    local row = data.annotations[1]
    row.note = note
    doc:markAnnotationChange(path, row, false)
end

describe("Annotation reconciliation", function()
    before_each(function()
        data, calls, failed, loaded, enabled = {annotations = {}}, {}, nil, true, true
        remote = {{id = 1, cfi = "start", text = "quote", note = "old", color = "#FFC107", style = "highlight"}}
        api = {
            getAnnotations = function()
                calls[#calls + 1] = "GET"
                if failed == "GET" then return false end
                return true, remote
            end,
            updateAnnotation = function(_, id, color, style, note)
                calls[#calls + 1] = "PUT"
                assert.equal(1, id)
                if failed == "PUT" then return false end
                remote[1].note, remote[1].style, remote[1].color = note, style, color
                if failed == "readback" then failed = "GET" end
                return true
            end,
            deleteAnnotation = function(_, id)
                calls[#calls + 1] = "DELETE"
                assert.equal(1, id)
                if failed == "DELETE" then return false end
                remote = {}
                return true
            end,
            createAnnotation = function(_, _, cfi, _, text, color, style, note)
                calls[#calls + 1] = "POST"
                if failed == "POST" then return false end
                table.insert(remote, {id = 2, cfi = cfi, text = text, color = color, style = style, note = note})
                return failed ~= "lost response"
            end,
        }
        load_modules()
        run()
        assert.same({}, output)
        calls = {}
    end)

    it("updates in place including note removal and preserves the remote ID", function()
        edit(nil)
        data.annotations[1].color = "green"
        data.annotations[1].drawer = "underscore"
        run()
        assert.same({"GET", "PUT", "GET"}, calls)
        assert.equal("", remote[1].note)
        assert.equal("underline", remote[1].style)
        assert.equal("#4ADE80", remote[1].color)
        assert.equal(1, data.annotations[1].grimmory_id)
        assert.is_nil(data.annotations[1].note)
        assert.is_false(doc:hasPendingAnnotations(path))
    end)

    it("keeps custom server colors during a note edit", function()
        remote[1].color = "#BBCCDD"
        run()
        edit("changed")
        run()
        assert.same({}, output)
        assert.equal("#BBCCDD", remote[1].color)
        assert.equal("changed", remote[1].note)
    end)

    it("keeps a changed selection even without an edit event", function()
        data.annotations[1].pos0 = "moved"
        run()
        assert.equal(1, #output)
        assert.equal("moved", data.annotations[1].pos0)
        assert.same({"GET"}, calls)
    end)

    for _, failure in ipairs({"GET", "PUT", "readback"}) do
        it("keeps edits on " .. failure .. " failure and retries on bulk sync after restart", function()
            edit("new")
            failed = failure
            run()
            assert.equal(1, #output)
            assert.equal("new", data.annotations[1].note)
            assert.is_true(doc:hasPendingAnnotations(path))
            failed = nil
            load_modules()
            sync:syncPendingAnnotations(noop)
            assert.equal("new", remote[1].note)
            assert.is_false(doc:hasPendingAnnotations(path))
        end)
    end

    it("retries only explicit deletes and never resurrects the removed note", function()
        doc:markAnnotationChange(path, table.remove(data.annotations), true)
        failed = "DELETE"
        run()
        assert.same({}, data.annotations)
        assert.is_true(doc:hasPendingAnnotations(path))
        failed = nil
        run()
        assert.same({}, remote)
        assert.is_false(doc:hasPendingAnnotations(path))
    end)

    it("never infers a deletion from an old pending ID", function()
        data.annotations = {}
        data.modified_grimmory_annotations = {1}
        run()
        assert.same({"GET"}, calls)
        assert.equal(1, #output)
        assert.equal(1, #remote)
    end)

    it("retries a failed creation and handles a lost POST response without duplicates", function()
        local a = {pos0 = "other", pos1 = "end", note = "added", text = "second"}
        table.insert(data.annotations, a)
        doc:markAnnotationChange(path, a, false)
        failed = "POST"
        run()
        assert.equal(2, #data.annotations)
        failed = "lost response"
        run()
        assert.is_true(doc:hasPendingAnnotations(path))
        failed, calls = nil, {}
        run()
        assert.same({"GET"}, calls)
        assert.equal(2, #data.annotations)
        assert.equal(2, #remote)
        assert.is_false(doc:hasPendingAnnotations(path))
    end)

    it("leaves both copies intact on conversion or loading errors", function()
        edit("edited")
        loaded = false
        run()
        loaded = true
        remote[1].cfi = "bad"
        run()
        assert.same({"GET", "GET"}, calls)
        assert.equal("edited", data.annotations[1].note)
        assert.equal("old", remote[1].note)
        assert.equal(1, #output)
    end)

    it("reports independent edits, and remote deletes of pending edits", function()
        edit("device")
        remote[1].note = "phone"
        run()
        assert.equal("concurrent edits", output[1])
        assert.equal("phone", remote[1].note)
        remote = {}
        run()
        assert.equal("removed on server", output[1])
        assert.equal("device", data.annotations[1].note)
        assert.same({"GET", "GET"}, calls)
    end)

    it("preserves updates made while a background sync is in flight", function()
        edit("first")
        api.updateAnnotation = function()
            remote[1].note = "first"
            edit("later")
            return true
        end
        run()
        assert.equal("later", data.annotations[1].note)
        assert.is_true(doc:hasPendingAnnotations(path))
    end)

    it("accepts server-only changes and deletions while retaining bookmarks", function()
        table.insert(data.annotations, {page = "bookmark"})
        remote[1].note = "changed"
        run()
        assert.equal("changed", data.annotations[2].note)
        remote = {}
        run()
        assert.same({{page = "bookmark"}}, data.annotations)
    end)

    it("skips both sync modes while disabled", function()
        edit("disabled")
        enabled = false
        run()
        sync:syncPendingAnnotations(noop)
        assert.same({}, calls)
        assert.is_true(doc:hasPendingAnnotations(path))
    end)
end)
