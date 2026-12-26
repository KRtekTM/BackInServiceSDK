local ue = require("ghost_unreal")
local train = require("ghost_train")

local overlay = {}

local actor, actor_world, text_component, current_text

local function status_text(payload)
    local modes = type(payload) == "table" and type(payload.modes) == "table" and payload.modes or {}
    local parts = {}
    if modes.telemetry == true then parts[#parts + 1] = "telemetrie" end
    if modes.multiplayer == true then parts[#parts + 1] = "multiplayer" end
    if #parts == 0 then return nil end
    return "SDK připojeno | " .. table.concat(parts, ", ")
end

function overlay.reset()
    if ue.valid(actor) then ue.destroy(actor) end
    actor, actor_world, text_component, current_text = nil, nil, nil, nil
end

function overlay.tick(world, camera, payload)
    local text = status_text(payload)
    if not text then overlay.reset(); return end
    if not ue.valid(camera) then return end
    local world_key = ue.key(world)
    if actor and actor_world ~= world_key then overlay.reset() end
    if not actor then
        local pose = {
            point = (function()
                local point = ue.result(camera, "GetCameraLocation")
                return point and {x = point.X, y = point.Y, z = point.Z}
            end)(),
            rotation = {pitch = 0, yaw = 0, roll = 0},
        }
        if not pose.point then return end
        actor = ue.spawn(world, "TextRenderActor", pose)
        if not actor then return end
        actor_world = world_key
        text_component = ue.get(actor, "TextRender")
        if not ue.valid(text_component) then overlay.reset(); return end
        ue.call(actor, "SetActorTickEnabled", false)
        ue.call(actor, "SetActorEnableCollision", false)
        ue.call(actor, "SetActorHiddenInGame", false)
        ue.call(text_component, "SetMobility", 2)
        ue.call(text_component, "SetVisibility", true)
        ue.call(text_component, "SetTextRenderColor", {R = 1, G = 1, B = 1, A = 1})
        ue.call(text_component, "SetWorldSize", 22)
        ue.call(text_component, "SetHorizontalAlignment", 1)
        ue.call(text_component, "SetVerticalAlignment", 1)
        local font = ue.object("/Game/GEN3/FONT/Fira/FiraSans-Regular_Font1.FiraSans-Regular_Font1")
        if font then ue.call(text_component, "SetFont", font) end
        ue.attach(actor, camera, {
            point = {x = 500, y = -850, z = 500},
            rotation = {pitch = 0, yaw = 180, roll = 0},
        })
        print("[BisGhost] overlay ready: " .. text)
    end
    if text ~= current_text and train.text(text_component, text) then current_text = text end
end

return overlay
