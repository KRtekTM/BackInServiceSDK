-- Náměstí Svobody for weaker computers. Only who has a weak graphics card (graphics.py) or the
-- graphics of the game set low (or is told so by BIS_BRNO_LEHCE, see brno.py) gets it; for everybody else nothing
-- changes. Every saving can be used without the others, so that each can be measured.
local ue = require("ghost_unreal")
local easy = {}

-- pictures: half as large ones, branches: every other twig, shadows: none of what is far or
-- small, lamps: every other hanging one, mirrors: rougher, people: fewer of them,
-- lenses: the single diodes of the billboard are seen from 16 m instead of 20.
easy.ITEMS = {"pictures", "branches", "shadows", "lamps", "mirrors", "people", "lenses"}
easy.on = {}
-- For measuring (not in the release): what the savings leave out is made as well, but apart.
easy.split = false

local LOW = 1                   -- 0 is the lowest setting, 1 the next one
-- Pieces of the square whose shadows never reach it, and what is too small for its own.
easy.FAR = {}
for name in ("d003 d014 d020 d025 d030 d035 d041 d052 d053 d900 d901 d902 d903 d904 d905 v011 v014 v030 v034 v044 v053 v900 v902 v903 v904 v905"):gmatch("%S+") do easy.FAR[name] = true end
local SMALL = {"^mikrofon$", "^kura$", "^sloup_[bd]$", "^pol_lak_", "^mozdir$", "^kornout$", "^M_14Tr_Kozenka$", "^M_14Tr_Svetlo_interier$"}
easy.MIRRORS, easy.MIRRORS_FULL = 25, 60
-- Of a hanging lamp that shines for its neighbour too, and the reach of one on a mast: every
-- point of the picture is lit by half as many lamps as in the full variant.
easy.LAMP = {power = 1.7, reach = 0.873, mast = 3100, chains = 1600}
-- With one light for two heads and a shorter reach the wet paving hardly mirrored the lamps:
-- larger ones give a longer and softer reflection, no light more.
easy.SOURCE = {radius = 100, soft = 60, shine = 1.6}
-- The steel of the game is black where nothing is mirrored; ours has a colour of its own,
-- the gray that is as dark in the sun as the steel of the full variant.
easy.OWN = {lampa_stozar = "c227"}
-- Fireworks: smoke stays for this part of its time (at the start and in the finale,
-- between ``from`` and ``to`` seconds it goes over), a large shell leaves one ``wider`` and
-- ``thicker`` cloud instead of three, what has gone out is not drawn, one light instead of three.
easy.SKY = {smoke = {0.5, 0.3}, from = 150, to = 185, wider = 1.15, thicker = 1.4}
-- What the light variant used to leave out and has whole again: all ten walkers of ten, the light
-- neon signs throw on the wall and the pavement, every floodlight of the plague column, the whole
-- reach of the light of the letters, the Omega house and the ball, the light of the big panel by
-- day, fine reflections in the wet paving. Each can be taken away again, also while it stands.
easy.BACK = {"people", "neon", "column", "reach", "panel", "mirrors"}
easy.back = {}
-- Savings nobody can see, in both variants. walkers: who is far or behind the player is moved
-- less often; lamps: those that light nothing he can see are out (brno_seen.lua); stock: the
-- stars are made only when the fireworks are near, and slower for who comes in the middle.
easy.SAVE = {"walkers", "lamps", "stock"}
easy.save = {}
for _, name in ipairs(easy.BACK) do easy.back[name] = true end
for _, name in ipairs(easy.SAVE) do easy.save[name] = true end
-- The smoke of the fireworks in the light variant: "short" is easy.SKY, "whole" stays as long as
-- in the full one, but a large shell leaves one cloud too.
easy.SMOKE = "short"
easy.WITHOUT = {girlanda = true}            -- the bulbs shine themselves, nobody misses their light
local PEOPLE = 6                            -- of ten

function easy.set(on) for _, name in ipairs(easy.ITEMS) do easy.on[name] = on == true end end

function easy.any()
    for _, name in ipairs(easy.ITEMS) do if easy.on[name] then return true end end
    return false
end

-- True when the light variant really leaves this out.
function easy.less(name) return easy.any() and not easy.back[name] end

-- What the player has set, each from 0; nil when the game does not say so. The overall
-- level is below zero when he has chosen every thing by itself.
function easy.settings()
    local settings = ue.result(ue.object("/Script/Engine.Default__GameUserSettings"), "GetGameUserSettings")
    if not ue.valid(settings) then return nil end
    local function level(name)
        local value = ue.result(settings, name)
        return type(value) == "number" and value or nil
    end
    return {overall = level("GetOverallScalabilityLevel"), textures = level("GetTextureQuality"), shadows = level("GetShadowQuality")}
end

function easy.low(settings)
    if not settings then return false end
    local all = settings.overall
    if all and all >= 0 then return all <= LOW end
    return settings.textures ~= nil and settings.shadows ~= nil and settings.textures <= LOW and settings.shadows <= LOW
end

-- ``forced`` is true, false or nil from the SDK, ``weak`` what it says about the graphics card:
-- the settings of the game say nothing about it. Decided once for every visit.
function easy.decide(forced, weak)
    local ok, settings = pcall(easy.settings)
    settings = ok and settings or nil
    local on = forced
    if type(on) ~= "boolean" then on = weak == true or easy.low(settings) end
    easy.set(on)
    print(string.format("[BisGhost] Brno %s, weak card %s, graphics %s textures %s shadows %s", on and "light" or "full", tostring(weak),
        tostring(settings and settings.overall), tostring(settings and settings.textures), tostring(settings and settings.shadows)))
    return on
end

local bare = {}
-- Whether this look of this piece can go without a shadow in the light variant.
function easy.bare(piece, name)
    if easy.FAR[piece] then return true end
    if bare[name] == nil then
        bare[name] = false
        for _, pattern in ipairs(SMALL) do if name:find(pattern) then bare[name] = true end end
    end
    return bare[name]
end

-- By their number, so that those who are out are at the same places for everybody.
function easy.missing(number) return easy.on.people and not easy.back.people and number * 7 % 10 >= PEOPLE end

easy.set(false)
return easy
