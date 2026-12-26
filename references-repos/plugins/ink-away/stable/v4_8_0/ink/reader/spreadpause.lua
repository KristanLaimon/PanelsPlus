--[[
Two pages set aside beside the book.

A fixed-page book showing two pages side by side (Ink Away's own, see
ink/reader/twopage.lua, or the MuPDF two pages plugin) would show them in half
the screen once something goes beside it: two pages too small to read. While
the book shares the screen it shows one page, and its two pages come back when
it has the screen again. Nothing is saved meanwhile: the book keeps its choice,
also if it closes while it shares the screen (see InkAway:onSaveSettings).
A choice made while it shares the screen is the reader's, and is kept.
]]

local SpreadPause = {}

-- The MuPDF two pages plugin on this reader, when it shows this book.
local function mupdfPlugin(ui)
    local doc = ui and ui.document
    if not (doc and doc._mupdftwopage_installed and doc.configurable) then return nil end
    return ui.mupdftwopage, doc.configurable
end

-- Set aside the two pages `ui` shows (`two`: Ink Away's for this book, or nil).
-- Returns what to give resume(), or nil when it showed one page.
function SpreadPause.pause(ui, two)
    local st = {}
    if two and two.mode and two.mode ~= "off" then
        st.ink = two.mode
        two.mode = "off"
        two._paused = true   -- (cleared by a choice of the reader's, see TwoPage:setMode)
        pcall(two.apply, two, false)
    end
    local plugin, c = mupdfPlugin(ui)
    if c and c.twopage and c.twopage ~= "off" then
        st.mupdf = c.twopage
        c.twopage = "off"
        -- a mode the reader picks meanwhile is theirs (the plugin saves it as picked)
        if plugin and type(plugin.save) == "function" and rawget(plugin, "save") == nil then
            st.plugin = plugin
            local save = plugin.save
            plugin.save = function(p, key, value, ...)
                if key == "kopt_twopage" then st.chosen = true end
                return save(p, key, value, ...)
            end
        end
        if plugin and plugin.relayout then pcall(plugin.relayout, plugin) end
    end
    if next(st) == nil then return nil end
    return st
end

-- The two pages back, after the book has the screen again: each as it was,
-- unless the reader chose otherwise meanwhile.
function SpreadPause.resume(ui, two, st)
    if not st then return end
    if st.ink and two and two._paused then
        two._paused = nil
        two.mode = st.ink
        pcall(two.apply, two, true)
    end
    local plugin, c = mupdfPlugin(ui)
    if st.plugin then rawset(st.plugin, "save", nil) end
    if st.mupdf and c and c.twopage == "off" and not st.chosen then
        c.twopage = st.mupdf
        if plugin and plugin.relayout then pcall(plugin.relayout, plugin) end
    end
end

-- What is saved for the book while they are set aside: the choice it had.
function SpreadPause.save(ui, st)
    if not (st and st.mupdf and ui and ui.doc_settings) or st.chosen then return end
    local _plugin, c = mupdfPlugin(ui)
    if c and c.twopage == "off" then ui.doc_settings:saveSetting("kopt_twopage", st.mupdf) end
end

return SpreadPause
