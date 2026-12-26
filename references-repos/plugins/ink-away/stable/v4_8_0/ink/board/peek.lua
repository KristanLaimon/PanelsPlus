--[[
A pinned passage tapped in the book while its board is closed: a look at the board
around its card, in a small sheet over the page, with what was written there and
what it is tied to. From there along the strings, to another passage's page, or to
the board itself.
]]

local Device = require("device")
local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local ImageWidget = require("ui/widget/imagewidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("ink/l10n")
local BoardView = require("ink/board/view")
local Cards = require("ink/board/cards")
local Scene = require("ink/board/scene")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local FIELD = "_peek_sheet"
local ROWS = 4   -- the strings listed (a card with more: on the board)

local function S(px) return Screen:scaleBySize(px) end

local Peek = {}

-- A stand-in for the view that owns the sheet (as ink/launcher.lua has one).
local function newHost(book, model, info)
    local host = setmetatable({ screen_w = Screen:getWidth(), screen_h = Screen:getHeight(), closing = false,
        book = book, model = model, board_book = info, over_book = true }, { __index = BoardView })
    host.leaveDocument = function() end
    require("ink/accent").apply(host:getSetting("inkaway_accent"), host:colorScreen())
    return host
end

-- A picture of the board around `it`, w x h px.
function Peek.picture(host, it, w, h)
    local m = host.model
    local scene = Scene.new{ model = m, type = Screen.bb:getType(), look = host:boardLook(), budget = 0 }
    local pad = 20 * m.u
    local zu = Cards.unit() / m.u
    local z = min(zu, w / (it.w + 2 * pad), h / (it.h + 2 * pad))
    -- (a tall passage: from its top, at a size that can be read)
    z = max(z, zu * 0.55)
    local ox = floor((it.x + it.w / 2) * z - w / 2)
    local oy = it.h * z > h - 2 * pad * z and floor((it.y - pad) * z) or floor((it.y + it.h / 2) * z - h / 2)
    scene:at(z, ox, oy)
    local bb = Blitbuffer.new(w, h, Screen.bb:getType())
    scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
    scene:free()
    return bb
end

-- Show card `id` of `model`, the board of `book` (info: the file's book).
function Peek.open(book, model, id, info)
    local host = newHost(book, model, info)
    host:ensureUserIcons()
    local at = id
    local content_w = floor(host:sheetWidth())
    local function close() host:closeSheet(FIELD) end
    host:showSheet(FIELD, function()
        local it = model:get(at)
        local g = VerticalGroup:new{ align = "left", host:sheetTitle(_("On the board"), content_w, _("Close"), close) }
        local function add(w, space) table.insert(g, VerticalSpan:new{ width = S(space or 8) }); table.insert(g, w) end
        local b = S(1)
        local pw = content_w - 2 * b
        local ph = floor(min(pw * 0.62, Screen:getHeight() * 0.34))
        add(FrameContainer:new{ padding = 0, margin = 0, bordersize = b, color = Blitbuffer.COLOR_DARK_GRAY,
            ImageWidget:new{ image = Peek.picture(host, it, pw, ph), width = pw, height = ph,
                image_disposable = true, original_in_nightmode = false } }, 10)
        local near = model:neighbours(at)
        for i = 1, min(#near, ROWS) do
            local n = near[i]
            local word = n.string.t and n.string.t ~= "" and n.string.t or nil
            local notes = { word or (n.card.src and n.card.src.label) or nil }
            add(host:listRow("string", host:cardName(n.card), notes, content_w, function()
                at = n.card.id
                host:rebuildSheet(FIELD)
            end))
        end
        if at ~= id and it.src and host:ofThisBook(it.src) then
            add(host:actionButton(host:passageLabel(it), content_w, function()
                close()
                book:goToPassage(it.src)
            end, true, nil, "open"), 12)
        end
        add(host:actionButton(_("Open the board"), content_w, function()
            close()
            UIManager:nextTick(function()
                local view = book:openBoard(true)
                local card = view and view.model:get(at)
                if card then view:showItem(card, true) end
            end)
        end, at == id or not it.src, nil, "board"), at ~= id and 8 or 12)
        return g
    end)
    return host
end

return Peek
