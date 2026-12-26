--[[
Live on a computer: which parts of the page changed, and those parts packed
for the computer's page (see ink/view/live.lua and ink/live/page.lua).

The page (the view's canvas_bb, the page itself at 1:1, whatever its size) is
cut into SIZE x SIZE squares. Each square keeps a CRC-32 of its pixels as the
computer last saw them, so finding what changed reads the page once, in C (zlib's
crc32), and keeps no copy of it: a page six screens big costs a few kilobytes
here. Only the squares whose CRC changed are sent.

A message is one or more blocks, little-endian:
  "IALB"  u32 fid  u32 seq  u32 W  u32 H  u8 bpp  u8 flags  u16 0  u32 t_ms
  u32 ntiles  u32 zlen  u32 rawlen
  ntiles x (u32 x, u32 y, u32 w, u32 h)
  zlen bytes: zlib of the squares' pixels one after another, row by row
     (bpp 1: grey, 0 black; bpp 4: R G B A)
flags: 1, the whole page (the computer starts again from it).
  "IALI"  u32 seq  u32 len  then len bytes of JSON (the document's name and page).
fid changes when the page's size or kind changes (another page size, #124),
seq counts every block sent for the same fid.
]]

local ffi = require("ffi")
local bit = require("bit")

local Tiles = {}
Tiles.SIZE = 64
Tiles.BLOCK_RAW = 1024 * 1024   -- pixels packed into one block, at most (a whole page is split)

local libz
local function z()
    if libz == nil then
        libz = false
        if not pcall(require, "ffi/zlib_h") then return nil end
        -- (ffi.loadlib is KOReader 2024.11 on; before it, the library by its path)
        local tries = {}
        if ffi.loadlib then tries[#tries + 1] = function() return ffi.loadlib("z", 1) end end
        for _i, name in ipairs({ "libs/libz.so.1", "libs/libz.1.dylib", "libz.so.1", "z" }) do
            tries[#tries + 1] = function() return ffi.load(name) end
        end
        for _i, try in ipairs(tries) do
            local ok, l = pcall(try)
            if ok and l and pcall(function() return l.crc32 end) then libz = l; break end
        end
    end
    return libz or nil
end
function Tiles.available() return z() ~= nil end

local BB_TYPE_BB8, BB_TYPE_BBRGB32 = 1, 5

-- How the computer gets `bb`'s pixels: 1 (grey) or 4 (RGBA), and whether they
-- can be copied as they are (else read a pixel at a time).
local function format(bb)
    local t = bb:getType()
    local plain = (not bb.getRotation or bb:getRotation() == 0) and (not bb.getInverse or bb:getInverse() == 0)
    if t == BB_TYPE_BB8 then return 1, plain end
    if t == BB_TYPE_BBRGB32 then return 4, plain end
    return 4, false
end
Tiles.format = format

-- A tracker for pages of `bb`'s size and kind.
function Tiles.new(bb)
    local self = setmetatable({}, { __index = Tiles })
    self:resize(bb)
    return self
end

-- Start again for `bb` (another size or kind): every square unknown.
function Tiles:resize(bb)
    self.w, self.h = bb:getWidth(), bb:getHeight()
    self.bpp = format(bb)
    self.cols = math.ceil(self.w / Tiles.SIZE)
    self.rows = math.ceil(self.h / Tiles.SIZE)
    self.crc = {}
end

-- Is `bb` still the size and kind this tracker is for?
function Tiles:fits(bb)
    return bb:getWidth() == self.w and bb:getHeight() == self.h and format(bb) == self.bpp
end

local function rowPtr(bb, y)
    return ffi.cast("uint8_t*", bb.data) + y * bb.stride
end

-- The CRC of square (c, r) of `bb`.
local function squareCRC(bb, c, r, bpp, plain, lz)
    local S = Tiles.SIZE
    local x0, y0 = c * S, r * S
    local w = math.min(S, bb:getWidth() - x0)
    local h = math.min(S, bb:getHeight() - y0)
    local crc = 0
    if plain then
        local len = w * bpp
        for y = y0, y0 + h - 1 do
            crc = lz.crc32(crc, rowPtr(bb, y) + x0 * bpp, len)
        end
    else
        local buf = ffi.new("uint8_t[?]", w * 4)
        for y = y0, y0 + h - 1 do
            for x = 0, w - 1 do
                local p = bb:getPixel(x0 + x, y):getColorRGB32()
                buf[x * 4], buf[x * 4 + 1], buf[x * 4 + 2], buf[x * 4 + 3] = p.r, p.g, p.b, 255
            end
            crc = lz.crc32(crc, buf, w * 4)
        end
    end
    return tonumber(crc)
end

-- The squares of `bb` in the page rect (x0, y0)-(x1, y1) (all of it when nil)
-- whose pixels changed since they were last scanned, as a list of square
-- indices (r * cols + c). Their new CRCs are kept.
function Tiles:scan(bb, x0, y0, x1, y1)
    local lz = z()
    if not lz then return {} end
    local S = Tiles.SIZE
    local _bpp, plain = format(bb)
    local c0 = math.max(0, math.floor((x0 or 0) / S))
    local r0 = math.max(0, math.floor((y0 or 0) / S))
    local c1 = math.min(self.cols - 1, math.floor(((x1 or self.w) - 1) / S))
    local r1 = math.min(self.rows - 1, math.floor(((y1 or self.h) - 1) / S))
    local changed = {}
    for r = r0, r1 do
        for c = c0, c1 do
            local i = r * self.cols + c
            local crc = squareCRC(bb, c, r, self.bpp, plain, lz)
            if self.crc[i] ~= crc then
                self.crc[i] = crc
                changed[#changed + 1] = i
            end
        end
    end
    return changed
end

-- Every square, its CRC kept (the page the computer starts from).
function Tiles:all(bb)
    self:scan(bb)
    local list = {}
    for i = 0, self.cols * self.rows - 1 do list[#list + 1] = i end
    return list
end

local function u32(n)
    n = math.floor(n) % 4294967296
    return string.char(bit.band(n, 255), bit.band(bit.rshift(n, 8), 255),
        bit.band(bit.rshift(n, 16), 255), bit.band(bit.rshift(n, 24), 255))
end
Tiles.u32 = u32

-- Copy square `i` of `bb` into `dst` (at byte `at`); returns the bytes copied.
local function copySquare(self, bb, i, dst, at, plain)
    local S = Tiles.SIZE
    local c, r = i % self.cols, math.floor(i / self.cols)
    local x0, y0 = c * S, r * S
    local w, h = math.min(S, self.w - x0), math.min(S, self.h - y0)
    local bpp = self.bpp
    local len = w * bpp
    if plain then
        for y = 0, h - 1 do
            ffi.copy(dst + at + y * len, rowPtr(bb, y0 + y) + x0 * bpp, len)
        end
    else
        for y = 0, h - 1 do
            local o = at + y * len
            for x = 0, w - 1 do
                local p = bb:getPixel(x0 + x, y0 + y):getColorRGB32()
                if bpp == 1 then
                    dst[o + x] = p.r
                else
                    dst[o + x * 4], dst[o + x * 4 + 1], dst[o + x * 4 + 2], dst[o + x * 4 + 3] = p.r, p.g, p.b, 255
                end
            end
        end
    end
    return w * h * bpp, x0, y0, w, h
end

-- Pack squares `list` of `bb` as blocks (see the top). `o`: fid, seq, t_ms,
-- full. Returns the message (a string), or nil when zlib is missing.
function Tiles:encode(bb, list, o)
    local lz = z()
    if not lz then return nil end
    if #list == 0 then return "" end
    local S = Tiles.SIZE
    local _bpp, plain = format(bb)
    local out = {}
    local per = math.max(1, math.floor(Tiles.BLOCK_RAW / (S * S * self.bpp)))
    local i = 1
    repeat
        local n = math.min(per, #list - i + 1)
        local raw = ffi.new("uint8_t[?]", math.max(1, n * S * S * self.bpp))
        local at, rects = 0, {}
        for k = i, i + n - 1 do
            local len, x, y, w, h = copySquare(self, bb, list[k], raw, at, plain)
            at = at + len
            rects[#rects + 1] = u32(x) .. u32(y) .. u32(w) .. u32(h)
        end
        local bound = lz.compressBound(at)
        local zbuf = ffi.new("uint8_t[?]", bound)
        local zlen = ffi.new("unsigned long[1]", bound)
        assert(lz.compress2(zbuf, zlen, raw, at, 1) == 0, "zlib")
        local zl = tonumber(zlen[0])
        out[#out + 1] = "IALB" .. u32(o.fid) .. u32(o.seq) .. u32(self.w) .. u32(self.h)
            .. string.char(self.bpp, (o.full and i == 1) and 1 or 0, 0, 0) .. u32(o.t_ms or 0)
            .. u32(n) .. u32(zl) .. u32(at) .. table.concat(rects) .. ffi.string(zbuf, zl)
        i = i + n
    until i > #list
    return table.concat(out)
end

-- An info block for seq `seq`: `json`, already encoded.
function Tiles.info(json, seq)
    return "IALI" .. u32(seq or 0) .. u32(#json) .. json
end

return Tiles
