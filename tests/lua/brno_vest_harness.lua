-- The orange vest of who washes Brno sits on his chest, whatever the bones of his figure are
-- like: those of the passengers, or those of the driver, a hundred times larger and turned.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
FName = function(name) return name end
StaticFindObject = function() return nil end
local real, folder = dofile, assert(arg[1]):gsub("\\", "/"):match("^(.*)/ue4ss/") .. "/src/bis_telemetry/static/brno/"
dofile = function(name) return real(folder .. name) end
local ue = require("ghost_unreal")
local place, build, kit = require("brno_place"), require("brno_build"), require("brno_chore_kit")
ue.destroy = function(actor) if actor then actor.dead = true end end
place.folder, build.done = "", true

local function vector(p) return {X = p.x, Y = p.y, Z = p.z} end
local function plus(a, b) return {x = a.x + b.x, y = a.y + b.y, z = a.z + b.z} end
local function times(a, s) return {x = a.x * s, y = a.y * s, z = a.z * s} end
local function turn(axis, degrees)
    local half = math.rad(degrees) / 2
    return {x = axis.x * math.sin(half), y = axis.y * math.sin(half), z = axis.z * math.sin(half), w = math.cos(half)}
end

-- A figure: where it is, how its chest leans, and how the bones are made.
local function body(kind)
    local item = object({yaw = 0, lean = {x = 0, y = 0, z = 0, w = 1}, at = {x = 943558, y = -953820, z = 10103}, scale = kind.scale})
    function item:whole() return ue.quaternion({pitch = 0, yaw = self.yaw, roll = 0}) end
    -- How the chest is turned, without how the bone has its axes.
    function item:chest() return ue.multiply(self:whole(), self.lean) end
    function item:bone(name)
        local point = name == "spine_03" and {x = 0, y = 2, z = 130} or {x = 33, y = 1, z = 94}
        return {point = plus(self.at, ue.rotate(self:whole(), point)), turn = ue.multiply(self:chest(), kind.axes)}
    end
    function item:GetSocketLocation(name) return vector(self:bone(name).point) end
    function item:GetSocketRotation(name) return ue.pyr(ue.rotator(self:bone(name).turn)) end
    function item:K2_GetComponentLocation() return vector(self.at) end
    function item:K2_GetComponentRotation() return {Pitch = 0, Yaw = self.yaw, Roll = 0} end
    return item
end

-- A thing as the engine moves it: kept by its place in the bone it hangs on.
local function thing()
    local root = object()
    local actor = object({RootComponent = root, point = {x = 0, y = 0, z = 0}, turn = {x = 0, y = 0, z = 0, w = 1}})
    function root:SetMobility() end
    function actor:K2_AttachToComponent(parent, socket, _, _, scale)
        assert(scale == 1, "its size must not change")
        self.parent, self.socket, self.point, self.turn = parent, socket, {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0, w = 1}
        return true
    end
    function root:K2_SetRelativeLocationAndRotation(p, r)
        actor.point, actor.turn = {x = p.X, y = p.Y, z = p.Z}, ue.quaternion({pitch = r.Pitch, yaw = r.Yaw, roll = r.Roll})
    end
    function actor:K2_SetActorLocationAndRotation(p, r)
        local bone = self.parent:bone(self.socket)
        local away = ue.rotate(ue.inverse(bone.turn), plus({x = p.X, y = p.Y, z = p.Z}, times(bone.point, -1)))
        self.point, self.turn = times(away, 1 / self.parent.scale), ue.multiply(ue.inverse(bone.turn), ue.quaternion({pitch = r.Pitch, yaw = r.Yaw, roll = r.Roll}))
    end
    function actor:world()
        local bone = self.parent:bone(self.socket)
        return plus(bone.point, ue.rotate(bone.turn, times(self.point, self.parent.scale))), ue.multiply(bone.turn, self.turn)
    end
    return actor
