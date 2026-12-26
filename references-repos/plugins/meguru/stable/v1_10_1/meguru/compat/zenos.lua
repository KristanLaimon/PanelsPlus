-- zen-os adapter: the touch zone its page browser registers on every open.

local ZenOS = {}

-- Listed in Meguru's menu zone overrides so DepGraph keeps Meguru first.
ZenOS.MENU_SWIPE_OVERRIDES = {
    "zen_page_browser_reader",
}

return ZenOS
