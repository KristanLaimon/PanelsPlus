-- SPDX-License-Identifier: MIT
-- ZIP reader for KOReader versions that ship zlib but lack ffi/archiver.
local ffi = require("ffi")
local bit = require("bit")
require("ffi/zlib_h")

ffi.cdef([[
typedef struct {
    const unsigned char *next_in;
    unsigned int avail_in;
    unsigned long total_in;
    unsigned char *next_out;
    unsigned int avail_out;
    unsigned long total_out;
    char *msg;
    void *state;
    void *(*zalloc)(void *, unsigned int, unsigned int);
    void (*zfree)(void *, void *);
    void *opaque;
    int data_type;
    unsigned long adler;
    unsigned long reserved;
} panelsplus_zip_stream;
const char *zlibVersion(void);
int inflateInit2_(panelsplus_zip_stream *, int, const char *, int);
int inflate(panelsplus_zip_stream *, int);
int inflateEnd(panelsplus_zip_stream *);
]])

local zlib = ffi.loadlib("z", 1)
local Reader = {}
Reader.__index = Reader

local function le(data, offset, length)
    local value = 0
    for i = offset + length - 1, offset, -1 do
        value = value * 256 + data:byte(i)
    end
    return value
end

local function readAt(file, offset, size)
    assert(file:seek("set", offset))
    local data = file:read(size)
    assert(data and #data == size, "Truncated ZIP")
    return data
end

function Reader:new()
    return setmetatable({}, self)
end

function Reader:open(path)
    self.file = assert(io.open(path, "rb"))
    local size = assert(self.file:seek("end"))
    local start = math.max(0, size - 65557)
    local tail = readAt(self.file, start, size - start)
    for i = #tail - 21, 1, -1 do
        if tail:sub(i, i + 3) == "PK\5\6" and i + 21 + le(tail, i + 20, 2) == #tail then
            self.remaining = le(tail, i + 10, 2)
            self.offset = le(tail, i + 16, 4)
            self.directory_start = self.offset
            self.directory_end = self.offset + le(tail, i + 12, 4)
            assert(
                le(tail, i + 4, 4) == 0 and le(tail, i + 8, 2) == self.remaining and self.directory_end == start + i - 1,
                "Unsupported ZIP directory"
            )
            return true
        end
    end
    error("Missing ZIP directory")
end

function Reader:iterate()
    return function()
        if self.remaining == 0 then
            assert(self.offset == self.directory_end, "Wrong ZIP directory size")
            return
        end
        assert(self.offset + 46 <= self.directory_end, "Truncated ZIP directory")
        local header = readAt(self.file, self.offset, 46)
        assert(header:sub(1, 4) == "PK\1\2" and le(header, 35, 2) == 0, "Invalid ZIP entry")
        local name_size = le(header, 29, 2)
        local name_offset = self.offset + 46
        self.offset = name_offset + name_size + le(header, 31, 2) + le(header, 33, 2)
        assert(name_size > 0 and self.offset <= self.directory_end, "Invalid ZIP entry length")
        self.remaining = self.remaining - 1

        local path = readAt(self.file, name_offset, name_size)
        local attributes = le(header, 39, 4)
        local kind = header:byte(6) == 3 and bit.band(bit.rshift(attributes, 16), 0xF000) or 0
        local directory = kind == 0x4000 or bit.band(attributes, 0x10) ~= 0 or path:sub(-1) == "/"
        local mode = "other"
        if kind == 0 or kind == 0x4000 or kind == 0x8000 then
            mode = directory and "directory" or "file"
        end
        self.entry = {
            path = path,
            mode = mode,
            size = le(header, 25, 4),
            compressed_size = le(header, 21, 4),
            checksum = le(header, 17, 4),
            method = le(header, 11, 2),
            flags = le(header, 9, 2),
            offset = le(header, 43, 4),
        }
        return self.entry
    end
end

function Reader:extractToMemory(path)
    local entry = self.entry
    assert(entry.path == path and entry.mode == "file", "Invalid ZIP extraction")
    assert(bit.band(entry.flags, 0x2041) == 0, "Encrypted ZIP entry")
    assert(entry.offset + 30 <= self.directory_start, "Invalid ZIP data offset")
    local header = readAt(self.file, entry.offset, 30)
    assert(
        header:sub(1, 4) == "PK\3\4" and le(header, 7, 2) == entry.flags and le(header, 9, 2) == entry.method,
        "Invalid ZIP local header"
    )
    local name_size = le(header, 27, 2)
    local name_offset = entry.offset + 30
    local offset = name_offset + name_size + le(header, 29, 2)
    assert(offset + entry.compressed_size <= self.directory_start, "Truncated ZIP data")
    assert(readAt(self.file, name_offset, name_size) == path, "Mismatched ZIP entry name")
    local content = readAt(self.file, offset, entry.compressed_size)
    if entry.method == 8 then
        local stream = ffi.new("panelsplus_zip_stream[1]")
        local output = ffi.new("uint8_t[?]", entry.size + 1)
        stream[0].next_in, stream[0].avail_in = content, #content
        stream[0].next_out, stream[0].avail_out = output, entry.size + 1
        assert(
            zlib.inflateInit2_(stream, -15, zlib.zlibVersion(), ffi.sizeof(stream)) == 0,
            "Could not initialize zlib"
        )
        local result = zlib.inflate(stream, 4) -- Z_FINISH
        zlib.inflateEnd(stream)
        assert(
            result == 1 and stream[0].total_out == entry.size and stream[0].total_in == #content,
            "Invalid ZIP deflate data"
        )
        content = ffi.string(output, entry.size)
    else
        assert(entry.method == 0, "Unsupported ZIP compression")
    end
    assert(
        #content == entry.size and tonumber(zlib.crc32(0, content, #content)) == entry.checksum,
        "Invalid ZIP checksum"
    )
    return content
end

function Reader:close()
    if self.file then
        self.file:close()
        self.file = nil
    end
end

return { Reader = Reader }
