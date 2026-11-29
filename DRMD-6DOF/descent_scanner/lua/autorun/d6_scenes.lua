if SERVER then AddCSLuaFile() end

D6_Scenes = {
    {id = "vault", map = "d6_relay_vault", title = "Пространственный полигон",
        hint = "Войдите в настенные ворота, обойдите паука и переключите гравитацию у ящиков."},
    {id = "hopper", map = "gm_flatgrass", title = "Бой с Hopper V1",
        hint = "Уклоняйтесь от прыжка и отвечайте после посадки. Снаряд распадается при ударе о землю."},
    {id = "sixdof", map = "gm_flatgrass", title = "Рой и бронедрон",
        hint = "Разорвите строй роя и меняйте высоту, уходя от огня бронедрона."},
}

if CLIENT then return end

local scenes = D6_Scenes
local active
local up = Vector(0, 0, 1)

local function brush(from, to)
    local hit = util.TraceLine({start = from, endpos = to, mask = MASK_SOLID_BRUSHONLY})
    if hit.HitWorld and not hit.HitSky and not hit.StartSolid then return hit end
end

local function clearAt(ply, pos)
    local mins, maxs = ply:GetHull()
    local hit = util.TraceHull({start = pos, endpos = pos, mins = mins, maxs = maxs,
        mask = MASK_PLAYERSOLID, filter = ply})
    return util.IsInWorld(pos) and not hit.Hit and not hit.StartSolid
end

