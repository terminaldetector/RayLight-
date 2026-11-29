D6_SpiderEffects = D6_SpiderEffects or {}

local glow = Material("sprites/light_glow02_add")
local green = Color(90, 244, 99)
local cyan = Color(70, 207, 255)
local compact = {"muzzle"}
local heavy = {"muzzle_l", "muzzle_r"}

function D6_SpiderEffects.Draw(ent)
    local isHeavy = ent:GetSpiderForm() == 2
    local now = CurTime()
    local color, charge = isHeavy and cyan or green, isHeavy and 0.42 or 0.27
    for _, name in ipairs(isHeavy and heavy or compact) do
        local remaining = ent:GetNW2Float("D6_SpiderCharge_" .. name, 0) - now
        if remaining <= 0 then continue end
        local id = ent:LookupAttachment(name)
        local socket = id > 0 and ent:GetAttachment(id)
        if socket then
            local size = 9 + 14 * math.Clamp(1 - remaining / charge, 0, 1)
            render.SetMaterial(glow)
            render.DrawSprite(socket.Pos + socket.Ang:Forward() * 2, size, size, color)
        end
    end
end
