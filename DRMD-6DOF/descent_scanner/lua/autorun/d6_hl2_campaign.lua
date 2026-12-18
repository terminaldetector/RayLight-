-- The stock HL2 campaign keeps its walking player, map logic and transition entities.
if SERVER then AddCSLuaFile() end

local C = D6_Campaign
local enabled = CreateConVar("d6_campaign_enabled", game.SinglePlayer() and "1" or "0",
    FCVAR_REPLICATED, "Enable the Abaddon arsenal and patrols on stock HL2 maps in Sandbox", 0, 1)
local map = game.GetMap():lower()
local chapters = {
    d1_trainstation = true, d1_canals = true, d1_eli = true, d1_town = true,
    d2_coast = true, d2_prison = true, d3_c17 = true, d3_citadel = true, d3_breen = true,
}
local chapter = map:match("^(d[123]_%w+)_%d+%a?$")

function C.IsEnabled()
    return chapters[chapter] == true and enabled:GetBool()
        and engine.ActiveGamemode() == "sandbox" and D6_Session.Profile() == "campaign"
end

if CLIENT or not chapters[chapter] then return end

local stockWeapons = {
    "weapon_crowbar", "weapon_physcannon", "weapon_pistol", "weapon_357",
    "weapon_smg1", "weapon_ar2", "weapon_shotgun", "weapon_crossbow",
    "weapon_frag", "weapon_rpg", "weapon_bugbait",
}
local reserves = {
    Pistol = 150, ["357"] = 12, SMG1 = 225, SMG1_Grenade = 3,
    AR2 = 60, AR2AltFire = 3, Buckshot = 30, XBowBolt = 10, Grenade = 5, RPG_Round = 3,
}

local function grant(ply)
    for _, class in ipairs(stockWeapons) do
        if not ply:HasWeapon(class) then ply:Give(class) end
    end
    for ammo, target in pairs(reserves) do
        local amount = target - ply:GetAmmoCount(ammo)
        if amount > 0 then ply:GiveAmmo(amount, ammo, true) end
    end
    -- Includes the phase gun and grants shared ammo families only once.
    D6_Session.GiveLoadout(ply, true)
end

local function canAct(ply)
    return IsValid(ply) and ply:Alive() and ply:GetObserverMode() == OBS_MODE_NONE
        and not ply:IsFrozen() and not ply:InVehicle() and ply:GetViewEntity() == ply
        and ply:GetMoveType() == MOVETYPE_WALK and not ply:IsFlagSet(FL_ATCONTROLS)
end

local pilots, patrol = {}, {}
local nextWave = 0

local function reset()
    for npc in pairs(patrol) do
        if IsValid(npc) then npc:Remove() end
    end
    pilots, patrol, nextWave = {}, {}, 0
end

local function activeCount()
    local count = 0
    for npc in pairs(patrol) do
        if IsValid(npc) and not npc.D6_Dead and npc:Health() > 0 then
            count = count + 1
        else
            patrol[npc] = nil
        end
    end
    return count
end

-- Reuse the campaign's landmark, brush and hull checks. The two light roles
-- fit the 22-unit probe. A narrow corridor can admit a single attacker.
local formations = {
    {distance = 590, units = {"assault", "interceptor"}},
    {distance = 350, units = {"assault"}},
}

local function spawn(ply, manual, variant)
    if D6_EnemyAI.PlayerBody(ply) ~= ply then return 0 end
    local count = activeCount()
    if count >= 3 or (not manual and (count > 0 or CurTime() < nextWave)) then return 0 end
    local spawned = 0
    local choices = variant and {{distance = 350, units = {variant}}} or formations
    for _, section in ipairs(choices) do
        if count + #section.units <= 3 then
            for _, slot in ipairs(C.Layout(ply, section)) do
                local npc = SpawnD6Role(slot.variant, slot.pos, ply)
                if IsValid(npc) then
                    patrol[npc] = true
                    spawned = spawned + 1
                end
            end
        end
        if spawned > 0 then break end
    end
    if spawned > 0 then nextWave = CurTime() + 60 end
    return spawned
end

local function equip(ply)
    grant(ply)
    pilots[ply] = {origin = ply:GetPos(), ready = CurTime() + (map == "d1_trainstation_01" and 30 or 10)}
end

-- Wait out introductory cameras and map transitions. Never replenish on a
-- timer while playing. Patrols appear only after the player advances.
timer.Create("D6_HL2Campaign", 1, 0, function()
    if not C.IsEnabled() then
        if next(pilots) or next(patrol) then reset() end
        return
    end
    for _, ply in ipairs(player.GetHumans()) do
        if canAct(ply) then
            local state = pilots[ply]
            if not state then
                equip(ply)
            elseif chapter ~= "d3_breen" and CurTime() >= state.ready
                and ply:GetPos():DistToSqr(state.origin) >= 256^2 then
                state.ready = CurTime() + 3
                if spawn(ply, false) > 0 then
                    state.origin = ply:GetPos()
                    state.ready = CurTime() + 60
                end
            end
        end
    end
end)

local function forget(ply) pilots[ply] = nil end
hook.Add("PlayerSpawn", "D6_HL2CampaignSpawn", forget)
hook.Add("PlayerDisconnected", "D6_HL2CampaignDisconnect", forget)
hook.Add("PostCleanupMap", "D6_HL2CampaignCleanup", reset)

local function commandAllowed(ply)
    if not D6_Session.CanEditWorld(ply) or not canAct(ply) then return false end
    if C.IsEnabled() then return true end
    ply:ChatPrint("[Abaddon] Требуется Sandbox, профиль campaign и d6_campaign_enabled 1.")
    return false
end

concommand.Add("d6_campaign_arsenal", function(ply)
    if not commandAllowed(ply) then return end
    if pilots[ply] then grant(ply) else equip(ply) end
    ply:ChatPrint("[Abaddon] Выдан арсенал HL2 и Abaddon.")
end)

concommand.Add("d6_campaign_spawn", function(ply, _, args)
    if not commandAllowed(ply) or CurTime() < (ply.D6_CampaignSpawnAt or 0) then return end
    ply.D6_CampaignSpawnAt = CurTime() + 1
    local variant = args[1]
    if variant and variant ~= "assault" and variant ~= "interceptor" then
        ply:ChatPrint("[Abaddon] d6_campaign_spawn [assault|interceptor]")
        return
    end
    local count = spawn(ply, true, variant)
    ply:ChatPrint(count > 0 and ("[Abaddon] Дронов вызвано: " .. count)
        or "[Abaddon] Проверьте свободное место, доступность цели и лимит в 3 дрона.")
end)
