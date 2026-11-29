AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

hook.Add("PlayerSpawn", "D6_SpiderModeSpawn", function(ply)
    timer.Simple(0, function()
        if not IsValid(ply) or not ply:Alive() or ply.D6SpiderSession then return end
        local spider = D6_SpiderMode.Enter(ply, ply.D6SpiderPreferredForm or 1)
        if not IsValid(spider) then
            ply:ChatPrint("[Abaddon] Найдите свободную поверхность и выберите корпус в Q → Abaddon → Паук.")
        end
    end)
end)
