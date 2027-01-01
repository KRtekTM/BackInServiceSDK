-- The pictures on the monitors of the dispatcher's desk, as lists of simple strokes. They are
-- painted by ghost_dispatch_paint.lua; here nothing is known about the game, so the same lists
-- can be drawn and checked without it. A picture has a part that seldom changes (``base``, drawn
-- again when its ``key`` is another one) and one that lives, and ``areas`` that can be clicked.
local scheme = require("ghost_dispatch_scheme")
local watch = require("ghost_dispatch_watch")
local desk = require("ghost_dispatch_desk")
local T = require("ghost_dispatch_text")
local screens = {WIDTH = 1600, HEIGHT = 1200}

-- The colours of the diagrams in the photographs of the hall from the 2000s.
local C = {ground = "8FB6BD", track = "1668E3", route = "35E22F", taken = "FFFFFF", yellow = "FFD21F", red = "E0202A", dark = "0B2030", white = "FFFFFF",
    signal = "0B3FAE", bar = "E9A3AD", bar_ink = "5A0F1C", bar_button = "F6D5D9", platform = "D5EAEC", platform_edge = "5F8F97", number = "1440C0", orange = "FF8A1F",
    panel = "0D1A33", panel_head = "2D55B0", panel_edge = "DCECEF", list = "0A0A10", hint = "9FC3FF", green = "1F8F3A", brown = "B07A10", violet = "4A3FB0", hand = "8A1020", held = "FF8A1F",
    clock = "FF4A1C", night = "0B0B0D", grid = "1B6A72", grid_strong = "2FC3CF", station = "1F8D96", plan = "9CA3AB", down = "FF4B3A", up = "4F9BFF"}
screens.COLORS = C

