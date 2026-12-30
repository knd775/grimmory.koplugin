local Releases = {}

local function parse(tag)
    local core = tostring(tag):match("^[^+]+") or ""
    local major, minor, patch, suffix = core:match("^v?(%d+)%.(%d+)%.(%d+)(.*)$")
    if not major or (suffix ~= "" and not suffix:match("^%-[%w%.%-]+$")) then return end
    local parts = {tonumber(major), tonumber(minor), tonumber(patch)}
    for part in suffix:sub(2):gmatch("[^.]+") do
        parts[#parts + 1] = tonumber(part) or part
    end
    return parts
end

function Releases.newer(candidate, installed)
    local a, b = parse(candidate), parse(installed)
    if not a or not b then return false end
    for i = 1, math.max(#a, #b) do
        if a[i] ~= b[i] then
            -- A final release outranks all prereleases at the same version.
            if i == 4 and (#a == 3 or #b == 3) then return #a == 3 end
            if not a[i] or not b[i] then return #a > #b end
            if type(a[i]) ~= type(b[i]) then return type(a[i]) == "string" end
            return a[i] > b[i]
        end
    end
    return false
end

function Releases.latest(list, installed)
    local current = parse(installed)
    if not current then return end
    local best
    for _, release in ipairs(list) do
        local version = parse(release.tag_name)
        if version and not release.draft and (#current > 3 or (#version == 3 and not release.prerelease)) then
            for _, asset in ipairs(release.assets or {}) do
                if asset.name == "grimmory.koplugin.zip" and asset.state == "uploaded"
                    and (not best or Releases.newer(release.tag_name, best)) then
                    best = release.tag_name
                end
            end
        end
    end
    return best
end

return Releases
