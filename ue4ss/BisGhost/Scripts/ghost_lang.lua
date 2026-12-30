-- The texts for the player in the language of the game, see src/bis_telemetry/i18n.py.
-- What is missing in it is shown in English and then in Czech.
local ue = require("ghost_unreal")
local lang = {}

local TEXTS = {}
for _, code in ipairs({"cs", "en", "de", "ru", "uk"}) do TEXTS[code] = require("ghost_text_" .. code) end
local SOURCE, SPARE = "cs", "en"
local ASK_MS = 1000                  -- the language can be changed in the menu at any time
local current, next_ask = SOURCE, nil
local known = false                 -- whether the game has told its language

local function ask()
    local library = ue.object("/Script/Engine.Default__KismetInternationalizationLibrary")
    local said = library and ue.result(library, "GetCurrentLanguage")
    pcall(function() said = said:ToString() end)
    if type(said) ~= "string" then return nil end
    local code = said:lower():match("^%a+")
    return code and (TEXTS[code] and code or SPARE) or nil
end

function lang.tick(now)
    if next_ask and now < next_ask and next_ask - now <= ASK_MS then return end
    next_ask = now + ASK_MS
    local said = ask()
    current, known = said or current, known or said ~= nil
end

-- What the SDK has read from the settings of the game, until the game itself tells.
function lang.hear(code)
    if not known and type(code) == "string" and TEXTS[code] then current = code end
end

function lang.current() return current end

-- The same text in all languages.
function lang.all(key)
    local found = {}
    for _, texts in pairs(TEXTS) do found[#found + 1] = texts[key] end
    return found
end

-- Nothing before the game has told it, or the SDK would take a guess for its language.
function lang.export() return known and ',"language":"' .. current .. '"' or "" end

-- The form of a word after a number, the same rules as plural() in i18n.py.
function lang.plural(code, number)
    if number ~= math.floor(number) then return code == "cs" and "many" or "other" end
    local count = math.floor(math.abs(number))
    if code == "ru" or code == "uk" then
        local one, two = count % 10, count % 100
        if one == 1 and two ~= 11 then return "one" end
        return one >= 2 and one <= 4 and (two < 12 or two > 14) and "few" or "many"
    end
    if count == 1 then return "one" end
    return code == "cs" and count >= 2 and count <= 4 and "few" or "other"
end

local function shown(value, code)
    if type(value) ~= "number" then return tostring(value) end
    if value == math.floor(value) then return string.format("%d", value) end
    local text = string.format("%g", value)
    return code == "en" and text or (text:gsub("%.", ","))
end

function lang.text(key, values)
    local code = TEXTS[current][key] and current or TEXTS[SPARE][key] and SPARE or SOURCE
    local wording = TEXTS[code][key]
    if type(wording) == "table" and values then wording = wording[lang.plural(code, values.count)] or wording.other end
    -- A forgotten text must not stop the game; a test looks for those.
    if type(wording) ~= "string" then return key end
    if not values then return wording end
    return (wording:gsub("{([a-z_]+)}", function(name) return values[name] ~= nil and shown(values[name], code) or nil end))
end

return lang
