local UIManager = require("ui/uimanager")
local Automatic = {}

-- Reader and file manager create separate plugin instances. Keep one timer
-- per job and preserve the deadlines when switching between them.
local progress = {}
local library = {}
local owner
local uploading, follow_up

local function cancel(job)
    if job.task then UIManager:unschedule(job.task) end
    job.task = nil
end

local function schedule(job, minutes, callback)
    cancel(job)
    if not minutes then
        job.due = nil
        return
    end
    local now = os.time()
    if not job.due or job.minutes ~= minutes then
        job.due = now + minutes * 60
    end
    job.minutes = minutes
    local delay = math.max(0, job.due - now)
    job.task = function()
        job.due = nil
        job.task = nil
        callback()
    end
    UIManager:scheduleIn(delay, job.task)
end

local function pending(plugin)
    return plugin.settings:getSyncReadingProgress()
        and plugin.settings:getBaseUri() ~= ""
        and #plugin.repository:getBooksPendingSync(false, true) > 0
end

function Automatic.push(plugin)
    if not pending(plugin) then return end
    if uploading or plugin.is_synchronizing then
        follow_up = plugin
        return
    end
    local wifi = plugin.settings:getSyncEnableWifi()
    if not wifi and not plugin:isWifiConnected() then return end

    uploading = true
    plugin.executor:background(function(run)
        run(function(report)
            for _, id in ipairs(plugin.repository:getBooksPendingSync(false, true)) do
                plugin.synchronizer:pushBookProgress(id, report)
            end
        end)
        uploading = false
        Automatic.finish()
        if owner then Automatic.scheduleProgress(owner) end
    end, wifi)
end

function Automatic.finish()
    if follow_up then
        local plugin = follow_up
        follow_up = nil
        Automatic.push(plugin)
    end
end

function Automatic.scheduleProgress(plugin)
    if owner ~= plugin or progress.task or uploading then return end
    if plugin.settings:getSyncPeriodically() and pending(plugin) then
        schedule(progress, plugin.settings:getProgressFrequency(), function()
            Automatic.push(plugin)
            Automatic.scheduleProgress(plugin)
        end)
    else
        progress.due = nil
    end
end

local function scheduleLibrary(plugin)
    if owner ~= plugin then return end
    local minutes = plugin.settings:getLibraryPeriodically() and plugin.settings:getSyncFrequency()
    schedule(library, minutes, function()
        scheduleLibrary(plugin)
        if not uploading and plugin:isReadyToSync() and plugin:isWifiConnected() then
            plugin:onGrimmorySync(false)
        end
    end)
end

function Automatic.configure(plugin)
    owner = plugin
    cancel(progress)
    Automatic.scheduleProgress(plugin)
    scheduleLibrary(plugin)
end

function Automatic.stop(plugin)
    if owner ~= plugin then return end
    owner = nil
    cancel(progress)
    cancel(library)
end

return Automatic