local function own(set, ent, name)
    if not IsValid(ent) then return end
    ent:SetName("d6_scene_" .. name)
    set[#set + 1] = ent
    return ent
end

local function remove(set)
    local actors = {}
    for _, ent in ipairs(set) do
        if IsValid(ent) then actors[ent] = true end
    end
    for _, class in ipairs({"d6_projectile", "d6_hopper_round"}) do
        for _, shot in ipairs(ents.FindByClass(class)) do
            if actors[shot:GetOwner()] then shot:Remove() end
        end
    end
    for i = #set, 1, -1 do
        if IsValid(set[i]) then set[i]:Remove() end
    end
end

function scenes.Clear()
    if not active then return end
    local set = active
    active = nil
    remove(set)
end

local function crate(set, pos, name)
    local prop = own(set, ents.Create("prop_physics"), name)
    if not IsValid(prop) then return end
    prop:SetModel("models/props_junk/wood_crate001a.mdl")
    local mins, maxs = prop:GetModelBounds()
    local hit = util.TraceHull({start = pos, endpos = pos, mins = mins, maxs = maxs, mask = MASK_SOLID})
    if hit.Hit or hit.StartSolid then return end
    prop:SetPos(pos)
    prop:Spawn()
    local body = prop:GetPhysicsObject()
    if not IsValid(body) then return end
    body:Wake()
    return prop
end

local function vault(ply, set)
    local entry = brush(Vector(1490,-280,103), Vector(1510,-280,103))
    local exit = brush(Vector(2260,-70,1528), Vector(2260,-70,1550))
    local wall = brush(Vector(1770,1130,135), Vector(1770,1165,135))
    if not (entry and exit and wall) then return end

    local route, perch = {}, nil
    local probes = {
        {Vector(2200,720,1490), Vector(2200,720,1550)},
        {Vector(2200,1000,1490), Vector(2200,1000,1550)},
        {Vector(2200,1130,1390), Vector(2200,1170,1390)},
        {Vector(2200,1130,1120), Vector(2200,1170,1120)},
    }
    for index, probe in ipairs(probes) do
        local contact = brush(probe[1], probe[2])
        if not contact then return end
        route[index] = {pos = contact.HitPos, normal = contact.HitNormal}
        if index == 2 then perch = contact end
    end
    local nodes = D6_NavSpawnSurfaceRoute("d6_vault_perch_route", route)
    if not nodes then return end
    for _, node in ipairs(nodes) do set[#set + 1] = node end

    local entrance, outlet = D6_Gates.CreateAuthoredPair(
        entry.HitPos + entry.HitNormal * 1.4, entry.HitNormal:Angle(),
        exit.HitPos + exit.HitNormal * 1.4, exit.HitNormal:Angle())
    own(set, entrance, "wall_gate")
    own(set, outlet, "ceiling_gate")
    if not (IsValid(entrance) and IsValid(outlet)) then return end

    local volume, panel = D6_Spatial.SpawnKit(Vector(2165,711,768), Vector(480,440,768),
        wall.HitPos + wall.HitNormal * 12, wall.HitNormal:Angle(), 1, 10, true)
    own(set, volume, "gravity_volume")
    own(set, panel, "gravity_panel")
    if not (IsValid(volume) and IsValid(panel)) then return end
    panel.D6_GravityAxes = {1, 5}

    for index, pos in ipairs({Vector(1770,704,32), Vector(1852,705,32), Vector(1905,765,32)}) do
        if not IsValid(crate(set, pos, "crate_" .. index)) then return end
    end
    return own(set, D6_Session.SpawnSpider(ply, 1, perch, Vector(0, -1, 0)), "vault_spider")
end

local function flatgrassSite(ply)
    local spawn = ents.FindByClass("info_player_start")[1] or ents.FindByClass("info_player_deathmatch")[1]
    if not IsValid(spawn) then return end
    for _, axis in ipairs({Vector(1,0,0), Vector(-1,0,0), Vector(0,1,0), Vector(0,-1,0)}) do
        local near = spawn:GetPos() + axis * 5200
        local ground = brush(near + up * 2048, near - up * 8192)
        if ground and ground.HitNormal.z > 0.995 then
            local approach = ground.HitPos + axis * 1950
            local pad = brush(approach + up * 256, approach - up * 256)
            local side = axis:Cross(up)
            local left = brush(ground.HitPos + side * 1200 + up * 256, ground.HitPos + side * 1200 - up * 256)
            local right = brush(ground.HitPos - side * 1200 + up * 256, ground.HitPos - side * 1200 - up * 256)
            if pad and left and right and math.abs(pad.HitPos.z - ground.HitPos.z) <= 4
                and math.abs(left.HitPos.z - ground.HitPos.z) <= 4
                and math.abs(right.HitPos.z - ground.HitPos.z) <= 4 then
                local arrival = pad.HitPos + up * 142
                if clearAt(ply, arrival) then return ground.HitPos, arrival end
            end
        end
    end
end

local function swarmBattle(ply, set, floor, arrival)
    local axis = Vector(arrival.x - floor.x, arrival.y - floor.y, 0):GetNormalized()
    local side = axis:Cross(up)
    local bossPosition = floor + axis * 790 + up * 570
    if not own(set, SpawnD6Role("heavy_elite", bossPosition, ply), "sixdof_enforcer") then return false end

    local sweep = floor + axis * 1060
    local leader = SpawnEnemyDrone(ply, "npc_cscanner", "grav", sweep + up * 375)
    if not own(set, leader, "sixdof_grav") then return false end
    for _, flier in ipairs({
        {"assault", side * 240 + up * 235},
        {"interceptor", -side * 255 + up * 515},
        {"artillery", axis * 125 + side * 410 + up * 470},
    }) do
        local role, offset = flier[1], flier[2]
        if not own(set, SpawnD6Role(role, sweep + offset, ply), "sixdof_" .. role) then return false end
    end
    return true, arrival, (bossPosition - arrival):Angle()
end

local build = {
    vault = function(ply, set)
        local arrival = Vector(355, 0, 130)
        if not clearAt(ply, arrival) then return false end
        return IsValid(vault(ply, set)), arrival, Angle(0, -13, 0)
    end,
    hopper = function(ply, set)
        local floor, arrival = flatgrassSite(ply)
        if not floor then return false end
        local boss = own(set, D6_Session.SpawnHopper(ply, floor), "hopper")
        if not IsValid(boss) then return false end
        local direction = floor - arrival
        return true, arrival, direction:Angle()
    end,
    sixdof = function(ply, set)
        local floor, arrival = flatgrassSite(ply)
        if not floor then return false end
        arrival = arrival + up * 240
        if not clearAt(ply, arrival) then return false end
        return swarmBattle(ply, set, floor, arrival)
    end,
}

function scenes.Start(ply, id)
    local selected
    for _, scene in ipairs(scenes) do
        if scene.id == id then selected = scene; break end
    end
    if not selected then return false end
    if game.GetMap() ~= selected.map then return false, "Сначала загрузите карту " .. selected.map .. "." end
    if not D6_Session.IsArena() or not IsValid(ply) or not ply:Alive() then return false end
    if ply:InVehicle() or ply.D6SpiderSession or ply:GetMoveType() ~= MOVETYPE_WALK then
        return false, "Выйдите из транспорта и отключите noclip."
    end

    scenes.Clear()
    local set = {}
    local ok, arrival, angles = build[id](ply, set)
    if not ok then
        remove(set)
        return false, "Не удалось разместить объекты сцены. Освободите место и попробуйте снова."
    end
    active = set
    D6_Mobility.Reset(ply)
    D6_Spatial.ReleaseSurface(ply, false)
    D6_Session.EnableFlight(ply)
    ply.D6Vel = Vector()
    ply.D6ThrustCur = Vector()
    ply:SetLocalVelocity(Vector())
    ply:SetPos(arrival)
    D6_Gates.SetPlayerView(ply, angles)
    return true, selected.title .. ". " .. selected.hint
end

concommand.Add("d6_scene_start", function(ply, _, args)
    if not D6_Session.CanEditWorld(ply) then return end
    if CurTime() < (ply.D6SceneReady or 0) then return end
    ply.D6SceneReady = CurTime() + 1
    local _, info = scenes.Start(ply, args[1])
    if info then ply:ChatPrint("[Abaddon] " .. info) end
end)

concommand.Add("d6_scene_clear", function(ply)
    if D6_Session.CanEditWorld(ply) then scenes.Clear() end
end)
hook.Add("PreCleanupMap", "D6_Scenes", scenes.Clear)
cvars.AddChangeCallback("d6_profile", function()
    if not D6_Session.IsArena() then scenes.Clear() end
end, "D6_Scenes")
