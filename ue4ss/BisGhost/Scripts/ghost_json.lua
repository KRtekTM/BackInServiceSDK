local escapes = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }
local null = {}

return function(text)
    local function space(index)
        return text:match("^%s*()", index)
    end

    local function read_string(index)
        local first = index + 1
        local last = text:find('["\\]', first)
        if last and text:sub(last, last) == '"' then
            return text:sub(first, last - 1), last + 1
        end
        local parts = {}
        while last do
            parts[#parts + 1] = text:sub(first, last - 1)
            if text:sub(last, last) == '"' then return table.concat(parts), last + 1 end
            local code = text:sub(last + 1, last + 1)
            first = last + 2
            local value = escapes[code]
            if code == "u" then
                local point = assert(tonumber(text:sub(first, first + 3), 16))
                first = first + 4
                if point >= 0xd800 and point <= 0xdbff and text:sub(first, first + 1) == "\\u" then
                    local low = assert(tonumber(text:sub(first + 2, first + 5), 16))
                    assert(low >= 0xdc00 and low <= 0xdfff, "invalid JSON surrogate")
                    point = 0x10000 + (point - 0xd800) * 1024 + low - 0xdc00
                    first = first + 6
                end
                value = utf8.char(point)
            end
            parts[#parts + 1] = assert(value, "invalid JSON escape")
            last = text:find('["\\]', first)
        end
        error("unterminated JSON string")
    end

    local read
    read = function(index, depth)
        assert(depth <= 32, "JSON nesting limit")
        local ch = text:sub(index, index)
        if ch == '"' then return read_string(index) end
        if ch == '{' or ch == '[' then
            local object = ch == '{'
            local ending = object and '}' or ']'
            local result = {}
            index = space(index + 1)
            if text:sub(index, index) == ending then return result, index + 1 end
            while true do
                local key = #result + 1
                if object then
                    assert(text:sub(index, index) == '"', "invalid JSON key")
                    key, index = read_string(index)
                    index = space(index)
                    assert(text:sub(index, index) == ':', "missing JSON colon")
                    index = space(index + 1)
                end
                local value
                value, index = read(index, depth + 1)
                if value ~= null or not object then result[key] = value end
                index = space(index)
                local separator = text:sub(index, index)
                if separator == ending then return result, index + 1 end
                assert(separator == ',', "invalid JSON separator")
                index = space(index + 1)
            end
        end
        if text:sub(index, index + 3) == "true" then return true, index + 4 end
        if text:sub(index, index + 4) == "false" then return false, index + 5 end
        if text:sub(index, index + 3) == "null" then return null, index + 4 end
        local number, next_index = text:match("^([%d%+%-%.eE]+)()", index)
        return assert(tonumber(number), "invalid JSON value"), next_index
    end

    local value, index = read(space(1), 0)
    assert(space(index) == #text + 1, "trailing JSON data")
    return value
end
