-- Two short scenes on the square. At the drinking fountain by the covered one somebody
-- passing by has something to say about the water (key E); KRtekTM in the trolleybus
-- tells about the guitarist and the fireworks to whoever comes near.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local talk = {}

-- Who says what; ``pitko2`` is the player, the others are in Brno at home.
talk.LINES = {}
for name in ("pitko1 pitko2 pitko3 pitko4 krtek1 krtek2 "
    -- What the police say to who has scrawled on Brno, see brno_chore.lua.
    .. "policajtka1 policajt1 policajt2 policajt3 policajtka2 policajt4 policajtka3 policajt5 policajtka4 policajt6 policajt7 "
    -- What the player says to the police and to Hóstibař. Only a recording brings such a line
    -- to life: without it the others talk as if nothing was said.
    .. "hrac_priznani hrac_znovu hrac_platim hrac_nemam hrac_rozmyslim hrac_gampl hrac_nechci"):gmatch("%S+") do talk.LINES[name] = "brno.talk." .. name end
talk.places = {}                 -- where the others who speak stand
local JOKE = {"pitko1", "pitko2", "pitko3", "pitko4"}
local FOUNTAIN = {point = {x = 990, y = -1000, z = 100}, near = 170}
local PASSER = {x = 1180, y = -1130, z = 165}      -- where the voice of the passer-by comes from
local KRTEK_CM, KRTEK_FORGET_CM = 420, 900
local PAUSE_S, SILENT_S = 0.35, 3.2                -- without a recording a line is only read
local LOUD = {near = 300, far = 2600}
local KEY = {}

local mouths, waves, caption, hint, scene, met, told

function talk.reset()
    widget.remove(caption)
    widget.remove(hint)
    mouths, waves, caption, hint, scene, met, told = {}, {}, nil, nil, nil, false, 0
end