local function picture() return {base = {}, live = {}, areas = {}, key = ""} end
local function line(list, points, color, width) list[#list + 1] = {"line", points = points, color = color, width = width} end
local function rect(list, x, y, w, h, color) list[#list + 1] = {"rect", x = x, y = y, w = w, h = h, color = color} end
local function write(list, x, y, text, color, size, align) list[#list + 1] = {"text", x = x, y = y, text = text, color = color, size = size or 20, align = align or "left"} end
local function framed(list, x, y, w, h, color, edge)
    rect(list, x - 2, y - 2, w + 4, h + 4, edge)
    rect(list, x, y, w, h, color)
end
local LETTER = 0.6
function screens.long(text, size) return utf8.len(text) * size * LETTER end
local function badge(list, x, y, text, color, ink, size)
    local w = screens.long(text, size) + 10
    rect(list, x - w / 2, y - size / 2 - 4, w, size + 8, color)
    write(list, x, y - size / 2, text, ink, size, "middle")
end
-- Text that does not fit is cut, never drawn over what is beside it.
local function cut(text, size, width)
    local most = math.floor(width / size / LETTER)
    if utf8.len(text) <= most then return text end
    return text:sub(1, utf8.offset(text, math.max(1, most)) - 1) .. "…"
end
local function area(of, x, y, w, h, what) of.areas[#of.areas + 1] = {x = x, y = y, w = w, h = h, what = what} end
local function button(of, x, y, w, text, color, what)
    framed(of.live, x, y, w, 40, color, C.panel_edge)
    write(of.live, x + w / 2, y + 11, cut(text, 18, w - 8), C.white, 18, "middle")
    if what then area(of, x, y, w, 40, what) end
end
local function clock_text(time)
    if not time then return "--:--:--" end
    time = math.floor(time) % 86400
    return string.format("%02d:%02d:%02d", time // 3600, time // 60 % 60, time % 60)
end
screens.clock_text = clock_text
local function train_name(id)
    local train = watch.get(id)
    return train and string.format("%02d", train.number) or "--"
end

local function header(of, title, clock)
    rect(of.base, 0, 0, screens.WIDTH, 36, C.bar)
    rect(of.base, 0, 0, 12, 36, C.green)
    write(of.base, 170, 8, title, C.bar_ink, 21)
    write(of.live, 24, 8, clock_text(clock), C.bar_ink, 21)
end

local function draw_lines(list, place, from, to, width)
    for _, points in ipairs(scheme.lines) do
        local out = {}
        for index = 1, #points - 3, 2 do
            local s1, l1, s2, l2 = points[index], points[index + 1], points[index + 2], points[index + 3]
            if s2 > from and s1 < to then
                -- Cut at the edge of the window.
                local a, b = math.max(from, s1), math.min(to, s2)
                local function lane(s) return s2 > s1 and l1 + (l2 - l1) * (s - s1) / (s2 - s1) or l2 end
                if #out == 0 then out[1], out[2] = place(a, lane(a)) end
                out[#out + 1], out[#out + 2] = place(b, lane(b))
            end
        end
        if #out >= 4 then line(list, out, C.track, width) end
    end
end

-- A way along the tracks as points of the picture.
local function placed(place, way)
    local out = {}
    for index = 1, #way - 1, 2 do out[index], out[index + 1] = place(way[index], way[index + 1]) end
    return out
end

local function draw_taken(list, place, from, to, width, trains, sections)
    for _, part in ipairs(scheme.occupied(trains, sections)) do
        local a, b = math.max(from, part[1]), math.min(to, part[2])
        if b > a then
            line(list, placed(place, part.track and scheme.cut(part.track, a, b) or {a, part[3], b, part[3]}), C.taken, width)
        end
    end
end

-- The way of a route between its two signals, along the tracks that are drawn.
local function draw_route(list, place, route, width, color)
    local a, b
    for _, signal in ipairs(scheme.signals) do
        if signal[1] == route.from then a = signal elseif signal[1] == route.to then b = signal end
    end
    local way = a and b and scheme.way(a[2], a[3], b[2], b[3], a[4])
    if not way then return end
    line(list, placed(place, way), color, width)
end

-- The middle of a way along the tracks: the place and the lane.
local function middle_of(way)
    local s = (way[1] + way[#way - 1]) / 2
    local half = scheme.cut(way, way[1], s)
    return s, half and half[#half] or way[2]
end

local function draw_train(list, x, y, train, above, size)
    size = size or 20
    local digit, text = watch.digit(train), string.format("%02d", train.number)
    local wide = screens.long(text, size) + 6
    local top = above and y - size - 16 or y + 12
    local left = x - (wide + (digit ~= "" and size or 0)) / 2
    local chosen = train.id == desk.train
    if chosen then rect(list, left - 3, top - 3, wide + (digit ~= "" and size or 0) + 6, size + 12, C.dark) end
    rect(list, left, top, wide, size + 6, chosen and C.yellow or train.kind == "game" and C.number or C.green)
    write(list, left + 3, top + 3, text, chosen and C.dark or C.white, size)
    if digit ~= "" then
        local color = (digit == "0" or digit == "-") and C.white or digit == "1" and C.yellow or digit == "2" and C.orange or C.red
        rect(list, left + wide, top, size, size + 6, color)
        write(list, left + wide + size / 2, top + 3, digit, color == C.red and C.white or C.dark, size, "middle")
    end
end

local LEFT, RIGHT, UPPER, LOWER, MIDDLE = 30, 1570, 190, 450, 580
-- The depot and the tracks beside the line are drawn closer, or they would be over the rest.
local function whole_place(s, lane)
    if s < -500 then lane = 0.5 + (lane - 0.5) * 0.52 elseif lane < 0 then lane = lane * 0.55 elseif lane > 1 then lane = 1 + (lane - 1) * 0.55 end
    return LEFT + (RIGHT - LEFT) * scheme.whole(s), UPPER + (LOWER - UPPER) * lane
end

local function way_sign(list, x, y, text, way)
    write(list, x, y - 9, text, C.signal, 19)
    list[#list + 1] = {"arrow", x = way == 1 and x + screens.long(text, 19) + 18 or x - 18, y = y, way = way, size = 8, color = C.signal}
end

local function overview(of, trains, sections)
    -- The scale changes at the stations, so long tracks have to be drawn in pieces.
    local pieces = {}
    for _, points in ipairs(scheme.lines) do
        if points[#points - 1] - points[1] > 5000 then
            local x1, y1 = whole_place(points[1], points[2])
            local x2 = whole_place(points[#points - 1], points[2])
            pieces[#pieces + 1] = {x1, y1, x2, y1}
        end
    end
    for _, points in ipairs(pieces) do line(of.base, points, C.track, 7) end
    for _, points in ipairs(scheme.lines) do
        if points[#points - 1] - points[1] <= 5000 then
            local out = {}
            for index = 1, #points, 2 do out[#out + 1], out[#out + 2] = whole_place(points[index], points[index + 1]) end
            line(of.base, out, C.track, 6)
        end
    end
    local depot_x = whole_place(-780, 0)
    badge(of.base, depot_x, UPPER - 72, T.depot, C.yellow, C.dark, 20)
    area(of, LEFT - 10, UPPER - 90, 130, LOWER - UPPER + 180, {do_ = "station", code = "DEPO"})
    for _, station in ipairs(scheme.stations) do
        local x, m = whole_place(station.s, 0.5)
        for _, y in ipairs({UPPER + 22, LOWER - 36}) do
            framed(of.base, x - 16, y, 32, 12, C.platform, C.platform_edge)
        end
        local alarm = false
        for _, item in pairs(desk.open) do if item.where == station.code and item.level >= 3 then alarm = true end end
        local color, ink = alarm and C.red or C.yellow, alarm and C.white or C.dark
        badge(of.live, x, m - 14, station.code, color, ink, 21)
        badge(of.live, x, m + 14, station.number, color, ink, 19)
        local mode = desk.mode(station.code)
        if mode then badge(of.live, x, m + 46, mode == desk.HAND and T.hand or T.auto, C.white, mode == desk.HAND and C.hand or C.dark, 16) end
        if desk.station == station.code then line(of.live, {x - 26, m + 64, x + 26, m + 64}, C.hand, 4) end
        area(of, x - 34, m - 36, 68, 104, {do_ = "station", code = station.code})
    end
    draw_taken(of.live, whole_place, scheme.FIRST, scheme.LAST, 9, trains, sections)
    for code, route in pairs(desk.routes) do draw_route(of.live, whole_place, route, 8, route.state == "asked" and C.yellow or C.route) end
    local taken = {}
    for _, train in ipairs(trains) do
        if train.track then
            local s, lane = middle_of(train.track)
            local x, y = whole_place(s, lane)
            local above = lane < 0.5
            -- Trains that stand close together have their numbers one above the other.
            local level = 0
            for _, other in ipairs(taken) do if other.above == above and math.abs(other.x - x) < 58 and other.level >= level then level = other.level + 1 end end
            taken[#taken + 1] = {x = x, above = above, level = level}
            -- On the line longer than it is, to be seen; elsewhere the tracks bend, so only as it lies there.
            local flat = #train.track == 4 and train.track[2] == train.track[4] and (lane == 0 or lane == 1) and train.track[1] > -420
            line(of.live, flat and {math.max(whole_place(-420, 0), x - 18), y, math.min(RIGHT, x + 18), y} or placed(whole_place, train.track), train.id == desk.train and C.yellow or C.white, 11)
            draw_train(of.live, x, y + (above and -30 or 30) * math.min(level, 2), train, above)
            -- Both its number and itself on the track can be clicked.
            level = math.min(level, 2)
            area(of, x - 30, above and y - 40 - 30 * level or y - 12, 60, 52 + 30 * level, {do_ = "train", id = train.id})
        end
    end
    way_sign(of.base, 640, 80, T.to_skalka, -1)
    way_sign(of.base, 1180, 546, T.to_dejvicka, 1)
end

local RED_STATES = {[5] = true, [6] = true}
-- One station large, with the names of the signals; ``box`` is where on the screen.
local function detail(of, code, box, trains, sections, signals, k)
    k = k or 1
    local from, to = scheme.window(code)
    if not from then return end
    local upper, lower = box.y + box.h * 0.38, box.y + box.h * 0.72
    if code == "DEPO" then upper, lower = box.y + box.h * 0.42, box.y + box.h * 0.68 end
    local function place(s, lane) return box.x + box.w * (s - from) / (to - from), upper + (lower - upper) * lane end
    draw_lines(of.base, place, from, to, 9 * k)
    local station = scheme.station(code)
    if station then
        -- All stations of the line have one platform between the tracks.
        local x1, x2, y = place(station.s - 45, 0), place(station.s + 45, 0), (upper + lower) / 2
        x1, x2 = math.max(box.x, x1), math.min(box.x + box.w, x2)
        local high = math.min(80, (lower - upper) * 0.24)
        framed(of.base, x1, y - high / 2, x2 - x1, high, C.platform, C.platform_edge)
        local size = math.min(18 * k, (x2 - x1 - 16) / screens.long(T.platform, 1))
        if size >= 12 then write(of.base, (x1 + x2) / 2, y - size / 2, T.platform, C.platform_edge, size, "middle") end
    end
    draw_taken(of.live, place, from, to, 11 * k, trains, sections)
    local route = desk.routes[code]
    if route then draw_route(of.live, place, route, 10 * k, route.state == "asked" and C.yellow or C.route) end
    for _, signal in ipairs(scheme.signals) do
        if signal[2] >= from and signal[2] <= to then
            local x, y = place(signal[2], signal[3])
            local way = signal[4]
            -- To the right of the track, as they stand in the tunnel.
            local side = way * 24 * k
            local state = signals[signal[1]]
            local color = desk.held[signal[1]] and C.held or state == nil and C.signal or RED_STATES[state] and C.red or C.route
            of.live[#of.live + 1] = {"arrow", x = x, y = y + side, way = way, size = 11 * k, color = color}
            -- Beside the arrow, but not over the edge of the picture.
            local text, wide = tostring(signal[1]), screens.long(tostring(signal[1]), 16 * k)
            local left = math.max(box.x - 20, math.min(box.x + box.w + 20 - wide, way == 1 and x - 14 * k - wide or x + 14 * k))
            write(of.live, left, y + side - 9 * k, text, C.dark, 16 * k)
        end
    end
    for _, train in ipairs(trains) do
        local track = train.track and scheme.cut(train.track, from, to)
        if track then
            line(of.live, placed(place, track), train.id == desk.train and C.yellow or C.white, 15 * k)
            local x1, x2 = place(track[1], 0), place(track[#track - 1], 0)
            local s, lane = middle_of(track)
            local _, y = place(s, lane)
            local above = lane < 0.5
            -- Farther than the numbers of the signals.
            draw_train(of.live, (x1 + x2) / 2, y + (above and -34 or 34) * k, train, above, 28 * k)
            area(of, (x1 + x2) / 2 - 40 * k, above and y - 82 * k or y + 38 * k, 80 * k, 44 * k, {do_ = "train", id = train.id})
            area(of, x1 - 6, y - 16 * k, x2 - x1 + 12, 32 * k, {do_ = "train", id = train.id})
        end
    end
end

local LEVELS = {[1] = C.violet, [2] = C.violet, [3] = C.yellow, [4] = C.yellow, [5] = C.orange, [6] = C.red}
local function alarm_text(item)
    local text = T[item.text .. "_alarm"] or item.text
    if item.text == "late" then
        local train = watch.get(item.train)
        return text:format(train_name(item.train), math.floor((train and train.delay or 180) / 60))
    end
    return item.train and text:format(train_name(item.train)) or text
end

local function panel(list, x, y, w, h, title, color)
    framed(list, x, y, w, h, color, C.panel_edge)
    rect(list, x, y, w, 32, C.panel_head)
    write(list, x + 12, y + 6, title, C.white, 20)
end

local function place_of(train)
    if train.s < -420 then return T.in_depot end
    local here, before, after = scheme.near(train.s)
    if here then return T["in"]:format(here.name) end
    return before and after and T.between:format(before.code, after.code) or before and before.name or after and after.name or ""
end

local function driver_of(train) return train.kind == "own" and T.you or train.kind == "player" and (train.name or T.player) or T.computer end

local function minutes(seconds) return string.format("%d:%02d", seconds // 60, math.floor(seconds % 60)) end

-- Whom he speaks to: by the number of the train, or by the name of the player.
local function addressed(talk)
    local train = talk.train and watch.get(talk.train)
    return train and T.train:format(train.number) or talk.from
end

local function reply_to(talk, name)
    local train = talk.train and watch.get(talk.train)
    return {hall = name, train = train and train.number, who = not train and talk.from or nil}
end

local function talk_panel(of, x, y, w)
    local talk = desk.talk
    write(of.live, x + 12, y + 44, cut(T.to_driver:format(addressed(talk) .. (talk.from ~= "" and talk.from ~= addressed(talk) and " (" .. talk.from .. ")" or "")), 18, w - 24), C.yellow, 18)
    if talk.text then write(of.live, x + 12, y + 72, cut(talk.text, 17, w - 24), C.white, 17) end
    for index, reply in ipairs(T.replies) do
        button(of, x + 12 + (index - 1) % 2 * 292, y + 106 + (index - 1) // 2 * 50, 280, reply[1], C.green, {do_ = "reply", index = index})
    end
    button(of, x + 304, y + 206, 280, T.leave_it, C.panel_head, {do_ = "reply"})
end

local function call_panel(of)
    local x, y, w = 980, 600, 600
    panel(of.base, x, y, w, 262, T.calls, C.panel)
    if desk.seat and desk.talk then return talk_panel(of, x, y, w) end
    if #desk.calls == 0 then write(of.live, x + 12, y + 46, T.no_calls, C.hint, 18) end
    for index = 1, math.min(3, #desk.calls) do
        local call, top = desk.calls[index], y + 42 + (index - 1) * 34
        write(of.live, x + 12, top + 4, clock_text(call.at):sub(1, 5), C.hint, 18)
        write(of.live, x + 76, top + 4, cut(call.from .. ": " .. call.text, 17, w - 90), C.white, 17)
        area(of, x, top, w, 32, {do_ = "answer", index = index})
    end
    local top, train = y + 206, desk.train and watch.get(desk.train)
    if train and train.gone then train = nil end
    if train then
        local gap = watch.headway(train)
        write(of.live, x + 12, y + 150, cut(T.chosen:format(train.number, driver_of(train), place_of(train)) .. (gap and ", " .. T.headway .. " " .. minutes(gap) or ""), 17, w - 24), C.yellow, 17)
    end
    -- The buttons are only for whoever sits here.
    if not desk.seat then
        write(of.live, x + 12, top - 24, cut(desk.other and T.other_seat:format(desk.other) or T.empty_seat, 17, w - 24), C.hint, 17)
        return
    end
    if train then
        local held = desk.holds(train)
        local signal = held or desk.can_hold(train)
        if held then button(of, x + 12, top, 280, T.release .. " " .. train_name(train.id), C.green, {do_ = "release", signal = signal})
        elseif signal then button(of, x + 12, top, 280, T.hold .. " " .. train_name(train.id), C.brown, {do_ = "hold", id = train.id, signal = signal, s = train.s}) end
        if train.kind == "player" then button(of, x + 304, top, 280, T.speak, C.green, {do_ = "speak", id = train.id}) end
    end
    if #desk.calls == 0 and not train then write(of.live, x + 12, top + 10, T.choose, C.hint, 17) end
end

local function alarm_panel(of)
    local x, y, w = 980, 884, 600
    panel(of.base, x, y, w, 296, T.alarms, C.list)
    if #desk.alarms == 0 then write(of.live, x + 12, y + 46, T.no_alarms, C.hint, 18) end
    for index = 1, math.min(7, #desk.alarms) do
        local item, top = desk.alarms[index], y + 38 + (index - 1) * 36
        local color = item.over and C.panel or LEVELS[item.level] or C.violet
        local ink = (color == C.yellow or color == C.orange) and C.dark or C.white
        rect(of.live, x + 4, top, w - 8, 31, color)
        write(of.live, x + 12, top + 6, clock_text(item.at), ink, 18)
        write(of.live, x + 112, top + 6, item.where or "", ink, 18)
        write(of.live, x + 150, top + 6, tostring(item.level), ink, 18)
        write(of.live, x + 180, top + 6, cut(alarm_text(item), 18, w - 200), ink, 18)
        area(of, x + 4, top, w - 8, 31, {do_ = "alarm", index = index})
    end
end

local function route_buttons(of, code, world)
    local layout, mode, top = desk.layout(code), desk.mode(code), 1140
    if not layout or not desk.seat or not desk.routing then return end
    if mode == desk.AUTO then
        button(of, 24, top, 400, T.take_over, C.panel_head, {do_ = "take", code = code})
        return
    end
    local route = desk.routes[code]
    if route then
        write(of.live, 24, top + 10, T[route.state] or "", C.hand, 20)
        if route.state ~= "used" then button(of, 400, top, 280, desk.asked("cancel " .. code, world.clock or 0) and T.confirm or T.cancel_route, desk.asked("cancel " .. code, world.clock or 0) and C.hand or C.brown, {do_ = "cancel", code = code}) end
    else
        local names, x, y, any = T.routes[layout] or {}, 24, top - 50, false
        for index, choice in ipairs(desk.choices(code)) do
            if index == 5 then x, y = 24, top end
            local busy = desk.busy(choice, world.trains)
            any = any or busy
            button(of, x, y, 226, names[choice.code] or choice.code, busy and C.hand or C.green, not busy and {do_ = "route", code = code, name = choice.code} or nil)
            x = x + 236
        end
        if any then write(of.live, 24, top - 82, T.busy, C.hand, 18) end
    end
    button(of, 968 - 236, 604, 226, T.give_back, C.panel_head, {do_ = "give", code = code})
end

-- The main screen: the whole line, below it the chosen station, the calls and the alarms.
function screens.main(world)
    local of = picture()
    rect(of.base, 0, 0, screens.WIDTH, screens.HEIGHT, C.ground)
    header(of, T.line, world.clock)
    overview(of, world.trains, world.sections)
    line(of.base, {0, MIDDLE, screens.WIDTH, MIDDLE}, C.panel_edge, 2)
    local code = desk.station
    local station = scheme.station(code)
    local name = station and station.large or T.depot
    local wide = screens.long(name, 30) + 24
    rect(of.base, 24, 600, wide, 48, C.yellow)
    write(of.base, 36, 609, name, C.dark, 30)
    if station then badge(of.base, 24 + wide + 40, 624, station.number, C.yellow, C.dark, 28) end
    local mode = desk.mode(code)
    badge(of.live, 24 + wide + 200, 624, mode == desk.HAND and T.by_hand or mode and T.automatic or (code == "DEPO" or code == "DE") and T.automatic or T.no_switches, C.white, mode == desk.HAND and C.hand or C.dark, 20)
    detail(of, code, {x = 24, y = 670, w = 930, h = 400}, world.trains, world.sections, world.signals)
    route_buttons(of, code, world)
    call_panel(of)
    alarm_panel(of)
    of.key = "main " .. tostring(code)
    return of
end

-- One station on a monitor of its own.
function screens.station(world, code)
    local of = picture()
    rect(of.base, 0, 0, screens.WIDTH, screens.HEIGHT, C.ground)
    local station = scheme.station(code)
    header(of, station and station.number .. "  " .. station.name or T.depot, world.clock)
    detail(of, code, {x = 40, y = 120, w = 1520, h = 940}, world.trains, world.sections, world.signals, 1.8)
    of.key = "station " .. code
    return of
end

-- The clock on the wall, four times as wide as high: red digits on black.
function screens.clock(world)
    local of = picture()
    rect(of.base, 0, 0, 1600, 480, C.list)
    write(of.live, 800, 90, clock_text(world.clock), C.clock, 300, "middle")
    of.key = "clock"
    return of
end

local FROM_S, TO_S = 22 * 60, 26 * 60
-- The train graph: time to the right, stations below one another, Skalka on top.
function screens.graph(world)
    local of = picture()
    local left, right, top, bottom = 110, 1570, 130, 1100
    local now = world.clock or 0
    -- The picture moves by five minutes, so its grid is not drawn again all the time.
    local start = math.floor(now / 300) * 300 - FROM_S
    local finish = start + FROM_S + TO_S
    rect(of.base, 0, 0, screens.WIDTH, screens.HEIGHT, C.night)
    rect(of.base, 0, 0, screens.WIDTH, 40, C.bar_button)
    write(of.base, 14, 9, T.graph_title, C.panel_head, 22)
    local stations = scheme.stations
    local first, last = stations[1].s, stations[#stations].s
    local function x_of(time) return left + (right - left) * (time - start) / (finish - start) end
    local function y_of(s) return top + (bottom - top) * math.max(0, math.min(1, (s - first) / (last - first))) end
    for _, station in ipairs(stations) do
        line(of.base, {left, y_of(station.s), right, y_of(station.s)}, C.station, 2)
        write(of.base, 92, y_of(station.s) - 12, station.code, C.white, 24, "right")
    end
    for time = math.ceil(start / 300) * 300, finish, 300 do
        local ten = time % 600 == 0
        line(of.base, {x_of(time), top - (ten and 26 or 0), x_of(time), bottom}, ten and C.grid_strong or C.grid, ten and 3 or 2)
        write(of.base, x_of(time), 66, clock_text(time):sub(1, 5), C.white, ten and 22 or 18, "middle")
    end
    -- A run is cut at the edges of the picture.
    local function draw(points, color, width)
        local out = {}
        for index = 1, #points - 1 do
            local a, b = points[index], points[index + 1]
            if b[1] > start and a[1] < finish then
                local function at(time) return a[2] + (b[2] - a[2]) * (b[1] > a[1] and (time - a[1]) / (b[1] - a[1]) or 0) end
                local t1, t2 = math.max(a[1], start), math.min(b[1], finish)
                if #out == 0 then out[1], out[2] = x_of(t1), y_of(at(t1)) end
                out[#out + 1] = x_of(t2)
                out[#out + 1] = y_of(at(t2))
            end
        end
        if #out >= 4 then line(of.live, out, color, width) end
    end
    local runs = watch.runs()
    for _, train in ipairs(runs) do
        local points = {}
        if train.plan then
            for index, station in ipairs(stations) do
                local item = train.plan[index]
                if item then points[#points + 1] = {item.arrive, station.s} points[#points + 1] = {item.depart, station.s} end
            end
            table.sort(points, function(a, b) return a[1] < b[1] end)
        end
        if #points > 1 then draw(points, C.plan, 2) end
    end
    local labels = {}
    for _, train in ipairs(runs) do
        local width = (train.kind == "game" and 3 or 6) + (train.id == desk.train and 2 or 0)
        for _, run in ipairs(train.runs) do
            -- Red towards Skalka, blue towards Dejvicka; a turn changes the colour.
            local part, way = {run[1]}, nil
            for index = 2, #run do
                local step = run[index][2] - run[index - 1][2]
                local here = step > 3 and 1 or step < -3 and -1 or way
                if way and here ~= way then
                    draw(part, way == 1 and C.up or C.down, width)
                    part = {run[index - 1]}
                end
                way = here or way
                part[#part + 1] = run[index]
            end
            draw(part, (way or train.way) == 1 and C.up or C.down, width)
        end
        local run = train.runs[#train.runs]
        local point = run and run[#run]
        if point and not train.gone and point[2] >= first - 60 then labels[#labels + 1] = {x = x_of(point[1]) + 8, y = y_of(point[2]) - 11, train = train} end
    end
    table.sort(labels, function(a, b) return a.y < b.y end)
    for index, label in ipairs(labels) do
        local before = labels[index - 1]
        if before and label.y - before.y < 24 and math.abs(label.x - before.x) < 60 then label.y = before.y + 24 end
        local text = string.format("%02d", label.train.number)
        rect(of.live, label.x - 2, label.y - 1, screens.long(text, 20) + 4, 23, label.train.kind == "game" and C.number or C.green)
        write(of.live, label.x, label.y, text, C.white, 20)
        area(of, label.x - 4, label.y - 4, 40, 28, {do_ = "train", id = label.train.id})
    end
    line(of.live, {x_of(now), top - 34, x_of(now), bottom + 10}, C.yellow, 2)
    write(of.base, 110, 1150, T.plan, C.plan, 20)
    write(of.base, 320, 1150, T.down, C.down, 20)
    write(of.base, 690, 1150, T.up, C.up, 20)
    write(of.base, 1080, 1150, T.players, C.white, 20)
    of.key = "graph " .. start
    return of
end

-- All trains in a list, with who drives them.
function screens.trains(world)
    local of = picture()
    rect(of.base, 0, 0, screens.WIDTH, screens.HEIGHT, C.ground)
    header(of, T.trains, world.clock)
    local COLUMNS = {{40, T.number}, {190, T.driver}, {620, T.place}, {1190, T.delay}, {1400, T.headway}}
    for _, column in ipairs(COLUMNS) do write(of.base, column[1], 58, column[2], C.signal, 26) end
    line(of.base, {30, 98, 1570, 98}, C.signal, 3)
    for index, train in ipairs(world.trains) do
        if index > 26 then break end
        local y = 112 + (index - 1) * 40
        if train.id == desk.train then rect(of.live, 30, y - 6, 1540, 38, C.platform) end
        write(of.live, 40, y, string.format("%02d", train.number), C.dark, 26)
        of.live[#of.live + 1] = {"arrow", x = 100, y = y + 13, way = train.way, size = 9, color = C.dark}
        write(of.live, 190, y, cut(driver_of(train), 26, 410), train.kind == "game" and C.dark or C.hand, 26)
        local stands = watch.stands(train)
        write(of.live, 620, y, cut(place_of(train) .. (stands >= 60 and string.format(", %s %d min", T.stands, stands // 60) or ""), 26, 550), C.dark, 26)
        local gap = watch.headway(train)
        write(of.live, 1400, y, gap and minutes(gap) or "-", C.dark, 26)
        local late = train.delay and math.floor((train.delay + 30) / 60)
        write(of.live, 1190, y, not late and T.unknown or late <= 0 and T.on_time or T.late:format(late), late and late >= 3 and C.red or C.dark, 26)
        area(of, 30, y - 6, 1540, 38, {do_ = "train", id = train.id})
    end
    of.key = "trains"
    return of
end

-- What a click does. True when something has changed.
function screens.click(of, x, y, now)
    for index = #of.areas, 1, -1 do
        local item = of.areas[index]
        if x >= item.x and x <= item.x + item.w and y >= item.y and y <= item.y + item.h then
            local what = item.what
            if what.do_ == "station" then desk.station = what.code return true end
            if what.do_ == "train" then desk.train = desk.train ~= what.id and what.id or nil return true end
            if what.do_ == "alarm" then
                local alarm = desk.alarms[what.index]
                if alarm then alarm.seen, desk.station, desk.train = true, alarm.where or desk.station, alarm.train or desk.train end
                return alarm ~= nil
            end
            if not desk.seat then return false end
            if what.do_ == "take" then return desk.take_over(what.code, now) end
            if what.do_ == "give" then return desk.give_back(what.code, now) end
            if what.do_ == "route" then return desk.set_route(what.code, what.name, now) end
            if what.do_ == "cancel" then return not desk.make_sure("cancel " .. what.code, now) or desk.cancel_route(what.code, now) end
            if what.do_ == "speak" then return desk.speak(watch.get(what.id)) end
            if what.do_ == "reply" then return desk.reply(what.index and desk.talk and reply_to(desk.talk, T.replies[what.index][2]) or nil) end
            if what.do_ == "hold" then return desk.hold(watch.get(what.id), now, what.signal, what.s) end
            if what.do_ == "release" then return desk.release(what.signal, now) end
            if what.do_ == "answer" then return desk.answer(what.index) ~= nil end
        end
    end
    return false
end

return screens
