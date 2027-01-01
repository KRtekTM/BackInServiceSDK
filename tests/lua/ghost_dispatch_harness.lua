-- The dispatcher's hall: the diagram, the train graph, the desk, the screens, the hall itself and
-- the way there and back, with the real data and a small engine made up here.
local script_path = assert(arg[1])
local folder = script_path:match("^(.*[/\\])")
package.path = folder .. "?.lua;" .. package.path
local STATIC = folder .. "../../../src/bis_telemetry/static/dispatch/"

-- ---- the engine
local spawned, textures, targets, now_s, clicks, down, ticks = {}, {}, {}, 0, {}, {}, 16 * 3600 * 1e7
local open_target
local function thing(fields)
    fields = fields or {}
    fields.IsValid = function(self) return not self.gone end
    return fields
end
FName = function(name) return name end
LoadAsset = function() end
local pen = {K2_DrawTexture = function(self, texture, at, size, uv, uv_size) assert(texture and not texture.gone) open_target.count = open_target.count + 1 end,
    K2_DrawTriangle = function(self, _, list) assert(#list > 0) open_target.count = open_target.count + 1 end,
    K2_DrawLine = function() open_target.count = open_target.count + 1 end, IsValid = function() return true end}
local function component()
    local item = thing({sections = {}, materials = {}, visible = true})
    item.CreateMeshSection_LinearColor = function(self, index, vertices, triangles, normals, uvs, _, _, _, _, tangents, solid)
        assert(#triangles % 3 == 0 and #vertices > 0)
        for _, corner in ipairs(triangles) do assert(vertices[corner + 1], "a corner without a point") end
        if not solid then assert(#normals == #vertices and #uvs == #vertices and #tangents == #vertices) end
        self.sections[index] = {points = #vertices, solid = solid}
    end
    item.CreateDynamicMaterialInstance = function(self, index, parent)
        assert(parent, "no parent")
        local made = thing({textures = {}, parent = parent})
        made.SetTextureParameterValue = function(_, name, texture) assert(texture and not texture.gone) made.textures[name] = texture end
        made.SetVectorParameterValue = function(_, name, value) made[name] = value end
        self.materials[index] = made
        return made
    end
    item.CaptureScene = function(self) self.shots = (self.shots or 0) + 1 assert(self.TextureTarget and not self.bCaptureEveryFrame) self.TextureTarget.count = self.TextureTarget.count + 1 end
    for _, name in ipairs({"SetMobility", "SetCollisionEnabled", "SetCastShadow", "SetIntensityUnits", "SetLightColor", "SetUseTemperature", "SetSourceRadius", "SetSoftSourceRadius",
        "SetSpecularScale", "SetInnerConeAngle", "SetOuterConeAngle", "SetAttenuationRadius", "SetCastShadows", "SetIntensity", "SetCollisionProfileName"}) do
        item[name] = function(self, value) self[name:sub(4)] = value end
    end
    item.SetVisibility = function(self, value) self.visible = value end
    return item
end
-- Widgets: whatever is called on them works.
local function anything()
    return setmetatable({IsValid = function(self) return not rawget(self, "gone") end}, {__index = function(_, name)
        if name == "Font" then return {OutlineSettings = {}} end
        if name == "gone" then return nil end
        return function(self) if name == "RemoveFromParent" then rawset(self, "gone", true) end return anything() end
    end})
end
FText = function(text) return text end
local widgets, mouse_at, view, modes = {}, {X = 0, Y = 0}, {X = 1920, Y = 1080, scale = 1}, {}
StaticConstructObject = function(class) local made = anything() widgets[#widgets + 1] = {class = class.path, item = made} return made end
local layout_library = thing({GetViewportSize = function() return view end, GetViewportScale = function() return view.scale end, GetMousePositionOnViewport = function() return mouse_at end})
local mode_library = thing({SetInputMode_GameAndUIEx = function() modes[#modes + 1] = "both" end, SetInputMode_GameOnly = function() modes[#modes + 1] = "game" end})
local statics = thing({GetGameInstance = function() return thing() end, SetEnableWorldRendering = function() end})
local rendering = thing({
    ImportFileAsTexture2D = function(_, _, path)
        local file = io.open(path, "rb")
        if not file then return thing({gone = true}) end
        file:close()
        textures[path] = (textures[path] or 0) + 1
        return thing({path = path})
    end,
    CreateRenderTarget2D = function(_, _, width, height) local made = thing({width = width, height = height, count = 0}) targets[#targets + 1] = made return made end,
    ReleaseRenderTarget2D = function(_, target) assert(not target.gone) target.gone = true end,
    BeginDrawCanvasToRenderTarget = function(_, _, target, out) assert(not open_target, "two at once") open_target = target out.Canvas = pen end,
    EndDrawCanvasToRenderTarget = function() open_target = nil end,
})
-- The floor of the hall is always there; the platforms (cm) only of the stations that are loaded.
local loaded, platform_z, wall_at, odd = true, 10110, nil, nil
local system = thing({LineTraceSingle = function(_, _, from, to, _, complex)
    if from.X < -300000 and from.Y > 870000 or math.abs(from.X - 100) < 300 and math.abs(from.Y - 200) < 300 then return true end
    if wall_at and math.abs(from.X - wall_at.x) < 1 and math.abs(from.Y - wall_at.y) < 1 and (from.X ~= to.X or from.Y ~= to.Y) then return true end
    if odd == "low" and from.X == to.X and to.Z - from.Z > 0 and to.Z >= platform_z + 250 then return true end
    if odd == "seen" and not complex then return false end
    if odd == "hollow" then return complex and math.abs(to.X - from.X) > 2900 end
    -- Up from the platform and along it there is nothing.
    return loaded and from.Z >= platform_z and to.Z <= platform_z
end})
local known = {}
StaticFindObject = function(path)
    if path:find("Default__KismetRenderingLibrary") then return rendering end
    if path:find("Default__KismetSystemLibrary") then return system end
    if path:find("Default__GameplayStatics") then return statics end
    if path:find("WidgetLayoutLibrary") then return layout_library end
    if path:find("WidgetBlueprintLibrary") then return mode_library end
    known[path] = known[path] or thing({path = path})
    return known[path]
end
local world = thing({SpawnActor = function(_, class, at, turn)
    local part = component()
    local actor = thing({class = class.path, at = at, RootComponent = component(), StaticMeshComponent = component(), SpotLightComponent = part, CaptureComponent2D = part, parts = {}})
    actor.AddComponentByClass = function() local made = component() actor.parts[#actor.parts + 1] = made return made end
    actor.K2_DestroyActor = function(self) assert(not self.gone) self.gone = true end
    actor.K2_SetActorRotation = function(self, to) self.turn = to end
    actor.K2_TeleportTo = function(self, to) self.at = to return true end
    actor.SetActorEnableCollision = function(self, on) self.bumps = on end
    actor.SetActorHiddenInGame = function(self, on) self.hidden = on end
    actor.SetActorTickEnabled = function() end
    spawned[#spawned + 1] = actor
    return actor
end})
local camera = thing({RelativeLocation = {X = 0, Y = 0, Z = 60}, K2_SetRelativeLocation = function(self, to) self.RelativeLocation = to end})
local pawn = thing({at = {X = 100, Y = 200, Z = 300}, CharacterMovement = thing({DisableMovement = function(self) self.off = true end, SetMovementMode = function(self) self.off = false end}),
    K2_GetActorLocation = function(self) return self.at end, K2_TeleportTo = function(self, to) self.at = to return true end,
    FirstPersonCamera = camera, IsSitting = false})
local context = thing({Pawn = pawn, turn = {Pitch = 0, Yaw = 30, Roll = 0}, GetControlRotation = function(self) return self.turn end, SetControlRotation = function(self, to) self.turn = to end,
    GetWorld = function() return world end, SetIgnoreMoveInput = function() end, SetIgnoreLookInput = function(self, on) self.ignored = (self.ignored or 0) + (on and 1 or -1) end, bShowMouseCursor = false,
    IsInputKeyDown = function(_, key) return down[key.KeyName] == true end,
    WasInputKeyJustPressed = function(_, key) local was = clicks[key.KeyName] clicks[key.KeyName] = nil return was == true end})
local game_clock = thing({["Current Time"] = {Ticks = ticks}})
FindFirstOf = function(class) if class == "GLOBAL_TIME_C" then return game_clock end if class == "playerController_C" then return context end end
FindAllOf = function(class)
    if not class:find("navestidlo") then return {} end
    local list = {}
    for _, signal in ipairs(require("ghost_dispatch_scheme").signals) do list[#list + 1] = thing({ID = signal[1], K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 10000} end}) end
    return list
end

local scheme, watch, desk = require("ghost_dispatch_scheme"), require("ghost_dispatch_watch"), require("ghost_dispatch_desk")
local screens, paint, hall = require("ghost_dispatch_screens"), require("ghost_dispatch_paint"), require("ghost_dispatch_hall")
local plan, font, data = require("ghost_dispatch_plan"), require("ghost_dispatch_font"), require("ghost_dispatch_data")

-- ---- a place of the map for a place along the line
local function at(s, lane)
    local x, y = scheme.point(s, lane)
    assert(x, "no track at " .. s .. " " .. lane)
    return x, y
end
local function cars(s, lane)
    local list = {}
    for number = -2, 2 do local x, y = at(s + number * 17, lane) list[#list + 1] = {x = x, y = y} end
    return list
end

-- ---- the diagram
for _, station in ipairs(scheme.stations) do
    for lane = 0, 1 do
        local x, y = at(station.s, lane)
        local s, l, far = scheme.locate(x, y)
        assert(math.abs(s - station.s) < 3 and math.abs(l - lane) < 0.05 and far < 1, station.code)
    end
    assert(scheme.near(station.s) == station and scheme.station(station.id) == station)
end
assert(scheme.locate(0, 0) == nil and scheme.locate(1e6, 1e6) == nil)
local before = -1
for s = scheme.FIRST, scheme.LAST, 50 do
    local x = scheme.whole(s)
    assert(x >= before and x >= 0 and x <= 1, "the overview goes only to the right")
    before = x
end
local _, a, b = scheme.near(3100)
assert(a.code == "ZE" and b.code == "FL")
local found = scheme.ahead({way = 1, lane = 1, low = 0, high = scheme.signals[1][2]}, 1)
assert(found == nil or found[4] == 1)
do
    -- A train takes the whole block between two signals and nothing on the other track.
    local list = scheme.occupied({{low = 3600, high = 3690, lane = 1}}, {})
    assert(#list >= 1)
    for _, block in ipairs(list) do assert(block[3] == 1 and block[1] < 3690 and block[2] > 3600) end
    assert(#scheme.occupied({}, {}) == 0)
end
local numbers = {}
for _, signal in ipairs(scheme.signals) do numbers[signal[1]] = true end
for layout, routes in pairs(desk.ROUTES) do
    for _, route in ipairs(routes) do assert(numbers[route.from] and numbers[route.to], layout .. " " .. route.code) end
end

-- ---- the train graph: one train from Skalka on, late in the third station
local T0, RIDE = 16 * 3600, 90
local function ride(id, t0, extra)
    local list, time = {}, t0
    for index = 1, 5 do
        local s = scheme.stations[index].s
        local stay = 25 + (index == 3 and extra or 0)
        list[#list + 1] = {time, time + stay, s, s}
        local next_s = scheme.stations[index + 1].s
        list[#list + 1] = {time + stay, time + stay + RIDE, s, next_s}
        time = time + stay + RIDE
    end
    return function(clock)
        for _, part in ipairs(list) do
            if clock >= part[1] and clock < part[2] then return part[3] + (part[4] - part[3]) * (clock - part[1]) / (part[2] - part[1]) end
        end
    end, list
end
local place, parts = ride("a", T0, 200)
local function look(clock)
    local s = place(clock)
    watch.look(s and {{id = "a", kind = "own", cars = cars(s, 1)}} or {}, clock)
end
-- The timetable the game has told counts, also over midnight; a train without one has no delay.
look(T0)
assert(watch.get("a").plan == nil)
watch.timetable("a", {["2"] = {arrive = T0, depart = T0 + 25}, ["4"] = {arrive = parts[5][1], depart = parts[5][1] + 25}, ["6"] = {arrive = parts[8][2] - 86400}})
for clock = T0 + 1, parts[7][1] - 10 do
    watch.look({{id = "b", kind = "game", cars = cars(5413 + (clock - T0) * 5 % 800, 0)}, {id = "a", kind = "own", cars = cars(place(clock), 1)}}, clock)
end
local train = watch.get("a")
assert(train and train.way == 1 and #watch.trains() == 2)
assert(watch.digit(train) == "3" and train.delay > 180 and train.delay < 215, "late by " .. tostring(train.delay))
assert(#train.runs == 1 and #train.runs[1] < 60, "a straight way is a few points, not one for every look")
assert(math.abs(train.plan[5].arrive - parts[8][2]) < 1)
local other = watch.get("b")
assert(other.plan == nil and other.delay == nil and watch.digit(other) == "", "no timetable, no plan")
-- The time since the train before it went the same way through the same place.
do
    watch.reset()
    for step = 0, 60 do watch.look({{id = "p", kind = "ai", cars = cars(1000 + step * 15, 1)}, {id = "n", kind = "ai", cars = cars(400 + step * 15, 1)}}, 500 + step) end
    assert(math.abs(watch.headway(watch.get("n")) - 40) < 0.5 and watch.headway(watch.get("p")) == nil)
    watch.reset()
    watch.look({{id = "a", kind = "own", cars = cars(83, 1)}}, 7 * 3600)
    train = watch.get("a")
end
-- Somebody has moved the clock: nothing old stays in the graph.
watch.look({{id = "a", kind = "own", cars = cars(83, 1)}}, 8 * 3600)
assert(watch.clock() == 8 * 3600 and #train.runs == 1 and #train.runs[1] == 1 and train.plan == nil)
-- Over midnight it goes on.
watch.look({{id = "a", kind = "own", cars = cars(83, 1)}}, 86399)
watch.look({{id = "a", kind = "own", cars = cars(83, 1)}}, 1)
assert(watch.clock() == 86401)
for _ = 1, 3 do watch.look({}, watch.clock() + 299) end
assert(#watch.trains() == 0, "who is gone is not on the line")

-- ---- the desk
watch.reset()
desk.reset()
local clock = 1000
local signal_at = nil
for _, signal in ipairs(scheme.signals) do if signal[1] == 1487 then signal_at = signal end end
local function stand(seconds, states)
    for _ = 1, seconds do
        clock = clock + 1
        watch.look({{id = "w", kind = "player", name = "Karel", cars = cars(signal_at[2] - 60, 1)}}, clock)
        desk.tick(watch.trains(), states, clock)
    end
end
stand(5, {[1487] = 5})
local waiting = watch.get("w")
waiting.way = 1
assert(not desk.take_over("SR", clock) and #desk.choices("SR") == 0 and not desk.hold(waiting, clock), "nobody sits here")
assert(desk.sit("me", clock) and desk.sit("me", clock) and not desk.sit("other", clock), "one dispatcher")
assert(not desk.take_over("FL", clock) and not desk.take_over("DE", clock), "no switches, or those of the game")
desk.able, desk.routing = false, false
assert(not desk.take_over("SR", clock) and not desk.hold(waiting, clock))
desk.able, desk.routing = true, true
assert(desk.take_over("SR", clock) and not desk.take_over("SR", clock) and desk.mode("SR") == "hand" and desk.mode("ZE") == "auto")
assert(not desk.set_route("ZE", "2in3", clock) and not desk.set_route("SR", "9in9", clock))
assert(desk.set_route("SR", "2in3", clock) and not desk.set_route("SR", "1out1", clock), "one route at a time")
local given = desk.take_orders()
assert(#given == 2 and given[1].kind == "mode" and given[2].kind == "route" and given[2].layout == "83" and #desk.take_orders() == 0)
desk.confirm("SR", "1out1")
assert(desk.routes.SR.state == "asked")
stand(31, {[1487] = 5})
assert(desk.routes.SR == nil and desk.alarms[1].text == "refused" and desk.take_orders()[1].kind == "cancel", "a route that has not come")
assert(desk.set_route("SR", "1out1", clock))
desk.confirm("SR", "1out1")
assert(desk.routes.SR.state == "open")
assert(desk.can_hold(waiting) == nil and not desk.hold(waiting, clock), "the game would not open a signal of a turnback again")
do
    local flora = scheme.station("FL")
    local other = {id = "h", s = flora.s, low = flora.s - 50, high = flora.s + 50, lane = 1, way = 1, stands_since = clock}
    assert(not desk.can_hold(other), "it only seems to stand")
    other.stop = {arrive = clock}
    for index, station in ipairs(scheme.stations) do if station.code == "FL" then other.stop.index = index end end
    assert(not desk.can_hold(other), "a button that is there only for a moment helps nobody")
    other.stands_since = clock - 10
    assert(desk.can_hold(other) == 1495 and desk.hold(other, clock) and desk.held[1495] and not desk.hold(other, clock))
    assert(desk.release(1495, clock) and not desk.release(1495, clock))
    local held_at = other.stop.index
    for index, station in ipairs(scheme.stations) do if station.code == "DE" then other.stop.index = index end end
    assert(other.stop.index ~= held_at and not desk.can_hold(other), "Dejvicka belongs to the game")
    other.stop.index = held_at
    -- The computer: as long as it has not looked at the signal, and not a moment longer.
    other.waits, other.stands_since = true, clock - 3
    assert(desk.can_hold(other) == 1495 and desk.hold(other, clock) and desk.release(1495, clock))
    other.waits, other.stands_since = false, clock - 18
    assert(not desk.can_hold(other) and not desk.hold(other, clock))
    assert(desk.hold(other, clock, 1495, other.s) and not desk.held[1495] and desk.alarms[1].text == "escaped", "it goes in any case")
    table.remove(desk.alarms, 1)
    -- It has decided since the last look, or right after the click.
    local fresh = desk.fresh
    desk.fresh, other.waits = function() return false end, true
    assert(desk.hold(other, clock, 1495, other.s) and not desk.held[1495] and desk.alarms[1].text == "escaped")
    table.remove(desk.alarms, 1)
    desk.fresh, other.waits = function() return true end, true
    assert(desk.hold(other, clock, 1495, other.s) and desk.held[1495])
    desk.fresh, other.waits = fresh, false
    desk.tick({other}, {}, clock + 0.5)
    assert(desk.held[1495], "one look may be a mistake")
    desk.tick({other}, {}, clock + 1)
    assert(not desk.held[1495] and desk.alarms[1].text == "escaped")
    table.remove(desk.alarms, 1)
    other.waits = nil
    -- He has clicked on a button that was still painted.
    other.stands_since = nil
    assert(not desk.hold(other, clock) and desk.hold(other, clock, 1495, other.s - 1) and desk.release(1495, clock))
    assert(desk.hold(other, clock, 1495, other.s - 20) and not desk.held[1495] and desk.alarms[1].text == "escaped", "he is told that it has gone")
    table.remove(desk.alarms, 1)
    other.stands_since = clock - 10
    -- He is gone, or he has been held for too long: nobody has to think of the signal.
    assert(desk.hold(other, clock))
    desk.tick({other}, {}, clock + 100)
    assert(desk.held[1495])
    desk.tick({other}, {}, clock + 601)
    assert(not desk.held[1495] and desk.hold(other, clock))
    desk.tick({}, {}, clock + 1)
    assert(desk.held[1495])
    desk.tick({}, {}, clock + 7)
    assert(not desk.held[1495] and (not desk.alarms[1] or desk.alarms[1].text ~= "escaped"))
    -- He was quicker than the signal: the dispatcher is told, and until then he can let him go.
    assert(desk.hold(other, clock) and desk.holds(other) == 1495)
    other.s, other.low, other.high, other.stands_since, other.stop = other.s + 200, other.low + 200, other.high + 200, nil, nil
    desk.tick({other}, {}, clock + 1)
    assert(desk.holds(other) == 1495 and not desk.can_hold(other))
    desk.tick({other}, {}, clock + 7)
    assert(not desk.held[1495] and desk.alarms[1].text == "escaped" and desk.alarms[1].train == "h")
    table.remove(desk.alarms, 1)
    desk.take_orders()
end
stand(60, {[1487] = 5})
local waits
for _, alarm in ipairs(desk.alarms) do if alarm.text == "waits" then assert(not waits, "told once") waits = alarm end end
assert(waits and waits.signal == 1487 and waits.train == "w" and not waits.over)
-- The train goes over the signal: the route is used, nobody may take it back, and then it is over.
for step = 1, 30 do
    clock = clock + 1
    watch.look({{id = "w", kind = "player", cars = cars(signal_at[2] - 60 + step * 5, 1)}}, clock)
    desk.tick(watch.trains(), {[1487] = 1}, clock)
    if step == 14 then assert(desk.routes.SR.state == "used" and not desk.cancel_route("SR", clock)) end
end
assert(desk.routes.SR == nil and waits.over)
desk.call("Karel", "Stojím.", clock, "w")
assert(desk.answer(2) == nil and desk.answer(1).from == "Karel" and desk.train == "w" and #desk.calls == 1 and desk.talk, "he has taken it")
assert(desk.reply() and not desk.talk and #desk.calls == 1 and not desk.reply("x"), "back without a word")
desk.take_orders()
desk.answer(1)
assert(desk.reply({hall = "understood", train = 1}) and #desk.calls == 0 and not desk.talk)
given = desk.take_orders()
assert(#given == 1 and given[1].kind == "say" and given[1].hall == "understood" and given[1].train == 1)
assert(desk.speak(waiting) and desk.talk.train == "w" and not desk.speak({id = "x", kind = "ai"}), "only a player hears him")
desk.reply()
assert(not desk.make_sure("a", 10) and not desk.make_sure("b", 11) and not desk.make_sure("b", 30) and desk.make_sure("b", 31))
-- A train where the route leads to, not the one that waits for it.
do
    local route = desk.choices("SR")[1]
    local a, b
    for _, signal in ipairs(scheme.signals) do
        if signal[1] == route.from then a = signal elseif signal[1] == route.to then b = signal end
    end
    local way = b[2] > a[2] and 1 or -1
    local function at(s, lane) return {{low = s - 50, high = s + 50, s = s, lane = lane}} end
    assert(not desk.busy(route, {}) and not desk.busy(route, at(a[2] - way * 55, b[3])))
    assert(desk.busy(route, at(b[2] + (b[4] == way and -way or way) * 55, b[3])), "taken")
end
for _, reply in ipairs(require("ghost_dispatch_text").replies) do
    assert(utf8.len(reply[2]:format("Strojvůdce s velmi dlouhou přezdívk")) <= 120, "too long for the radio")
end
desk.take_orders()
desk.leave(clock)
given = desk.take_orders()
assert(#given == 1 and given[1].kind == "mode" and given[1].mode == "auto" and desk.seat == nil and next(desk.modes) == nil)

-- ---- the screens: everything is on them and every letter is in the font
desk.sit("me", clock)
desk.take_over("SR", clock)
desk.call("Strojvůdce s velmi dlouhou přezdívkou", "Žluťoučký kůň úpěl ďábelské ódy a stojí před návěstí Stůj ve stanici.", clock, "w")
for level = 1, 12 do desk.alarm(level % 6 + 1, "SR", "manual", clock) end
local state = {clock = clock, trains = watch.trains(), sections = {}, signals = {[1487] = 5}}
local function checked(name, of, high)
    for _, list in ipairs({of.base, of.live}) do
        for _, item in ipairs(list) do
            if item[1] == "rect" then
                assert(item.x >= -1 and item.y >= -1 and item.x + item.w <= 1601 and item.y + item.h <= high + 1, name .. " rect")
            elseif item[1] == "text" then
                local long = screens.long(item.text, item.size)
                local x = item.x - (item.align == "middle" and long / 2 or item.align == "right" and long or 0)
                assert(x >= -1 and x + long <= 1601 and item.y >= 0 and item.y + item.size <= high, name .. " text " .. item.text)
                for _, code in utf8.codes(item.text) do assert(code == 32 or font.small.at[code] and font.large.at[code], name .. " letter " .. utf8.char(code)) end
            end
            assert(not item.color or tostring(item.color):match("^%x%x%x%x%x%x$"), name .. " colour")
        end
    end
    for _, area in ipairs(of.areas) do assert(area.x >= -90 and area.x + area.w <= 1690 and area.y + area.h <= high, name .. " area") end
    return of
end
for _, code in ipairs({"DEPO", "SK", "SR", "ZE", "FL", "NM", "MU", "DE"}) do
    desk.station = code
    checked("main " .. code, screens.main(state), 1200)
    checked("station " .. code, screens.station(state, code), 1200)
end
-- A train is drawn on the tracks of the diagram, wherever it stands; ``seen`` tells whether it is there.
do
    local net = {}
    local function off(x, y)
        local best = math.huge
        for _, p in ipairs(net) do
            for index = 1, #p - 3, 2 do
                local dx, dy = p[index + 2] - p[index], p[index + 3] - p[index + 1]
                local long = dx * dx + dy * dy
                local part = long > 0 and math.max(0, math.min(1, ((x - p[index]) * dx + (y - p[index + 1]) * dy) / long)) or 0
                best = math.min(best, math.sqrt((p[index] + dx * part - x) ^ 2 + (p[index + 1] + dy * part - y) ^ 2))
            end
        end
        return best
    end
    local function drawn(list, seen, note)
        watch.reset()
        watch.look({{id = "t", kind = "player", name = "Karel", cars = list}}, clock)
        for _, code in ipairs({"DEPO", "SK"}) do
            desk.station = code
            local of, count, marked = screens.main({clock = clock, trains = watch.trains(), sections = {}, signals = {}}), 0, false
            net = {}
            for _, item in ipairs(of.base) do if item[1] == "line" then net[#net + 1] = item.points end end
            for _, item in ipairs(of.live) do
                if item[1] == "line" and (item.width == 9 or item.width == 11 or item.width == 15) then
                    local p = item.points
                    if item.width == 11 then count = count + 1 end
                    for index = 1, #p - 3, 2 do
                        for part = 0, 1, 0.1 do
                            local x, y = p[index] + (p[index + 2] - p[index]) * part, p[index + 1] + (p[index + 3] - p[index + 1]) * part
                            assert(off(x, y) < 1.5, note .. ": beside the tracks by " .. off(x, y))
                        end
                    end
                end
            end
            for _, area in ipairs(of.areas) do if area.what.do_ == "train" then marked = true end end
            assert((count > 0 or marked) == seen, note .. ": " .. (seen and "is not there" or "is there"))
        end
        local train = watch.get("t")
        assert(not train or train.high - train.low < 110, note .. ": longer than a train")
        assert(#watch.trains() == (scheme.locate(list[1].x, list[1].y) and 1 or 0), note)
    end
    local depot = 0
    for _, track in ipairs(data.tracks) do
        if track.name:find("RouteSpline") then
            local way, p = {}, track.points
            for index = 1, #p - 4, 4 do
                local dx, dy = p[index + 4] - p[index], p[index + 5] - p[index + 1]
                local long = math.sqrt(dx * dx + dy * dy)
                for far = 0, long, 5 do way[#way + 1] = {x = p[index] + dx * far / long, y = p[index + 1] + dy * far / long} end
            end
            for start = 1, #way - 14, 3 do
                local list = {}
                for number = 0, 4 do list[#list + 1] = way[math.min(#way, start + math.floor(number * 3.4))] end
                drawn(list, true, track.name .. " " .. start)
                depot = depot + 1
            end
        end
    end
    assert(depot > 100)
    -- One car left behind by the game does not make the train longer.
    local list = cars(-800, 0.75)
    list[3] = cars(-300, 1)[3]
    drawn(list, true, "one car elsewhere")
    -- As in the third run for two: two cars in the depot and two behind Skalka.
    local here, there = cars(-800, 0.75), cars(270, 0)
    drawn({here[1], here[2], there[1], there[2]}, false, "torn in halves")
    drawn({here[1], there[2], here[2], here[3]}, true, "three and one")
    assert(watch.get("t").high < -700)
    -- The track around the depot is not in the diagram, nor is the hall.
    drawn({{x = 4656, y = 521}, {x = 4672, y = 517}, {x = 4688, y = 514}, {x = 4704, y = 512}, {x = 4720, y = 512}}, false, "behind the hall")
    drawn({{x = 4735, y = 660}, {x = 4732, y = 677}, {x = 4729, y = 694}, {x = 4726, y = 711}, {x = 4723, y = 728}}, false, "beside the depot")
    -- Crossovers and the tracks behind the terminals.
    for _, item in ipairs({{4146.2, 1285.3, 3999.7, 1315.0}, {-832.2, 555.9, -1010.1, 533.9}}) do
        local list = {}
        for number = 0, 4 do list[#list + 1] = {x = item[1] + (item[3] - item[1]) * number / 8, y = item[2] + (item[4] - item[2]) * number / 8} end
        drawn(list, true, "crossover")
    end
end
checked("graph", screens.graph(state), 1200)
checked("trains", screens.trains(state), 1200)
checked("clock", screens.clock(state), 480)
desk.station = "SR"
local function press(what, key, value)
    local of = screens.main(state)
    for index = #of.areas, 1, -1 do
        local area = of.areas[index]
        if area.what.do_ == what and (not key or area.what[key] == value) then
            return screens.click(of, area.x + area.w / 2, area.y + area.h / 2, clock)
        end
    end
    error("no button " .. what)
end
desk.take_orders()
assert(press("route", "name", "2in3") and desk.routes.SR.code == "2in3" and press("cancel") and desk.routes.SR and press("cancel") and not desk.routes.SR)
assert(press("give") and desk.mode("SR") == "auto" and press("take") and desk.mode("SR") == "hand")
assert(press("station", "code", "NM") and desk.station == "NM" and press("answer") and desk.talk)
checked("talk", screens.main(state), 1200)
assert(press("reply", "index", 5) and #desk.calls == 0 and not desk.talk)
assert(not screens.click(screens.main(state), 1599, 1199, clock))
local calls = paint.calls(screens.main(state).live, 0.75)
for _, item in ipairs(calls) do assert(item[1] == "shapes" or item[1] == "line" or item[1] == "letter") end

-- ---- pointing
for index, monitor in ipairs(plan.monitors) do
    local eye = hall.place({x = plan.seat.x, y = plan.seat.y, z = 165})
    if monitor.name ~= "clock" then
        local function way(a, b)
            local p = {}
            for n = 1, 3 do p[n] = monitor.at[n] + monitor.right[n] * a * monitor.wide + monitor.up[n] * b * monitor.high end
            p = hall.place({x = p[1], y = p[2], z = p[3]})
            return {x = p.x - eye.x, y = p.y - eye.y, z = p.z - eye.z}
        end
        local hit, u, v = hall.pointed(eye, way(-0.3, 0.4))
        assert(hit == index and math.abs(u - 0.2) < 1e-3 and math.abs(v - 0.1) < 1e-3, "pointing at " .. monitor.name)
        assert(hall.pointed(eye, way(0, 3)) ~= index)
        local back = way(0, 0)
        assert(hall.pointed(eye, {x = -back.x, y = -back.y, z = -back.z}) == nil, "nothing is behind him")
    end
    -- The glass is seen from the hall: the engine shows a face whose corners turn this way.
    local q = hall.quad(monitor)
    local p1, p2, p3 = q.vertices[q.triangles[1] + 1], q.vertices[q.triangles[2] + 1], q.vertices[q.triangles[3] + 1]
    local ux, uy, uz, wx, wy, wz = p2.X - p1.X, p2.Y - p1.Y, p2.Z - p1.Z, p3.X - p1.X, p3.Y - p1.Y, p3.Z - p1.Z
    local dot = (uy * wz - uz * wy) * monitor.out[1] + (uz * wx - ux * wz) * monitor.out[2] + (ux * wy - uy * wx) * monitor.out[3]
    assert(dot < 0, "turned away: " .. monitor.name)
end
local function near_seat() local p = hall.place({x = 40, y = plan.seat.y + 60, z = 95}) return {X = p.x, Y = p.y, Z = p.z} end
local yaw_in = hall.POSE.yaw - 90
assert(hall.at_desk(hall.place({x = 0, y = -365, z = 95})) and not hall.at_desk(hall.arrival().point))
assert(hall.inside(hall.arrival().point) and not hall.inside({x = 0, y = 0, z = 0}))

-- ---- over the whole window
local window, cameras = require("ghost_dispatch_window"), require("ghost_dispatch_cameras")
for _, case in ipairs({{1920, 1080, 1}, {1280, 1024, 1}, {2560, 1080, 1}, {3840, 1080, 2}, {5760, 1080, 3}, {900, 1600, 1}}) do
    local layout = window.layout(case[1], case[2], "graph")
    assert(#layout.pictures == case[3] and layout.pictures[1].name == "graph", case[1] .. " has " .. #layout.pictures)
    for index, one in ipairs(layout.pictures) do
        assert(one.x >= -1 and one.x + one.w <= case[1] + 1 and one.y >= 46 and one.y + one.h <= case[2] + 1 and math.abs(one.w / one.h - 4 / 3) < 0.01)
        local kind, name, u, v = window.hit(layout, one.x + one.w * 0.25, one.y + one.h * 0.75)
        assert(kind == "picture" and name == one.name and math.abs(u - 0.25) < 1e-6 and math.abs(v - 0.75) < 1e-6)
        assert(index == 1 or one.name ~= "graph")
    end
    local kind, name = window.hit(layout, case[1] - 2, 5)
    assert(kind == "tab" and name == "close" and select(2, window.hit(layout, 2, 5)) == "trains")
end
-- ---- the cameras: back on the map a camera hangs beside the platform it looks at
for _, code in ipairs(cameras.STATIONS) do
    local place = cameras.place(context, code)
    assert(place and math.abs(place.point.z - platform_z - cameras.TUNE.above) < 10, code)
    local t = require("ghost_map_data").transform
    local x, y = t.ax * place.point.x + t.ay * place.point.y + t.a0, t.bx * place.point.x + t.by * place.point.y + t.b0
    local s, lane = scheme.locate(x, y)
    assert(math.abs(s - (scheme.station(code).s - (cameras.TUNE.from[code] or cameras.TUNE.along)[1])) < 6, code .. " " .. tostring(s))
end
-- A wall right before the camera: it hangs elsewhere, or there is no picture at all.
local free = cameras.place(context, "NM")
wall_at = free.point
local other = cameras.place(context, "NM")
assert(other and (math.abs(other.point.x - free.point.x) > 100 or math.abs(other.point.y - free.point.y) > 100) and other.free >= 3000)
wall_at = nil
-- A low ceiling, a floor that is only seen, and none at all where walls are.
odd = "low"
local low = cameras.place(context, "HR")
assert(low and math.abs(low.point.z - platform_z - 180) < 10 and not low.complex)
odd = "seen"
local seen = cameras.place(context, "HR")
assert(seen and seen.complex and math.abs(seen.point.z - platform_z - 270) < 10)
odd = "hollow"
local guessed = cameras.place(context, "HR")
assert(guessed and guessed.guessed)
odd = nil
loaded = false
-- A route lies on the tracks that are drawn: every bend of it is a bend of a line, or its end.
local bends, signal_of = {}, {}
for _, one in ipairs(scheme.lines) do for index = 1, #one - 1, 2 do bends[one[index] .. " " .. one[index + 1] + 0.0] = true end end
for _, signal in ipairs(scheme.signals) do signal_of[signal[1]] = signal end
for _, layout in pairs(desk.ROUTES) do
    for _, route in ipairs(layout) do
        local a, b = signal_of[route.from], signal_of[route.to]
        local way = scheme.way(a[2], a[3], b[2], b[3], a[4])
        assert(way and #way >= 4 and way[1] == a[2], route.code)
        for index = 3, #way - 3, 2 do assert(bends[way[index] .. " " .. way[index + 1] + 0.0], route.code .. " leaves the track") end
    end
end
local turnback = scheme.way(2660, 1, 2577, 0.5, -1)
assert(#turnback == 8 and turnback[3] == 2662 and turnback[5] == 2590 and turnback[6] == 0.5, "track 1 to the turnback track")
-- All pictures are taken behind the loading screen, a dark one brighter the second time, and none later.
do
    loaded = true
    assert(cameras.start(world, thing({}), function() return true end))
    local copies, copy, moment = 0, paint.copy, 0
    paint.copy = function(...) copies = copies + 1 return copy(...) end
    local function fill()
        copies = 0
        for step = 1, 500 do
            moment = moment + 16
            if cameras.fill(world, context, "", "", moment) then return step end
        end
        error("it never ends")
    end
    local first = fill()
    assert(copies == 16 and first < 90, copies .. " " .. first)
    assert(fill() < first and copies == 8, "when he comes again there are new ones")
    -- By day: darker until it is not nearly white any more, a station that is right stays as it was.
    local ue = require("ghost_unreal")
    local object, light, used = ue.object, {}, {}
    local component
    for _, actor in ipairs(spawned) do if actor.class:find("SceneCapture2D") then component = actor.CaptureComponent2D end end
    component.PostProcessSettings = {}
    ue.object = function(path, ...)
        if not path:find("KismetRenderingLibrary") then return object(path, ...) end
        return {IsValid = function() return true end, ReadRenderTargetPixel = function()
            local bias = component.PostProcessSettings.AutoExposureBias
            used[#used + 1] = bias
            local value = light.day and (bias > 1 and 250 or 100) or light.known and bias < 0 and 150 or 90
            return {R = value, G = value, B = value, A = 255}
        end}
    end
    fill()
    local low = 9
    for _, bias in ipairs(used) do low = math.min(low, bias) end
    assert(#used == 8 * 15 and low == 0.5, #used .. " " .. low)
    light.day, used = true, {}
    fill()
    low = 9
    local last = used[#used]
    for _, bias in ipairs(used) do low = math.min(low, bias) end
    assert(math.abs(low + 0.1) < 0.01 and last <= 1 and #used > 8 * 15 and copies == 8, low .. " " .. #used)
    used, light.day, light.known = {}, false, true
    fill()
    assert(#used == 8 * 15, "it is known now, and a bit over the limit is not worth another step")
    ue.object = object
    ue.object = object
    -- The sun and the air are gone for the pictures only; what was hidden before stays so.
    local sun, moon, dome = thing({bVisible = true}), thing({bVisible = false}), thing({})
    for _, part in ipairs({sun, moon}) do part.SetVisibility = function(self, value) self.bVisible = value self.times = (self.times or 0) + 1 end end
    local all, parts = ue.find_all, ue.components
    ue.find_all = function(class) return class == "Ultra_Dynamic_Sky_C" and {dome} or all(class) end
    ue.components = function(actor, class)
        if actor ~= dome then return parts(actor, class) end
        return class == "DirectionalLightComponent" and {sun, moon} or {}
    end
    cameras.release()
    assert(cameras.start(world, thing({}), function() return true end))
    moment = moment + 16
    cameras.fill(world, context, "", "", moment)
    assert(not sun.bVisible, "no sun under the ground")
    sun.bVisible = true
    fill()
    assert(sun.bVisible and not moon.bVisible and not moon.times and sun.times >= 3)
    cameras.TUNE.live = "always"
    moment = moment + 5000
    cameras.tick(world, context, "", "", moment)
    assert(not sun.bVisible)
    cameras.sky()
    assert(sun.bVisible, "he goes out")
    for _ = 1, 10 do moment = moment + 16 cameras.tick(world, context, "", "", moment) end
    assert(sun.bVisible)
    cameras.TUNE.live = nil
    cameras.fill(world, context, "", "", moment)
    cameras.release()
    assert(sun.bVisible)
    assert(cameras.start(world, thing({}), function() return true end))
    fill()
    ue.find_all, ue.components = all, parts
    copies = 0
    for _ = 1, 1000 do moment = moment + 16 cameras.tick(world, context, "", "", moment) end
    assert(copies == 0, "nothing holds up the game while he works")
    local function watched(live, looks, seconds)
        copies, cameras.TUNE.live = 0, live
        for _ = 1, seconds * 60 do moment = moment + 1000 / 60 cameras.tick(world, context, "", "", moment, looks) end
        return copies
    end
    assert(watched("always", false, 32) >= 15)
    assert(watched("look", false, 60) == 0, "nobody looks")
    local some = watched("look", true, 61)
    assert(some >= 3 and some <= 4, "one in 20 s: " .. some)
    watched("look", false, 30)
    assert(watched("look", true, 0.5) == 0, "only a glance")
    cameras.TUNE.live, paint.copy = nil, copy
    cameras.release()
    loaded = false
    for list in pairs({[spawned] = true, [targets] = true}) do for index = #list, 1, -1 do list[index] = nil end end
end
assert(cameras.TUNE.instead.HR[1] == "MA" and scheme.station("MA"), "the next station takes its television")
assert(cameras.place(context, "NM") == nil, "a station that is not loaded has no camera")
loaded = true
cameras.reset()

-- ---- there and back
local dispatch = require("ghost_dispatch")
local now, eye, turn, payload = 0, nil, {Pitch = 0, Yaw = -90, Roll = 0}, {}
local curtain = require("ghost_curtain")
local function run(frames)
    for _ = 1, frames do
        now = now + 16
        game_clock["Current Time"].Ticks = game_clock["Current Time"].Ticks + 0.016e7
        curtain.tick(now)
        dispatch.tick(world, context, payload, {}, {["1487"] = 5}, eye, turn, false, "me", now, "Metromap_03_23")
        clicks = {}
        assert(not open_target, "a picture was left open")
    end
end
clicks.Multiply = true
run(20)
assert(#spawned == 0 and not dispatch.here() and not dispatch.waiting(), "without the SDK asking for it nothing happens")
-- A player has no key for it. He comes by the tile of the menu, once the map is there.
payload = {dispatch = {folder = STATIC, key = false, orders = true, routes = false}}
clicks.Multiply = true
run(5)
assert(not dispatch.waiting(), "the key is only for trials")
do
    local places, veil, ground = require("ghost_places"), require("ghost_veil"), require("ghost_landing")
    local picked, up, firm, settled = true, true, false, ground.settled
    ground.settled = function() return firm end
    local is_chosen, forget, is_up = places.chosen, places.forget, veil.up
    places.chosen, places.forget, veil.up = function() return picked end, function() picked = false end, function() return up end
    run(5)
    assert(not dispatch.waiting() and picked, "the map is still coming")
    up = false
    dispatch.tick(world, context, payload, {}, {}, eye, turn, false, "me", now, "Another_map")
    assert(not dispatch.waiting() and picked)
    local all = payload
    payload = {}
    run(5)
    assert(picked, "the SDK has not said a word yet")
    payload = all
    run(1)
    assert(picked, "he has no floor yet")
    firm = true
    run(1)
    assert(dispatch.waiting() and not picked and curtain.up(), "in the same frame")
    dispatch.reset()
    curtain.close()
    -- Too late nobody is taken from where he already walks.
    picked, payload = true, {}
    run(1900)
    assert(not picked and not dispatch.waiting())
    places.chosen, places.forget, veil.up, ground.settled = is_chosen, forget, is_up, settled
    payload = all
end
local driven = thing({["isNAI?"] = true, NAI_waiting_for_signal = true})
assert(dispatch.waits(driven) == true)
driven.NAI_waiting_for_signal = false
assert(dispatch.waits(driven) == false and desk.fresh({loco = driven}) == false)
driven["isNAI?"] = false
assert(dispatch.waits(driven) == nil and dispatch.waits(nil) == nil)
payload = {dispatch = {folder = STATIC, key = true, orders = true, routes = true}}
clicks.Multiply = true
run(1)
assert(dispatch.waiting())
for _ = 1, 4000 do if dispatch.waiting() then run(1) end end
assert(dispatch.here() and not dispatch.waiting() and not curtain.up(), "he is there")
assert(math.abs(pawn.at.Y - hall.arrival().point.y) < 1 and context.turn.Yaw == yaw_in)
local lights, solid, shown = 0, 0, 0
for _, actor in ipairs(spawned) do
    if actor.class:find("SpotLight") then
        lights = lights + 1
        assert(actor.SpotLightComponent.IntensityUnits == 1 and actor.SpotLightComponent.Intensity > 0 and actor.turn)
    end
    for _, part in ipairs(actor.parts) do
        for _, section in pairs(part.sections) do
            if section.solid then solid = solid + 1 assert(not part.visible and part.CollisionProfileName == "BlockAll") else shown = shown + 1 end
        end
    end
end
local ways = require("ghost_dispatch_house_plan")
assert(lights == #plan.lights + #ways.entrance + #ways.stairs and solid == 3 and shown == 21 + 12 + 10 + #plan.monitors, "lights " .. lights .. " solid " .. solid .. " shown " .. shown)
run(200)
for index, target in ipairs(targets) do assert(target.count > 0, "never painted " .. index) end
assert(desk.seat == nil, "he only stands at the door")
local filming
for _, actor in ipairs(spawned) do if actor.class:find("SceneCapture2D") then filming = actor end end
local taken = filming.CaptureComponent2D.shots
run(400)
for _, one in ipairs(plan.televisions) do
    local point, from = hall.place(one), hall.place({x = 0, y = -365, z = 125})
    local x, y, z = point.x - from.x, point.y - from.y, point.z - from.z
    local long = math.sqrt(x * x + y * y + z * z)
    assert(hall.at_televisions(from, {x = x / long, y = y / long, z = z / long}))
    assert(not hall.at_televisions(from, {x = -x / long, y = -y / long, z = z / long}))
end
assert(#plan.televisions == 8)
assert(taken == 32 and filming.CaptureComponent2D.shots == taken, "all pictures behind the loading screen, none later: " .. taken)
-- He goes to the desk, sits down and points at the main monitor.
pawn.at = near_seat()
run(5)
assert(desk.seat == nil, "standing near is not sitting")
payload.dispatch.desk = {by = "eva", name = "Eva", modes = {"NM"}, routes = {}, holds = {}}
run(1)
clicks.E = true
run(1)
assert(desk.seat == nil and desk.other == "Eva" and desk.mode("NM") == "hand" and dispatch.export() == "", "the desk is taken")
payload.dispatch.desk = nil
run(1)
assert(desk.other == nil and desk.mode("NM") == "auto")
clicks.E = true
run(1)
assert(dispatch.export() == ',"dispatch":{"modes":[],"routes":{},"holds":[]}')
-- She was faster by a moment, so he gets up again; the word about himself changes nothing.
payload.dispatch.desk = {by = "eva", name = "Eva", modes = {}, routes = {}, holds = {}}
run(1)
assert(desk.seat == nil and pawn.IsSitting == false and not pawn.CharacterMovement.off)
payload.dispatch.desk = {by = "me", name = "Me", modes = {}, routes = {}, holds = {}}
run(1)
pawn.at = near_seat()
clicks.E = true
run(1)
-- What the drivers say reaches the desk, each word once.
payload.room = {radio = {channel = "A", messages = {{id = 5, name = "Eva", text = "Stojím", time = "16:05"}, {id = 6, name = "Me", text = "Ano", own = true}, {id = 7, name = "Dispečink", text = "Ne", dispatcher = true}}}}
run(100)
assert(#desk.calls == 1 and desk.calls[1].from == "Eva" and desk.calls[1].at == 16 * 3600 + 300)
payload.room = {radio = {channel = "B", messages = {{id = 9, name = "Eva", text = "Brno"}}}}
run(100)
assert(#desk.calls == 1, "Brno is not heard here")
assert(desk.seat == "me" and pawn.IsSitting == true and pawn.CharacterMovement.off and math.abs(pawn.at.X - hall.seat().x) < 0.01)
run(40)
assert(math.abs(pawn.at.Z + camera.RelativeLocation.Z - hall.ORIGIN.z - hall.EYE_CM) < 0.5, "his eyes are lower")
eye = {x = pawn.at.X, y = pawn.at.Y, z = hall.ORIGIN.z + hall.EYE_CM}
local main
for _, monitor in ipairs(plan.monitors) do if monitor.name == "main" then main = monitor end end
local glass = hall.place({x = main.at[1], y = main.at[2], z = main.at[3]})
local x, y, z = glass.x - eye.x, glass.y - eye.y, glass.z - eye.z
turn = {Pitch = math.deg(math.atan(z, math.sqrt(x * x + y * y))), Yaw = math.deg(math.atan(y, x)), Roll = 0}
clicks.LeftMouseButton = true
run(1)
assert(window.opened() and context.bShowMouseCursor and context.ignored == 1 and modes[#modes] == "both" and window.shows("main"))
desk.station = "SR"
run(300)
local of, take = screens.main(dispatch.state), nil
for _, area in ipairs(of.areas) do if area.what.do_ == "take" then take = area end end
local function click_at(name, u, v)
    for _, one in ipairs(window.layout(view.X, view.Y, name).pictures) do
        if one.name == name then mouse_at = {X = one.x + one.w * u, Y = one.y + one.h * v} end
    end
    clicks.LeftMouseButton = true
    run(1)
end
click_at("main", (take.x + 20) / 1600, (take.y + 20) / 1200)
assert(dispatch.export() == ',"dispatch":{"modes":["SR"],"routes":{},"holds":[]}')
-- A train in the scheme: its number and itself, and what it is stands beside it.
do
    local shown = screens.main(dispatch.state)
    local own, found = {id = "t", kind = "game", number = 7, s = 4000, lane = 0, low = 3950, high = 4050, way = -1, track = {3950, 0, 4050, 0}, runs = {}}, 0
    local got = watch.get
    watch.get = function(id) if id == "t" then return own end return got(id) end
    local picture = screens.main({clock = 50000, trains = {own}, sections = {}, signals = {}})
    for _, area in ipairs(picture.areas) do
        if area.what.do_ == "train" then
            for _, y in ipairs({area.y + 5, area.y + area.h - 5}) do
                desk.train = nil
                assert(screens.click(picture, area.x + area.w / 2, y, 0) and desk.train == "t")
                found = found + 1
            end
        end
    end
    assert(found >= 2)
    local told = false
    for _, item in ipairs(screens.main({clock = 50000, trains = {own}, sections = {}, signals = {}}).live) do told = told or item.text and item.text:find("Vlak 07", 1, true) end
    assert(told, "the chosen train is described")
    desk.train, watch.get = nil, got
end
assert(desk.mode("SR") == "hand", "a click in the window is a click on the button")
mouse_at = {X = view.X * 4.5 / 6, Y = 10}
clicks.LeftMouseButton = true
run(1)
assert(window.shows("graph") and not window.shows("main") and context.ignored == 1)
clicks.E = true
run(1)
assert(not window.opened() and not context.bShowMouseCursor and context.ignored == 0 and modes[#modes] == "game" and desk.seat == "me", "first the window, then the chair")
clicks.E = true
run(1)
assert(desk.seat == nil and pawn.IsSitting == false and not pawn.CharacterMovement.off and camera.RelativeLocation.Z == 60)
-- The game opens a menu and takes the mouse: the window gives way.
clicks.E = true
run(1)
clicks.LeftMouseButton = true
run(1)
assert(window.opened())
context.bShowMouseCursor = false
run(1)
assert(not window.opened() and context.ignored == 0)
-- Escape closes only the window; the game does not get the key until it is up again.
do
    local map_keys = require("ghost_map_keys")
    local take, give, takes, gives = map_keys.take, map_keys.give_back, 0, 0
    map_keys.take, map_keys.give_back = function() takes = takes + 1 end, function() gives = gives + 1 end
    run(1)
    takes, gives = 0, 0
    clicks.LeftMouseButton = true
    run(3)
    assert(window.opened() and takes >= 2 and gives == 0)
    clicks.Escape, down.Escape = true, true
    run(3)
    assert(not window.opened() and desk.seat == "me" and gives == 0, "still held")
    down.Escape = nil
    run(2)
    assert(gives == 1, "given back once")
    map_keys.take, map_keys.give_back = take, give
end
-- What he says goes into the radio.
do
    local radio = require("ghost_radio")
    local send, said, early = radio.send, {}, true
    radio.send = function(text, item) if early then early = false return false end said[#said + 1] = text .. "|" .. item.hall return true end
    desk.answer(1)
    assert(desk.reply({hall = "understood", who = "Eva"}))
    run(120)
    assert(#said == 1 and said[1] == "Eva, rozumím. Konec.|understood", "said once, when the radio is free")
    radio.send = send
end
-- E at the radio on the desk opens it, elsewhere he gets up; without a room there is nobody to speak to.
do
    local radio = require("ghost_radio")
    local before, room, at_radio, opened = radio.desk, payload.room, hall.at_radio, nil
    hall.at_radio = function() return true end
    radio.desk = function(_, _, _, menu) opened = menu return true end
    payload.room = nil
    clicks.E = true
    run(2)
    assert(not opened and desk.seat == "me", "alone it is silent, and he stays")
    payload.room = {radio = {channel = "A", messages = {}, chat = false}}
    clicks.E = true
    run(2)
    assert(not opened and desk.seat == "me", "the room has its chat off")
    payload.room.radio.chat = true
    clicks.E = true
    run(2)
    assert(opened and desk.seat == "me" and opened.alive() and #opened.presets >= 3)
    for _, text in ipairs(opened.presets) do assert(utf8.len(text) <= 120, "too long for the radio") end
    hall.at_radio, radio.desk, payload.room = at_radio, before, room
    -- Where it stands: seen from the chair at its box and its microphone.
    local seat = plan.seat
    local eye = hall.place({x = seat.x, y = seat.y, z = hall.EYE_CM})
    local function towards(p)
        local to = hall.place(p)
        local x, y, z = to.x - eye.x, to.y - eye.y, to.z - eye.z
        local long = math.sqrt(x * x + y * y + z * z)
        return {x = x / long, y = y / long, z = z / long}
    end
    assert(#plan.radio == 2)
    for _, ball in ipairs(plan.radio) do
        assert(hall.at_radio(eye, towards(ball)))
        local w = towards(ball)
        assert(not hall.at_radio(eye, {x = -w.x, y = -w.y, z = -w.z}), "behind his back")
    end
end
-- And back, right from the chair: everything goes, the desk too.
clicks.Multiply = true
run(1)
for _ = 1, 1000 do if dispatch.waiting() then run(1) end end
assert(not dispatch.here() and pawn.at.X == 100 and context.turn.Yaw == 30 and camera.RelativeLocation.Z == 60 and pawn.IsSitting == false and desk.seat == nil)
run(2)
for _, actor in ipairs(spawned) do assert(actor.gone, "something of the hall stayed") end
for _, target in ipairs(targets) do assert(target.gone, "a picture stayed") end
-- By the door he comes to the stairs, and the key leads him back from there too.
clicks.Multiply = true
run(1)
for _ = 1, 4000 do if dispatch.waiting() then run(1) end end
local arrival = hall.arrival().point
assert(dispatch.here() and not hall.at_door(arrival) and not hall.at_door(hall.place({x = 0, y = -365, z = 95})))
do
    local by = hall.place({x = 0, y = 600, z = 95})
    pawn.at = {X = by.x, Y = by.y, Z = by.z}
end
clicks.E = true
run(1)
assert(dispatch.waiting() and desk.seat == nil)
for _ = 1, 1000 do if dispatch.waiting() then run(1) end end
assert(dispatch.here() and require("ghost_dispatch_house").where() == "stairs", "behind the door there are the stairs")
clicks.Multiply = true
run(1)
for _ = 1, 1000 do if dispatch.waiting() then run(1) end end
assert(not dispatch.here() and pawn.at.X == 100)
-- A hall that cannot be made leaves him where he was.
payload.dispatch.folder = STATIC .. "nowhere/"
clicks.Multiply = true
run(1)
for _ = 1, 200 do if dispatch.waiting() then run(1) end end
assert(not dispatch.here() and not curtain.up() and pawn.at.X == 100)
payload.dispatch.folder = STATIC
do
    -- The loading screen is given up on the way: he gets where he was going all the same, both ways.
    local places = require("ghost_dispatch_house")
    local function go(cut)
        clicks.Multiply = true
        run(1)
        local frames = 0
        while dispatch.waiting() do
            frames = frames + 1
            assert(frames < 3000, "he waits for ever")
            if frames == cut then curtain.close() end
            run(1)
            if frames == cut and dispatch.waiting() then assert(curtain.up(), "in the same frame again") end
        end
        assert(not curtain.up())
        return frames
    end
    local long = go(0)
    assert(dispatch.here())
    local back = go(0)
    assert(not dispatch.here() and long > 60 and back > 10, long .. " " .. back)
    for _, part in ipairs({0.02, 0.2, 0.4, 0.6, 0.8, 0.95}) do
        go(math.max(1, math.floor(long * part)))
        assert(dispatch.here() and places.where() == "hall", part)
        go(math.max(1, math.floor(back * part)))
        assert(not dispatch.here() and places.where() == "out" and pawn.at.X == 100, part)
    end
    -- Something goes wrong while the pictures are taken: he is back, and the sun with him.
    local fill, sky, suns = cameras.fill, cameras.sky, 0
    cameras.fill = function() error("a picture") end
    cameras.sky = function() suns = suns + 1 return sky() end
    go(0)
    assert(not dispatch.here() and places.where() == "out" and pawn.at.X == 100 and suns > 0)
    cameras.fill, cameras.sky = fill, sky
end
-- The SDK ends while he is there: he goes home by himself.
clicks.Multiply = true
run(1)
for _ = 1, 4000 do if dispatch.waiting() then run(1) end end
assert(dispatch.here())
do
    -- Ten seconds after the SDK wrote its last word, however long main.lua goes on with an old one.
    local wall, real = 5000, os.time
    os.time = function() return wall end
    payload.generated_ms = wall * 1000
    local old = payload
    local function seconds(count) for _ = 1, count do run(62) wall = wall + 1 end end
    seconds(9)
    assert(dispatch.here() and not dispatch.waiting(), "still the old one")
    payload = {dispatch = old.dispatch, generated_ms = wall * 1000}
    old = payload
    seconds(4)
    payload = {}
    seconds(5)
    assert(dispatch.here() and not dispatch.waiting(), "a short gap sends nobody home")
    payload = {dispatch = old.dispatch, generated_ms = wall * 1000}
    run(1)
    -- The game itself stood still for long, and then the first message comes a moment later.
    wall, now, payload = wall + 30, now + 30000, {}
    run(60)
    assert(dispatch.here() and not dispatch.waiting(), "the game has not even looked")
    payload = {dispatch = old.dispatch, generated_ms = wall * 1000}
    seconds(1)
    assert(dispatch.here() and not dispatch.waiting())
    seconds(8)
    assert(not dispatch.waiting())
    seconds(2)
    assert(dispatch.waiting() or not dispatch.here(), "the old message is held on to, but the SDK is gone")
    os.time, payload = real, {}
end
for _ = 1, 1000 do if dispatch.waiting() then run(1) end end
assert(not dispatch.here() and pawn.at.X == 100)
-- So does the end of the mod.
payload = {dispatch = {folder = STATIC, key = true}}
clicks.Multiply = true
run(1)
for _ = 1, 4000 do if dispatch.waiting() then run(1) end end
assert(dispatch.here() and desk.able == false)
dispatch.release()
assert(not dispatch.here() and pawn.at.X == 100)
for _, actor in ipairs(spawned) do assert(actor.gone) end

-- ---- by the doors of the house
do
    local house, hold = require("ghost_dispatch_house"), require("ghost_dispatch_hold")
    local POSE, kit = house.POSE, require("ghost_dispatch_kit")
    local function stand_at(x, y, z, yaw)
        local p = kit.place(POSE, {x = x, y = y, z = z + 95})
        pawn.at, context.turn = {X = p.x, Y = p.y, Z = p.z}, {Pitch = 0, Yaw = POSE.yaw + yaw, Roll = 0}
        turn = context.turn
    end
    local function local_of() return kit.within(POSE, {x = pawn.at.X, y = pawn.at.Y, z = pawn.at.Z}) end
    local first = #spawned
    -- As in the game: the package of a streamed part is named otherwise than the world in it.
    local PART = "/Temp/Game/GEN3/MAP/DH_koleje_LevelInstance_f60caec2974cadf3_1"
    local HOUSE = ":PersistentLevel.StaticMeshActor_UAID_50EBF6563FB5AEC002_2142938936"
    local shell = StaticFindObject(PART .. ".DH_koleje" .. HOUSE)
    local lookup, asked, there, loaded = StaticFindObject, 0, false, false
    StaticFindObject = function(path)
        if not path:find(HOUSE, 1, true) then return lookup(path) end
        asked = asked + 1
        return there and path == PART .. ".DH_koleje" .. HOUSE and shell or nil
    end
    local function streamed(package, on) return {GetWorldAssetPackageFName = function() return {ToString = function() return package end} end, IsLevelLoaded = on} end
    world.StreamingLevels = {streamed("/Temp/Game/GEN3/MAP/STARO_LevelInstance_1_1", function() return true end), streamed("/Temp/Game/GEN3/MAP/DH_koleje_2_LevelInstance_1_1", function() return true end),
        streamed(PART, function() return loaded end)}
    shell.SetActorHiddenInGame, shell.SetActorEnableCollision = function(self, on) self.hidden = on end, function(self, on) self.bumps = on end
    local sky = thing({["Sun Light Intensity"] = 2, ["Moon Light Intensity"] = 0.05, ["Sky Light Intensity"] = 0.5})
    local find = FindFirstOf
    FindFirstOf = function(class) if class == "Ultra_Dynamic_Sky_C" then return sky end return find(class) end
    local function lit(on) return sky["Sun Light Intensity"] == (on and 2 or 0) and sky["Moon Light Intensity"] == (on and 0.05 or 0) and sky["Sky Light Intensity"] == (on and 0.5 or 0) end
    payload = {dispatch = {folder = STATIC, key = true, orders = true}}
    stand_at(-3000, 877, 0, 0)
    run(400)
    assert(asked == 0 and #spawned == first, "nothing is searched before the part is there")
    loaded = true
    run(3000)
    assert(asked >= 3 and asked <= 7 and #spawned == first, "rarer and rarer when it is missing")
    there = true
    run(1100)
    local found = asked
    run(400)
    assert(asked == found, "once found it is not searched again")
    assert(#spawned > first and not dispatch.here() and not dispatch.waiting(), "the entrance is made while he walks there")
    local entrance = spawned[first + 1]
    -- With his back to the door nothing happens.
    stand_at(-450, 877, 54, 180)
    clicks.E = true
    run(2)
    assert(not dispatch.waiting())
    context.bShowMouseCursor = true
    stand_at(-450, 877, 54, 5)
    clicks.E = true
    run(2)
    assert(not dispatch.waiting(), "a menu has the key")
    context.bShowMouseCursor = false
    clicks.E = true
    run(2)
    assert(dispatch.waiting())
    for _ = 1, 6000 do if dispatch.waiting() then run(1) end end
    assert(dispatch.here() and house.where() == "stairs" and not curtain.up() and shell.hidden and shell.bumps == false and lit(false) and entrance.hidden)
    local p = local_of()
    assert(math.abs(p.x + 205) < 1 and math.abs(p.y - 877) < 1)
    assert(dispatch.safe() and desk.seat == nil)
    -- Up the stairs to the hall, to the terrace and back.
    local function through(to)
        clicks.E = true
        run(1)
        assert(dispatch.waiting() and pawn.CharacterMovement.off, "to " .. to)
        for _ = 1, 400 do if dispatch.waiting() then run(1) end end
        assert(house.where() == to and not pawn.CharacterMovement.off)
        assert((to == "out") == not shell.hidden and shell.bumps == (to == "out") and lit(to == "out") and (entrance.gone or entrance.hidden == (to ~= "out")))
        run(3)
    end
    stand_at(1235, 170, 640, 180)
    through("hall")
    assert(hall.inside({x = pawn.at.X, y = pawn.at.Y, z = pawn.at.Z}))
    local door = hall.terrace_way(620, 76 + 95)
    pawn.at = {X = door.x, Y = door.y, Z = door.z}
    through("out")
    p = local_of()
    assert(math.abs(p.x - 490) < 1 and p.y < -500 and p.z > 716 and dispatch.here() == false and dispatch.safe() == nil and house.on_terrace(kit.place(POSE, p)))
    run(200)
    assert(dispatch.here() == false and not dispatch.waiting(), "he may stay there")
    stand_at(490, -500, 716, 90)
    through("hall")
    assert(not hall.at_door({x = pawn.at.X, y = pawn.at.Y, z = pawn.at.Z}), "he does not stand in the door")
    door = hall.place({x = 0, y = 600, z = 95})
    pawn.at = {X = door.x, Y = door.y, Z = door.z}
    through("stairs")
    stand_at(-220, 877, 54, 180)
    through("out")
    assert(not dispatch.here())
    -- The hall waits for a while, so in again without the loading screen; far away it goes.
    stand_at(-450, 877, 54, 0)
    through("stairs")
    stand_at(-220, 877, 54, 180)
    through("out")
    stand_at(-9000, 877, 0, 180)
    run(5)
    local left = 0
    for index = first + 1, #spawned do if not spawned[index].gone then left = left + 1 end end
    assert(left > 0 and left < 20, "only the entrance stays: " .. left)
    stand_at(-30000, 877, 0, 180)
    run(5)
    for index = first + 1, #spawned do assert(spawned[index].gone, "something of the house stayed") end
    -- The SDK ends while he is on the terrace: down to the outside door, not into the air.
    stand_at(-3000, 877, 0, 0)
    run(400)
    stand_at(-450, 877, 54, 5)
    clicks.E = true
    run(2)
    for _ = 1, 6000 do if dispatch.waiting() then run(1) end end
    stand_at(1235, 170, 640, 180)
    through("hall")
    door = hall.terrace_way(620, 76 + 95)
    pawn.at = {X = door.x, Y = door.y, Z = door.z}
    through("out")
    dispatch.release()
    p = local_of()
    assert(math.abs(p.x + 425) < 1 and p.z < 200 and not shell.hidden and shell.bumps and lit(true))
    for index = first + 1, #spawned do assert(spawned[index].gone) end
    FindFirstOf = find

    -- ---- a held train
    local function new_signal(id, state, turnback)
        return thing({ID = id, State = state, new_state_to_navest = function(self, to) if not self.stubborn then self.State = to end end, set_state_to_lights = function(self) self.lamps = self.State end})
    end
    local flora, twin_a, twin_b, turnback = new_signal(1495, 1), new_signal(1499, 1), new_signal(1499, 1), new_signal(4528, 1)
    local where = {x = 1494}
    local function box(value) return {get = function() return value end} end
    local manager = thing({useky = {ForEach = function(_, call) for name, section in pairs(where) do call(box(name), box(section)) end end}})
    local all, one = FindAllOf, FindFirstOf
    FindAllOf = function(class) if class:find("navestidlo") then return {flora, twin_a, twin_b, turnback} end return {} end
    FindFirstOf = function(class) if class == "lokalizator_manager_C" then return manager end return one(class) end
    local clock_of, passed = os.clock, 0
    os.clock = function() return clock_of() + passed end
    local moment = 0
    local function look(wanted, decides) moment = moment + 300 hold.tick(wanted, decides, moment) end
    hold.reset()
    look({"1495", "1499", "4528"}, true)
    assert(flora.State == 5 and twin_a.State == 1 and twin_b.State == 1 and turnback.State == 1, "only what is sure")
    flora.State = 4                                   -- the game opens it by itself
    look({"1495"}, true)
    assert(flora.State == 5)
    look(nil, true)
    assert(flora.State == 4, "as the game wanted it")
    flora.State = 5                                   -- the room still had it closed for a new administrator
    look(nil, true)
    assert(flora.State == 4)
    passed = 40
    look(nil, true)
    flora.State = 5
    look(nil, true)
    assert(flora.State == 5, "later it is no longer our business")
    -- While he holds it, the game does not look by itself whether the track is free: see ghost_bar.lua.
    flora.additional_timeout_check_ID, flora.State = 0, 1
    manager.LOK_begin_report = function(_, section, train) where[train] = section end
    manager.LOK_unregister_train = function(_, train) where[train] = nil end
    look({"1495"}, true)
    look({"1495"}, true)
    assert(flora.State == 5 and where["MP.bar"] == flora.additional_timeout_check_ID, "it asks about a section that is taken")
    look(nil, true)
    assert(flora.State == 1 and flora.additional_timeout_check_ID == 0 and where["MP.bar"] == nil, "and then again about its own")
    look({"1495"}, true)
    look({"1495"}, true)
    hold.release()
    assert(flora.additional_timeout_check_ID == 0 and where["MP.bar"] == nil, "also when the SDK ends")
    flora.additional_timeout_check_ID = nil
    look(nil, true)
    -- The one who decides leaves with the train held: the next one lets it go.
    flora.State = 1
    look({"1495"}, false)
    assert(flora.State == 1, "a guest changes nothing")
    flora.State = 5
    look(nil, false)
    assert(flora.State == 5)
    look(nil, true)
    assert(flora.State == 1)
    -- A train behind it: the game knows better.
    passed = passed + 40
    look(nil, true)
    look({"1495"}, true)
    where.x, flora.stubborn = 1495, true
    assert(flora.State == 5)
    look({"1495"}, true)
    look(nil, true)
    assert(flora.State == 5)
    -- It stays red behind him however long he is there, and then it opens for the next one.
    flora.stubborn, passed = nil, passed + 120
    look(nil, true)
    assert(flora.State == 5, "he is still behind it")
    where.x = 1496
    look(nil, true)
    assert(flora.State == 4, "nobody waits there for ever")
    -- The same while the desk still wants it: it must not fall to Stop again for the next train.
    passed, where.x, flora.State = passed + 40, 1494, 1
    look(nil, true)
    look({"1495"}, true)
    where.x = 1495
    look({"1495"}, true)
    where.x = 1497
    look({"1495"}, true)
    look({"1495"}, true)
    assert(flora.State == 1)
    look(nil, true)
    -- Another train is still before him when he is to be held: that one is not meant.
    where.x, flora.State = 1495, 5
    look({"1495"}, true)
    where.x, flora.State = 1497, 4
    look({"1495"}, true)
    assert(flora.State == 5)
    look(nil, true)
    passed, flora.State = passed + 40, 1
    look(nil, true)
    -- Who does not decide remembers it too: he may have to finish it.
    where.x = 1494
    look({"1495"}, false)
    where.x, flora.State = 1495, 5
    look(nil, false)
    passed = passed + 100
    look(nil, false)
    look(nil, true)
    assert(flora.State == 5)
    where.x = 1494
    look(nil, true)
    assert(flora.State == 1)
    -- Forgotten for ten minutes.
    passed, where.x, flora.State, flora.stubborn = passed + 40, 1494, 1, nil
    look(nil, true)
    look({"1495"}, true)
    assert(flora.State == 5)
    passed = passed + 601
    look({"1495"}, true)
    assert(flora.State == 1)
    look({"1495"}, true)
    assert(flora.State == 1, "not again")
    look(nil, true)
    look({"1495"}, true)
    assert(flora.State == 5)
    hold.release()
    assert(flora.State == 1, "the mod ends")
    -- A player who rides to it already is let through; it falls only once he stands.
    hold.reset()
    local rides = true
    local function guarded(wanted) moment = moment + 300 hold.tick(wanted, true, moment, function(id) return id == 1495 and rides end) end
    flora.State = 1
    guarded({"1495"})
    assert(flora.State == 1)
    rides = false
    guarded({"1495"})
    assert(flora.State == 5)
    rides, flora.State = true, 4
    guarded({"1495"})
    assert(flora.State == 5, "once closed it stays so")
    guarded(nil)
    hold.reset()
    os.clock, FindAllOf, FindFirstOf = clock_of, all, one
end

-- ---- what the driver sees of it: red in the signal, 0 on his ARS
do
    local hold, stop, ars = require("ghost_dispatch_hold"), require("ghost_dispatch_stop"), require("ghost_ars")
    local own, moving, scheme = require("ghost_own"), require("ghost_map_trains"), require("ghost_dispatch_scheme")
    local all, one, place, about = FindAllOf, FindFirstOf, moving.place, moving.about
    local function lamp(z, color)
        return thing({Intensity = 0, LightColor = color, z = z, seen = true, IsVisible = function(self) return self.seen end,
            K2_GetComponentLocation = function(self) return {X = 0, Y = 0, Z = self.z} end,
            SetIntensity = function(self, value) self.Intensity = value end,
            SetLightColor = function(self, tone, bytes)
                assert(bytes == true and tone.A == 1)
                self.LightColor = {R = math.floor(tone.R * 255 + 0.5), G = math.floor(tone.G * 255 + 0.5), B = math.floor(tone.B * 255 + 0.5)}
            end})
    end
    local rule = {{zelena = true}, {zelena = true, zluta = true}, {zluta = true}, {zelena = true, zluta = true}, {cervena = true}, {zluta = true}}
    -- As measured in the game: every signal lights its red at Stop, but on a permissive one it is hidden.
    local function new_signal(id, bare)
        local item = thing({ID = id, State = 1, default_intensity_on = 80, zelena = lamp(50, {R = 0, G = 255, B = 60}), zluta = lamp(30, {R = 255, G = 190, B = 0}),
            cervena = lamp(8, {R = 255, G = 10, B = 5})})
        item.cervena.seen = not bare
        item.set_state_to_lights = function(self)
            for _, name in ipairs({"zelena", "zluta", "cervena"}) do self[name].Intensity = rule[self.State] and rule[self.State][name] and 80 or 0 end
        end
        item.new_state_to_navest = function(self, to) self.State = to self:set_state_to_lights() end
        item:set_state_to_lights()
        return item
    end
    -- 1492 and 1493 are permissive, 1494 is not.
    local plain, hidden, whole = new_signal(1492, true), new_signal(1493, true), new_signal(1494)
    local manager = thing({useky = {ForEach = function(_, call) call({get = function() return "x" end}, {get = function() return 1400 end}) end}})
    local calls = {}
    local function car(s) return thing({s = s, train = thing({K2_GetComponentLocation = function(self) return {X = self.car.s, Y = 0, Z = 0} end,
        K2_GetComponentRotation = function() return {Pitch = 0, Yaw = 0, Roll = 0} end})}) end
    local cars = {}
    for index = 0, 4 do cars[index + 1] = car(2735 - index * 17) cars[index + 1].train.car = cars[index + 1] end
    local front, rear = cars[1], cars[5]
    for _, cab in ipairs({front, rear}) do
        cab.speedLIMIT, cab.Speed, cab.last_blink_speed, cab.ARSwarning = 60, 0, 40, false
        cab.ARS_blinking = thing({IsPlaying = function() return cab.blinks == true end})
        cab.speedLimitChange = function(self, value) self.speedLIMIT = value end
        cab.ARS_lights = function(self) self.panel = self.speedLIMIT end
        cab["stop ARS blink"] = function(self) self.blinks = false end
        cab["Predvest Start Speed Blinking"] = function(self, value) self.blinks, self.told = true, value end
        cab.Loco = cab
    end
    for _, item in ipairs(cars) do item.Loco = item.Loco or front end
    local signals = {plain, hidden, whole}
    FindAllOf = function(class) if class:find("navestidlo") then return signals elseif class == "BP_train_master_BASE_C" then return cars end return {} end
    FindFirstOf = function(class) if class == "lokalizator_manager_C" then return manager end return one(class) end
    -- The place on the map: the first track along the line, by the metres of the line.
    moving.place = function(point) local x, y = scheme.point(point.x, 1) return x, y end
    local context, moment, config = thing({Pawn = front}), 0, {ars_limits = true}
    own.reset() ars.reset() hold.reset() stop.reset()
    front.Loco, rear.Loco = front, front
    local closed = {}
    local function look(wanted, times)
        for _ = 1, times or 1 do
            moment = moment + 300
            ars.tick(context, config, moment)
            hold.tick(wanted, true, moment)
            stop.tick(context, wanted, moment, function() return closed end)
        end
    end
    -- ---- the lamps
    look({"1492", "1493", "1494"}, 2)
    assert(plain.zluta.Intensity == 0 and plain.State == 5, "the lamps of the game first")
    look({"1492", "1493", "1494"}, 4)
    for _, signal in ipairs({plain, hidden}) do
        local tone = signal.zluta.LightColor
        assert(signal.zluta.Intensity == 80 and tone.R == 255 and tone.G == 10 and tone.B == 5, "red in the yellow lamp")
        assert(not signal.cervena.seen, "nothing shines where there is no glass")
    end
    assert(whole.cervena.Intensity == 80 and whole.zluta.Intensity == 0 and whole.zluta.LightColor.G == 190, "it has a red of its own")
    plain.zluta.Intensity = 20
    look({"1492", "1493", "1494"})
    assert(plain.zluta.Intensity == 80)
    look(nil, 3)
    for _, signal in ipairs(signals) do
        assert(signal.State == 1 and signal.zelena.Intensity == 80 and signal.zluta.Intensity == 0 and signal.cervena.Intensity == 0 and signal.zluta.LightColor.G == 190)
    end
    -- ---- the cab
    assert(front.speedLIMIT == 60, "given back")
    front.blinks = true
    look({"1492"}, 2)
    assert(front.speedLIMIT == 0 and front.panel == 0 and front.blinks == false and rear.speedLIMIT == 60)
    look(nil, 2)
    assert(front.speedLIMIT == 60 and front.panel == 60 and front.blinks and front.told == 40)
    front.blinks = false
    -- He rides already, or stands beyond the signal, or before another one.
    front.Speed = 200
    look({"1492"}, 3)
    assert(front.speedLIMIT == 60 and plain.State == 5)
    front.Speed = 0
    look({"1492"})
    assert(front.speedLIMIT == 0, "once he stands")
    look(nil, 2)
    for _, item in ipairs(cars) do item.s = item.s + 60 end
    look({"1492"}, 3)
    assert(front.speedLIMIT == 60)
    look(nil, 2)
    for _, item in ipairs(cars) do item.s = item.s - 60 end
    look({"1494"}, 3)
    assert(front.speedLIMIT == 60)
    look(nil, 2)
    -- The other cab looks the other way, and the one he has left must not brake it.
    look({"1492"}, 2)
    assert(front.speedLIMIT == 0)
    context.Pawn = rear
    look({"1492"}, 3)
    assert(front.speedLIMIT == 60 and rear.speedLIMIT == 60)
    context.Pawn = front
    look({"1492"}, 2)
    assert(front.speedLIMIT == 0)
    -- The game gives another limit itself: that one counts.
    front.speedLIMIT = 40
    look(nil, 3)
    assert(front.speedLIMIT == 40)
    front.speedLIMIT = 60
    -- The limits are switched off meanwhile, and on again.
    look({"1492"}, 2)
    config = {ars_limits = false}
    look({"1492"}, 2)
    assert(front.speedLIMIT > 999)
    look(nil, 2)
    config = {ars_limits = true}
    look(nil, 2)
    assert(front.speedLIMIT == 60, tostring(front.speedLIMIT))
    config = {ars_limits = false}
    look({"1492"}, 3)
    assert(front.speedLIMIT > 999, "without the limits nothing brakes him")
    config = {ars_limits = true}
    look(nil, 3)
    assert(front.speedLIMIT == 60)
    -- The game takes 0 for a speed that is too high, although he stands.
    look({"1492"}, 2)
    front.ARSwarning = true
    look({"1492"}, 3)
    assert(front.speedLIMIT == 60)
    front.ARSwarning = false
    look(nil, 2)
    -- The signal does not open after he was let go: 0 stays for who stands before it, and goes when he is away.
    look({"1492"}, 6)
    plain.new_state_to_navest = function() end
    hold.reset()
    look(nil, 60)
    assert(front.speedLIMIT == 0 and plain.zluta.Intensity == 80)
    for _, item in ipairs(cars) do item.s = item.s + 60 end
    look(nil, 2)
    assert(front.speedLIMIT == 60)
    for _, item in ipairs(cars) do item.s = item.s - 60 end
    -- The mod ends with a train held.
    look({"1492"}, 6)
    assert(front.speedLIMIT == 0)
    stop.release()
    assert(front.speedLIMIT == 60 and plain.zluta.LightColor.G == 190)
    -- ---- the signals this SDK has closed for a turnback
    local function is_red(signal) local tone = signal.zluta.LightColor return signal.zluta.Intensity == 80 and tone.R == 255 and tone.G == 10 and tone.B == 5 end
    local function is_own(signal) local tone = signal.zluta.LightColor return tone.R == 255 and tone.G == 190 and tone.B == 0 end
    local guard, own_red, stray = new_signal(1499, true), new_signal(1500), new_signal(1498, true)
    signals = {guard, own_red, stray}
    hold.reset() stop.reset()
    for _, signal in ipairs(signals) do signal:new_state_to_navest(5) end
    closed = {guard, own_red}
    look(nil)
    assert(not is_red(guard), "the lamps of the game first")
    look(nil, 5)
    assert(is_red(guard) and not guard.cervena.seen)
    assert(own_red.cervena.Intensity == 80 and own_red.zluta.Intensity == 0 and is_own(own_red), "it has a red of its own")
    assert(stray.zluta.Intensity == 0 and is_own(stray), "nobody of us has closed it")
    assert(front.speedLIMIT == 60, "the game has already told him of the Stop ahead")
    -- The turn is over, but the signal opens only later: it is red until then.
    closed = {}
    look(nil, 5)
    assert(is_red(guard))
    guard:new_state_to_navest(4)
    look(nil)
    assert(is_own(guard) and guard.zluta.Intensity == 80 and guard.zelena.Intensity == 80)
    guard:new_state_to_navest(1)
    look(nil, 2)
    assert(guard.zluta.Intensity == 0 and is_own(guard))
    -- The game shows something else on it although it is ours: that counts.
    closed = {guard}
    guard:new_state_to_navest(5)
    look(nil, 5)
    assert(is_red(guard))
    guard:new_state_to_navest(6)
    look(nil, 5)
    assert(is_own(guard) and guard.zluta.Intensity == 80)
    guard:new_state_to_navest(5)
    look(nil, 5)
    assert(is_red(guard), "and once more")
    guard:new_state_to_navest(1)
    closed = {}
    look(nil, 2)
    -- Held by the dispatcher and closed for a turnback at once, let go in either order.
    local both = new_signal(1492, true)
    signals = {both}
    for _, first in ipairs({"hold", "turn"}) do
        hold.reset()
        if first == "hold" then look({"1492"}, 6) closed = {both} else both:new_state_to_navest(5) closed = {both} look(nil, 6) end
        assert(is_red(both))
        look({"1492"}, 6)
        assert(is_red(both))
        if first == "hold" then
            closed = {}
            look({"1492"}, 6)
            assert(is_red(both), "the dispatcher still holds it")
        else
            hold.reset()
            look(nil, 6)
            assert(is_red(both), "the turn is not over")
        end
        closed = {}
        both:new_state_to_navest(1)
        hold.reset()
        look(nil, 2)
        assert(is_own(both) and both.zluta.Intensity == 0, "its own colour, not the red of the second loan")
    end
    -- Its part of the map goes away, and the mod ends.
    guard:new_state_to_navest(5)
    both:new_state_to_navest(5)
    closed = {guard, both}
    look(nil, 6)
    assert(is_red(guard) and is_red(both))
    guard.gone, guard.zluta.gone, closed = true, true, {both}
    look(nil, 2)
    stop.release()
    assert(is_own(both) and both.zluta.Intensity == 0)
    closed = {}
    look(nil, 3)
    assert(is_own(both))
    -- ---- who comes while it is to fall
    local speed = 20
    moving.about = function() return {speed = speed} end
    local function train(s, lane, kind) local x, y = scheme.point(s, lane) return {{kind = kind or "player", cars = {{x = x, y = y}}}} end
    assert(stop.comes(1492, train(2735, 1)) and stop.comes(1492, train(2710, 1, "own")))
    assert(not stop.comes(1492, train(2735, 1, "game")) and not stop.comes(1492, train(2735, 0)) and not stop.comes(1492, train(2600, 1)) and not stop.comes(1492, train(2790, 1)))
    speed = 0
    assert(not stop.comes(1492, train(2735, 1)))
    speed = nil
    assert(not stop.comes(1492, train(2735, 1)))
    FindAllOf, FindFirstOf, moving.place, moving.about = all, one, place, about
    own.reset() hold.reset() stop.reset()
end

-- ---- two never come to one place
do
    local come, house, hall, spots = require("ghost_dispatch_come"), require("ghost_dispatch_house"), require("ghost_dispatch_hall"), require("ghost_dispatch_places")
    local function name(n) return string.format("p%03d", n * 37 % 101) end
    local function far(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
    local ways = {hall = hall.arrival(), hall_terrace = hall.from_terrace(), stairs_out = house.SPOTS.stairs.out, stairs_hall = house.SPOTS.stairs.hall,
        out_stairs = house.SPOTS.out.stairs, out_hall = house.SPOTS.out.hall}
    local yard = {x = 0, y = 0, z = 0}
    -- ``where``: what he hears of the places of the others.
    local function comes(me, count, target, where)
        local peers = {}
        for n = count, 1, -1 do
            local p = where and where[n] or yard
            if n ~= me then peers[#peers + 1] = {player_id = name(n), player_avatar = {mode = "onfoot", world_position = p}} end
        end
        come.reset()
        come.hear({player_id = name(me), peers = peers}, 0)
        return come.to(target)
    end
    assert(#spots.hall == 35)
    for way, target in pairs(ways) do
        local list = spots[way]
        assert(target.way == way and #list >= 2)
        local first = (way:find("^hall") and hall.place or house.place)(list[1])
        assert(far(first, target.point) < 0.1 and math.abs(first.z - target.point.z) < 0.1, way)
        come.reset()
        for _, payload in ipairs({{}, {player_id = "me"}, {player_id = "me", peers = {}}, {peers = {{player_id = "a"}}}}) do
            come.hear(payload, 0)
            local at = come.to(target)
            assert(at.point == target.point and at.yaw == target.yaw, "alone as before")
        end
        -- All at once, and one after another beside those who have not moved since.
        local most, came, where = math.min(#list, 35), {}, {}
        for me = 1, most do
            came[me] = comes(me, most, target).point
            where[me] = comes(me, most, target, where).point
            for other = 1, me - 1 do assert(far(came[me], came[other]) > 95 and far(where[me], where[other]) > 95, way) end
        end
        -- Somebody with an older SDK stands on the first place.
        assert(far(comes(1, 2, target, {[2] = target.point}).point, target.point) > 95)
    end
    -- A silent SDK does not make him alone at once.
    come.reset()
    come.hear({player_id = "b", peers = {{player_id = "a"}}}, 0)
    come.hear({}, 14000)
    assert(come.to(ways.hall).point ~= ways.hall.point)
    come.hear({}, 16000)
    assert(come.to(ways.hall).point == ways.hall.point)
    assert(come.to({point = yard, yaw = 5}).point == yard, "back where he was")
    come.reset()
end
print("BisGhost dispatch harness passed")