local function pressed(context, name)
    KEY[name] = KEY[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", KEY[name]) == true
end

-- One recording after another, see ghost_recording.lua.
local function load(world, specs, places, now)
    for name, spec in pairs(specs) do
        if waves[name] and recording.waiting(waves[name], spec, now) then return end
    end
    for name, spec in pairs(specs) do
        local who = name:match("^%a+") .. (name == "pitko2" and "me" or "")
        if talk.LINES[name] and places[who] and not waves[name] and recording.usable(spec) then
            if not mouths[who] or not ue.valid(mouths[who]) then
                mouths[who] = mushroom.empty(world, {point = places[who], rotation = {pitch = 0, yaw = 0, roll = 0}})
                if not mouths[who] then mouths[who] = nil return end
            end
            waves[name] = recording.load(mouths[who], spec, now)
            return
        end
    end
    for name, spec in pairs(specs) do
        if waves[name] and recording.again(waves[name], spec, now) then return end
    end
end

local function who_says(name) return name:match("^%a+") end
local function recorded(name)
    local line = waves[name]
    return line ~= nil and line.wave ~= nil and ue.valid(line.component)
end
-- The voice of the player goes with him, a little below his eyes.
local function follow(player)
    talk.places.hrac = {x = player.x, y = player.y, z = player.z - 50}
    if scene and who_says(scene.list[scene.at]) == "hrac" and ue.valid(mouths.hrac) then
        ue.call(mouths.hrac, "K2_SetActorLocation", {X = player.x, Y = player.y, Z = player.z + 30}, false, {}, true)
    end
end

local function say(world, name, distance, now)
    widget.remove(caption)
    caption = widget.create(world, lang.text("game.said", {text = lang.text(talk.LINES[name])}), {size = 24, order = 90, centered = true, front = true, wrap = true,
        anchor = {X = 0.5, Y = 0.78}, alignment = {X = 0.5, Y = 0.5}})
    local line, seconds = waves[name], SILENT_S
    if line and line.wave and ue.valid(line.component) then
        seconds = line.seconds
        ue.call(line.component, "SetVolumeMultiplier", math.min(1, LOUD.near / math.max(LOUD.near, distance)))
        ue.call(line.component, "Play", 0)
    end
    return now + (seconds + PAUSE_S) * 1000
end

local function play(world, list, distance, now)
    scene = {list = list, at = 1, ends = say(world, list[1], distance, now)}
end

-- Somebody else on the square says something, see talk.places.
function talk.perform(world, wanted, distance, now)
    local list = {}
    for _, name in ipairs(wanted) do
        if who_says(name) ~= "hrac" or recorded(name) then list[#list + 1] = name end
    end
    if not list[1] then return end
    for who, point in pairs(talk.places) do
        if mouths[who] and ue.valid(mouths[who]) then
            ue.call(mouths[who], "K2_SetActorLocation", {X = point.x, Y = point.y, Z = point.z + 80}, false, {}, true)
        end
    end
    play(world, list, who_says(list[1]) == "hrac" and 0 or distance, now)
    scene.from = distance
end

-- The player answers somebody who is not from here (ghost_forager.lua). Returns after how
-- many seconds the other one may speak, 0 when there is nothing to hear.
function talk.answer(world, name, now)
    if scene or not recorded(name) then return 0 end
    talk.perform(world, {name}, 0, now)
    return (scene.ends - now) / 1000
end

-- True while somebody is talking, so that others can be quiet.
function talk.busy() return scene ~= nil end

-- ``krtek`` is where he sits, or nil; ``asleep`` whether the guitarist sleeps now;
-- ``quiet`` is true while Hóstibař has the word.
function talk.tick(world, context, base, player, specs, krtek, asleep, quiet, now)
    local fountain = {x = base.x + FOUNTAIN.point.x, y = base.y + FOUNTAIN.point.y, z = base.z + FOUNTAIN.point.z}
    local others = {pitko = {x = base.x + PASSER.x, y = base.y + PASSER.y, z = base.z + PASSER.z},
        pitkome = {x = fountain.x, y = fountain.y, z = fountain.z + 60}, krtek = krtek or fountain}
    for who, point in pairs(talk.places) do others[who] = point end
    load(world, specs, others, now)
    follow(player)
    local to_water = math.sqrt(motion.distance_squared(player, fountain))
    local to_krtek = krtek and math.sqrt(motion.distance_squared(player, krtek)) or math.huge
    if scene then
        if now >= scene.ends then
            scene.at = scene.at + 1
            if scene.list[scene.at] then 
                local name = scene.list[scene.at]
                scene.ends = say(world, name, who_says(name) == "hrac" and 0 or scene.from or math.min(to_water, to_krtek), now)
            else
                scene = nil
                widget.remove(caption)
                caption = nil
            end
        end
    end
    local thirsty = not scene and not quiet and to_water < FOUNTAIN.near
    if thirsty and not hint then
        hint = widget.create(world, lang.text("brno.talk.drink"), {size = 20, order = 80, centered = true, anchor = {X = 0.5, Y = 0.7}, alignment = {X = 0.5, Y = 0.5}})
    elseif not thirsty and hint then
        widget.remove(hint)
        hint = nil
    end
    if thirsty and pressed(context, "E") then play(world, JOKE, 200, now) end
    -- He speaks once to everybody who comes, and again when the guitarist nods off.
    if to_krtek > KRTEK_FORGET_CM then met = false end
    if krtek and to_krtek < KRTEK_CM and not scene and not quiet then
        if not met then
            met, told = true, told + 1
            play(world, {(told == 1 or not asleep and told % 2 == 1) and "krtek1" or "krtek2"}, to_krtek, now)
        elseif asleep and met ~= "nap" then
            met = "nap"
            play(world, {"krtek2"}, to_krtek, now)
        end
    end
end

function talk.release()
    for _, mouth in pairs(mouths) do ue.destroy(mouth) end
    talk.places = {}
    talk.reset()
end

talk.reset()
return talk
