local Releases = require("grimmory/ota/releases")
local https = require("ssl.https")
local json = require("json")
local ltn12 = require("ltn12")

local PluginMetadata = require("grimmory/plugin_metadata")


---@class GithubAPI
---@field base_uri string
local GithubAPI = {
    base_uri = "https://api.github.com",
}

function GithubAPI:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

function GithubAPI:getUserAgent()
    return "grimmory.koplugin/" .. PluginMetadata.getVersion() .. " (" .. PluginMetadata.getRepository() .. ")"
end

function GithubAPI:request(method, uri, _, sink)
    -- LuaSec does not follow GitHub's asset redirects. Never write the redirect body to the ZIP.
    for _attempt = 1, 4 do
        if not uri:match("^https://") then return false, 0, "Expected an HTTPS URL" end
        local chunks = {}
        local _, code, headers = https.request({
            url = uri,
            method = method,
            redirect = false,
            headers = {
                ["User-Agent"] = self:getUserAgent(),
                Accept = sink and "application/octet-stream" or "application/vnd.github+json",
            },
            sink = ltn12.sink.table(chunks),
        })
        if code == 200 then
            local body = table.concat(chunks)
            if sink then
                sink(body)
                sink(nil)
                return true, code
            end
            local ok, response = pcall(json.decode, body)
            if ok and type(response) == "table" then return true, code, response end
            return false, code, "Invalid GitHub response"
        end
        if not (headers and headers.location and (code == 301 or code == 302 or code == 307 or code == 308)) then
            return false, code, "GitHub request failed: " .. tostring(code)
        end
        uri = headers.location
    end
    return false, 0, "Too many redirects"
end

function GithubAPI:getLatestReleaseVersion(repository)
    local ok, _, list = self:request("GET", self.base_uri .. "/repos/" .. repository .. "/releases?per_page=100")
    if not ok then return false end
    local version = Releases.latest(list, PluginMetadata.getVersion())
    return version ~= nil, version
end

---@param repository string
---@param version string
---@return boolean ok
---@return any releaase
function GithubAPI:getRelease(repository, version)
    local ok, _, response = self:request(
        "GET",
        self.base_uri .. "/repos/" .. repository .. "/releases/tags/" .. version
    )

    if not ok or not response or type(response) == "string" then
        return false, nil
    end

    return true, response
end

---@param repository string
---@return boolean ok
---@return string | nil body
function GithubAPI:getReleaseDescription(repository, version)
    local ok, release = self:getRelease(repository, version)

    if not ok or not release then
        return false, nil
    end

    return release.body
end

---@param repository string
---@param version string
---@param name_filter string | nil
---@return boolean ok Success of the request
---@return any | nil asset The asset or nothing
function GithubAPI:getReleaseAsset(repository, version, name_filter)
    local ok, release = self:getRelease(repository, version)

    if not ok or not release then
        return false, nil
    end

    for _, asset in ipairs(release.assets) do
        if asset ~= nil then
            if name_filter == nil then
                return true, asset
            elseif type(asset.name) == "string" and asset.name:match(name_filter) then
                return true, asset
            end
        end
    end

    return false, nil
end

---@return boolean ok success
---@return string filename the filename on success or a message on failure
---@return table asset the asset definition
function GithubAPI:downloadReleaseArchive(repository, version, name_filter, download_path, progress_callback)
    local release_ok, asset = self:getReleaseAsset(repository, version, name_filter)

    if not release_ok then
        return false, tostring(asset), {}
    end

    local download_file, file_error = io.open(download_path, "wb")
    if not download_file then
        return false, file_error or "Unknown error opening file", asset
    end

    local bytes_total = asset.size
    local bytes_downloaded = 0

    local function sink(chunk, _)
        if not chunk then
            download_file:close()
            return 1
        end

        download_file:write(chunk)
        bytes_downloaded = bytes_downloaded + #chunk

        if progress_callback and asset.size > 0 then
            progress_callback(bytes_downloaded, bytes_total)
        end

        return 1
    end

    local download_ok, code, message = self:request("GET", asset.browser_download_url, nil, sink)

    if not download_ok then
        download_file:close()
        os.remove(download_path)

        if not message then
            message = "HTTP Error: " .. tostring(code)
        end

        return false, message, asset
    end

    return true, download_path, asset
end

return GithubAPI