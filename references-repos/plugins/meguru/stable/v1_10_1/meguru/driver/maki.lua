local Base = require("meguru/driver/base")
local Naming = require("meguru/naming")
local PSE = require("meguru/pse")

local Maki = {}

-- Maki's feeds sign no <author>; their <id> carries the urn:maki: prefix.
Maki.idSignatures = { "urn:maki:" }

-- Same /series/{id} as Komga: the chapter stream path is what tells them apart.
Maki.streamSignatures = { { "/opds/", "/chapter/", "/page/{pageNumber}" } }

-- Anchored on the literal segment; cut at / or ? so ?page=1 still matches.
local SERIES_IN_PATH = "/series/([^/?]+)"

local CHAPTER_IN_TEMPLATE = "/chapter/([^/]+)/page/"

-- Captures the proxy prefix and the OPDS token; the REST API lives beside them.
local REST_IN_TEMPLATE = "^(.*)/api/v1/opds/([^/]+)/chapter/([^/]+)/page/"

local function isMakiStream(href)
    return type(href) == "string"
        and href:find("/opds/", 1, true) ~= nil
        and href:find("/chapter/", 1, true) ~= nil
        and href:find("/page/{pageNumber}", 1, true) ~= nil
end

-- Nil stream: freshResumeTarget hands the entry, not its template.
local function entryStream(entry)
    local link = Base.link(entry, PSE.STREAM_REL)
    return link and link.href
end

-- Series id comes from ctx.url, the feed URL: a chapter entry names no series.
-- The stream shape keeps Maki from claiming a Komga feed's /series/{id}.
function Maki.discover(entry, stream, ctx)
    local href = stream
    if type(href) ~= "string" or href == "" then
        href = entryStream(entry)
    end
    if not isMakiStream(href) then
        return nil
    end
    local feed_url = type(ctx) == "table" and ctx.url
    if type(feed_url) ~= "string" or feed_url == "" then
        return nil
    end
    local remote_id = feed_url:match(SERIES_IN_PATH)
    if not remote_id then
        return nil
    end
    return {
        series_remote_id = remote_id,
        discovered_from = "series",
    }
end

-- Trailing slashes stripped so joining a path never doubles them.
function Maki.catalogURL(base_url, series_remote_id, _ctx)
    if type(base_url) ~= "string" or base_url == "" then
        return nil
    end
    local base = base_url:gsub("/+$", "")
    return string.format("%s/series/%s", base, series_remote_id)
end

-- last_read is absent until a chapter has progress; Maki counts pages from one.
-- Key is cut from the template, not entry.id, so key and stream cannot drift.
function Maki.parseCatalogPage(feed, base_url, _ctx)
    local items = {}
    for _, entry in ipairs(feed and feed.entry or {}) do
        local template, count, last_read = PSE.streamFromEntry(entry, base_url)
        local item_key = template and template:match(CHAPTER_IN_TEMPLATE)
        if item_key then
            items[#items + 1] = Base.item({
                item_key        = item_key,
                item_key_source = "chapterId",
                title           = entry.title,
                template        = template,
                page_count      = count,
                last_read       = last_read,
                cover_url       = Base.coverFromEntry(entry, base_url),
            })
        end
    end
    return items
end

-- Series artwork sits under the OPDS root, not beside the series feed.
function Maki.seriesCover(_feed, _entry, base_url)
    if type(base_url) ~= "string" or base_url == "" then
        return nil
    end
    local prefix, remote_id = base_url:match("^(.*)/series/([^/?]+)")
    if not prefix or not remote_id then
        return nil
    end
    return string.format("%s/cover/%s", prefix, remote_id)
end

-- Trust the feed <title> only for a series feed; a shelf names the shelf.
function Maki.seriesName(feed, entry, ctx)
    local feed_url = type(ctx) == "table" and ctx.url
    if type(feed_url) == "string" and feed_url:match(SERIES_IN_PATH) then
        local from_feed = feed and feed.title
        if type(from_feed) == "string" and from_feed ~= "" then
            return from_feed
        end
    end
    local derived = Naming.deriveSeries(entry and entry.title or "")
    if derived and derived ~= "" then
        return derived
    end
    return nil
end

-- One request per open: a shelf names no series, a series feed never asks.
-- The Komga-compatible API answers only when the user turned it on; else 401.
-- The OPDS token is the Basic password, named by the stream template.
function Maki.resolveSeries(entry, stream, ctx, fetch_json)
    local template = type(stream) == "string" and stream or nil
    if not template or not isMakiStream(template)
        or type(fetch_json) ~= "function" then
        return nil
    end
    local prefix, token, chapter_id = template:match(REST_IN_TEMPLATE)
    if not prefix or not token or not chapter_id then
        return nil
    end
    local url = string.format("%s/komga/api/v1/books/%s", prefix, chapter_id)
    local book = fetch_json(url, { username = "maki", password = token })
    local series_id = type(book) == "table" and book.seriesId or nil
    if type(series_id) ~= "string" or series_id == "" then
        return nil
    end
    local name = type(book.seriesTitle) == "string" and book.seriesTitle or ""
    if name == "" then
        name = nil
    end
    local title = type(book.name) == "string" and book.name or ""
    if title == "" then
        title = nil
    end
    return {
        series_remote_id = series_id,
        series_name      = name,
        title            = title,
        discovered_from  = "aggregate",
    }
end

-- resolveStream default: the stream arrives with the entry, nothing to fetch.
-- orderFromTitles unset: Maki sorts chapters by number; feed order wins.
-- unreadFilter unset: no unread feed; pse:lastRead is per-chapter.
-- No progressRequest: fetching a page is what Maki records progress from.
Base.register("maki", Maki)

return Maki
