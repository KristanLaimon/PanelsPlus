local Channel = { default_branch = "main-nightly", release_tag = "nightly" }

function Channel.validBranch(branch)
    return type(branch) == "string"
        and #branch <= 120
        and branch:match("^[%w_][%w_./%-]*$") ~= nil
        and not branch:find("..", 1, true)
        and not branch:find("//", 1, true)
        and not branch:find("/%.")
        and not branch:find("%.lock/")
        and not branch:match("%.lock$")
        and not branch:match("[./]$")
end

function Channel.validCommit(commit)
    return type(commit) == "string" and #commit == 40 and commit:match("^[0-9a-f]+$") ~= nil
end

function Channel.validBuildName(name)
    return type(name) == "string" and #name <= 80 and name:match("^[%w%.%-]+$") ~= nil
end

function Channel.assetName(commit, with_ocr)
    local name = with_ocr and "panelsplus_with_ocrmodels" or "panels_plus"
    return name .. "-" .. commit .. ".koplugin.zip"
end

function Channel.stableAsset(tag, with_ocr)
    if with_ocr then
        return "panelsplus_with_ocrmodels.koplugin.zip"
    end
    return tag == "v1.2.0" and "panels_plus_v_1_2_0.zip" or "panels_plus.koplugin.zip"
end

function Channel.installed(plugin)
    local file = io.open(plugin .. "/data/development-build", "rb")
    if file then
        local branch, commit, name = file:read("*l", "*l", "*l")
        file:close()
        if Channel.validBranch(branch) and Channel.validCommit(commit) and Channel.validBuildName(name) then
            return branch, commit, name
        end
    end
end

return Channel