end
local vests, buckets = {}, {}
local shape
build.model = function(_, parts) vests[#vests + 1], shape = thing(), parts return vests[#vests] end
kit.bucket = function() buckets[#buckets + 1] = thing() return {buckets[#buckets]} end

local X, Y, Z = {x = 1, y = 0, z = 0}, {x = 0, y = 1, z = 0}, {x = 0, y = 0, z = 1}
local function near(a, b, limit) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) < limit end
-- The shape of the vest has x up, y ahead and z to the right hand; a figure looks along its +Y.
local function sits(vest, figure, what)
    local point, way = vest:world()
    local bone, chest = figure:bone("spine_03"), figure:chest()
    assert(near(point, bone.point, 3), string.format("%s: the vest is %.0f cm from the chest", what, math.sqrt((point.x - bone.point.x) ^ 2 + (point.y - bone.point.y) ^ 2 + (point.z - bone.point.z) ^ 2)))
    local up, ahead, right = ue.rotate(chest, Z), ue.rotate(chest, Y), ue.rotate(chest, times(X, -1))
    assert(near(ue.rotate(way, X), up, 0.35) and near(ue.rotate(way, Y), ahead, 0.35) and near(ue.rotate(way, Z), right, 0.35), what .. ": the vest is turned")
    assert(near(point, plus(plus(bone.point, times(up, 2)), ahead), 0.6), what .. ": the vest is not at its place")
end

-- The bucket is upright, not in the ground, and its handle, folded at its side +Y, is in the palm.
local function carries(bucket, figure, what)
    local point, way = bucket:world()
    local hand = figure:bone("hand_l")
    local palm = plus(hand.point, ue.rotate(hand.turn, {x = 3.2, y = -9.3, z = 1.5}))
    assert(near(ue.rotate(way, Z), Z, 0.001), what .. ": the bucket leans")
    assert(near(ue.rotate(way, Y), ue.rotate(figure:whole(), {x = -1, y = 0, z = 0}), 0.001), what .. ": the handle is not at the leg")
    local handle = plus(point, ue.rotate(way, {x = 0, y = 17.5, z = 33}))
    assert(near(handle, palm, 0.1) or math.abs(point.z - figure.at.z - 0.5) < 0.01 and near({x = handle.x, y = handle.y, z = 0}, {x = palm.x, y = palm.y, z = 0}, 0.1), what .. ": the bucket is not in the hand")
    assert(point.z >= figure.at.z + 0.4, what .. ": the bucket is in the ground")
    return point, palm
end

-- The bones of the passengers: x up, y ahead, z to the right hand.
local passenger = ue.multiply(turn(Z, 90), ue.multiply(turn(Y, -90), turn(X, 0)))
local good = nil
for _, a in ipairs({0, 90, 180, 270}) do for _, b in ipairs({0, 90, 180, 270}) do for _, c in ipairs({0, 90, 180, 270}) do
    local q = ue.multiply(turn(Z, a), ue.multiply(turn(Y, b), turn(X, c)))
    if near(ue.rotate(q, X), Z, 0.01) and near(ue.rotate(q, Y), Y, 0.01) then good = q end
end end end
passenger = assert(good)
local x, y, z = kit.axes(passenger, {x = 0, y = 0, z = 0, w = 1})
assert(near(x, X, 0.01) and near(y, Y, 0.01) and near(z, Z, 0.01), "the passengers have it as the police")

local kinds = {}
-- The driver: y down along the spine. Whether x is ahead or aside must not matter.
for _, a in ipairs({0, 90, 180, 270}) do kinds[#kinds + 1] = {name = "driver " .. a, scale = 100, axes = ue.multiply(turn(Z, a), turn(X, -90))} end
for _, kind in ipairs({{name = "passenger", scale = 1, axes = passenger}, {name = "leaning passenger", scale = 1, axes = ue.multiply(turn(X, -11), passenger)},
    {name = "large bones", scale = 100, axes = passenger}}) do kinds[#kinds + 1] = kind end
local now = 0
for _, kind in ipairs(kinds) do
    for _, yaw in ipairs({0, 35, 145, -100}) do
        kit.reset()
        vests, buckets = {}, {}
        local figure = object()
        figure.component, figure.actor = body(kind), object()
        figure.component.yaw = yaw
        -- He walks when he gets it, so his chest leans a little.
        figure.component.lean = ue.multiply(turn(X, -8), turn(Z, 7))
        local function dress(busy)
            for _ = 1, 4 do now = now + 1000 kit.dress({}, "peer", figure, busy, {x = 0, y = 0, z = 0}, 1e9, now) end
        end
        dress(1)
        local what = kind.name .. ", yaw " .. yaw
        assert(#vests == 1 and #buckets == 1)
        sits(vests[1], figure.component, what)
        -- He goes on, turns and bends to the wall, and nobody moves the vest any more.
        figure.component.yaw, figure.component.lean = yaw + 120, turn(X, -30)
        figure.component.at = plus(figure.component.at, {x = 700, y = -300, z = 12})
        sits(vests[1], figure.component, what .. ", bent")
        dress(2)
        assert(#vests == 1, "it stays the same vest")
        carries(buckets[1], figure.component, what)

        -- With the brush in his hand another body is seen, a crouching one too.
        figure.posed, figure.can = body(kind), {}
        figure.posed.at = plus(figure.component.at, {x = 0, y = 0, z = -47})
        dress(2)
        assert(vests[1].dead and buckets[1].dead and #vests == 2 and vests[2].parent == figure.posed)
        sits(vests[2], figure.posed, what .. ", crouching")
        carries(buckets[2], figure.posed, what .. ", crouching")

        -- Another figure, as when he comes back from being a mushroom, and the end of the work.
        local old = figure
        figure = object({component = body(kind), actor = object()})
        dress(1)
        assert(vests[2].dead and #vests == 3)
        sits(vests[3], figure.component, what .. ", a new figure")
        old.component.dead = true
        dress(nil)
        assert(vests[3].dead and buckets[3].dead, "the work is done")
        dress(1)
        figure.actor.dead = true
        kit.sweep()
        assert(vests[4].dead and buckets[4].dead, "he has left")
    end
end

-- The vest lies over the coat of the driver. How far his body reaches from the middle of the
-- chest, in cm: the most of it standing, walking, crouching and washing, twelve ways around
-- (ahead, his right hand, back, his left hand). Up to 10 the first number is a height, then
-- it is 10 and the degrees upward from there. Where the vest is open it is false.
local BELT, AXIS = 10, 6
local BODY = {
    {-24, {17.8, 20.4, 23.8, false, false, false, false, false, false, false, 23.1, 19.5}},
    {-16, {16.5, 17.4, 21.4, 21.0, 21.0, false, false, false, 22.0, 20.9, 19.9, 16.4}},
    {-8, {17.0, 17.0, 18.9, 19.7, 19.3, 17.8, 16.5, 16.6, 20.0, 20.8, 18.3, 16.5}},
    {0, {16.5, 16.6, 19.0, 18.6, 17.3, 16.8, 15.2, 16.0, 17.8, 20.0, 19.4, 16.6}},
    {8, {15.3, 17.4, 19.5, 18.7, 18.4, 15.5, 14.1, 16.0, 17.7, 19.2, 19.5, 16.8}},
    {16, {15.0, 17.2, false, false, false, 14.7, 13.8, 15.8, false, false, false, 16.9}},
    {28, {false, 17.9, false, false, false, 15.0, 14.0, 15.5, false, false, false, 17.9}},
    {40, {false, 18.1, false, false, false, 15.8, 14.9, 16.4, false, false, false, 18.5}},
    {52, {false, 19.2, false, false, false, 17.2, 16.2, 17.5, false, false, false, 19.6}},
    {64, {false, false, 24.9, false, 23.5, false, false, false, 23.4, false, 24.8, false}},
    {76, {false, false, 25.1, 25.0, false, false, false, false, false, 24.7, 25.5, false}},
}
-- The nearest and the farthest cloth along a ray from the middle of the chest.
local function cloth(from, way)
    local close, far
    for _, part in ipairs(shape) do
        local v, t = part.v, part.t
        for i = 1, #t, 3 do
            local a, b, c = t[i] * 8, t[i + 1] * 8, t[i + 2] * 8
            local e1x, e1y, e1z = v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3]
            local e2x, e2y, e2z = v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3]
            local px, py, pz = way.y * e2z - way.z * e2y, way.z * e2x - way.x * e2z, way.x * e2y - way.y * e2x
            local det = e1x * px + e1y * py + e1z * pz
            if math.abs(det) > 1e-9 then
                local sx, sy, sz = from.x - v[a + 1], from.y - v[a + 2], from.z - v[a + 3]
                local u = (sx * px + sy * py + sz * pz) / det
                local qx, qy, qz = sy * e1z - sz * e1y, sz * e1x - sx * e1z, sx * e1y - sy * e1x
                local w = (way.x * qx + way.y * qy + way.z * qz) / det
                local away = (e2x * qx + e2y * qy + e2z * qz) / det
                if u >= -1e-6 and w >= -1e-6 and u + w <= 1 + 1e-6 and away > 0 then
                    close, far = math.min(close or away, away), math.max(far or away, away)
                end
            end
        end
    end
    return close, far
end
-- The hanging hand of the driver as it really is, standing and with the hand of a crouching one.
for _, high in ipairs({94, 84, 47, 37}) do
    kit.reset()
    buckets = {}
    local figure = object()
    figure.component, figure.actor = body({scale = 100, axes = passenger}), object()
    function figure.component:bone(name)
        return {point = plus(self.at, ue.rotate(self:whole(), {x = 32, y = 1, z = high})), turn = ue.multiply(self:whole(), {x = -0.4580, y = 0.5157, z = 0.6654, w = -0.2857})}
    end
    figure.component.yaw = 60
    kit.dress({}, "peer", figure, 1, {x = 0, y = 0, z = 0}, 1e9, now)
    local point, palm = carries(buckets[1], figure.component, "driver, hand at " .. high)
    local wrist = figure.component:bone("hand_l").point
    assert(wrist.z - palm.z > 8 and wrist.z - palm.z < 11, "the palm is under the wrist")
    local away = ue.rotate(ue.inverse(figure.component:whole()), plus(point, times(figure.component.at, -1)))
    assert(away.x - 18.5 > 24, "the bucket is in his leg, " .. away.x)
end
local least, most = math.huge, 0
for _, ring in ipairs(BODY) do
    local up = math.rad(math.max(0, ring[1] - BELT))
    for index, reach in ipairs(ring[2]) do
        if reach then
            local around = math.rad(30 * (index - 1))
            -- A thousandth aside, so that no ray goes along an edge.
            local close, far = cloth({x = math.min(ring[1], BELT) + 0.001, y = AXIS, z = 0.001},
                {x = math.sin(up), y = math.cos(up) * math.cos(around), z = math.cos(up) * math.sin(around)})
            local where = string.format("at %d, %d degrees around", ring[1], 30 * (index - 1))
            assert(close, "no vest " .. where)
            assert(close >= reach + 0.4, string.format("the vest is %.1f cm in the body %s", reach - close, where))
            assert(far <= reach + 6, string.format("the vest is %.1f cm from the body %s", far - reach, where))
            least, most = math.min(least, close - reach), math.max(most, far - reach)
        end
    end
end
if os.getenv("BIS_SHOW") then print(string.format("gap %.1f to %.1f cm", least, most)) end
print("BisGhost Brno vest harness passed")
