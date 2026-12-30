-- The texts in the language of the game: following it, spare ones, values and numbers.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
local said, asked = "cs", 0
local unreal = {object = function() return said and {} or nil end,
    result = function() asked = asked + 1; return {ToString = function() return said end} end}
package.preload.ghost_unreal = function() return unreal end
for code, own in pairs({cs = {a = "{name} má {count}", only = "jen česky", n = {one = "{count} vůz", few = "{count} vozy", many = "{count} vozu", other = "{count} vozů"}},
    en = {a = "{name} has {count}", spare = "English"}, de = {a = "{name} hat {count}"}, ru = {n = {one = "o", few = "f", many = "m", other = "x"}}, uk = {}}) do
    package.preload["ghost_text_" .. code] = function() return own end
end
local lang = dofile(scripts .. "ghost_lang.lua")
assert(lang.current() == "cs" and lang.text("only") == "jen česky")
said = nil
lang.tick(-2000)
assert(lang.current() == "cs" and lang.export() == "", "a guess is not told to the SDK")
lang.hear("xx") lang.hear(nil) lang.hear("de")
assert(lang.current() == "de" and lang.export() == "", "until the game tells, the SDK knows it from the settings")
said = "cs"
lang.tick(0)
lang.hear("de")
assert(lang.current() == "cs" and lang.export() == ',"language":"cs"', "the game goes first")
said = "de-DE"
lang.tick(500)
assert(lang.current() == "cs" and asked == 1, "not asked in every frame")
lang.tick(1000)
assert(lang.current() == "de" and lang.export() == ',"language":"de"')
assert(lang.text("a", {name = "%1{count}", count = 2.5}) == "%1{count} hat 2,5", "values are put in once and as they are")
assert(lang.text("spare") == "English" and lang.text("only") == "jen česky" and lang.text("nothing") == "nothing")
assert(lang.text("a") == "{name} hat {count}")
said = "fr"
lang.tick(2000)
assert(lang.current() == "en" and lang.text("a", {name = "x", count = 2.5}) == "x has 2.5")
said = nil
lang.tick(3000)
assert(lang.current() == "en", "what is not known now changes nothing")
said = "ru"
lang.tick(10) -- the clock began again with another map
assert(lang.current() == "ru")
said = "cs"
lang.tick(1010)
assert(lang.text("n", {count = 1}) == "1 vůz" and lang.text("n", {count = 3}) == "3 vozy" and lang.text("n", {count = 1.5}) == "1,5 vozu" and lang.text("n", {count = 0}) == "0 vozů")
for _, row in ipairs({{"ru", 21, "one"}, {"uk", 11, "many"}, {"ru", 12, "many"}, {"uk", 22, "few"}, {"ru", 112, "many"}, {"ru", 0.5, "other"}, {"de", 1, "one"}, {"en", 2, "other"}, {"cs", 5, "other"}}) do
    assert(lang.plural(row[1], row[2]) == row[3], row[1] .. row[2])
end
print("BisGhost lang harness passed")
