-- Dedicated Sandbox with an empty map. Run with lua_openscript drmd_scenes_verify.lua.
if not SERVER or not game.IsDedicated() or engine.ActiveGamemode() ~= "sandbox" then return end

local map = game.GetMap()
if map ~= "d6_relay_vault" and map ~= "gm_flatgrass" then return end
local id = "D6AuthoredSceneQA"
local prefix = "[D6 Authored Scene QA] "
if timer.Exists(id) then return end

for _, p in ipairs(player.GetAll()) do
    if not p:IsBot() or p:Nick() ~= "SourceTV" then return end
    D6_Session.DisableFlight(p)
    p:Spectate(OBS_MODE_ROAMING)
    p:SetSolid(SOLID_NONE)
end

local pilot = player.CreateNextBot("Abaddon QA")
local checks, failures = 0, 0
local stage, deadline = "start", CurTime() + 13
local entry, outlet, volume, panel, crate, spider, boss, projectile
local aim, moveButtons, firstTransit, firstCrate, panelHit, dodgeStart
local peak, firstHeight = 0, 0

local function check(label, value, detail)
    checks = checks + 1
    if not value then failures = failures + 1 end
    MsgN(prefix .. (value and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. tostring(detail) or ""))
    return value
end

local function fixture(name)
    return ents.FindByName("d6_scene_" .. name)[1]
end

local function finish()
    timer.Remove(id)
    hook.Remove("StartCommand", id)
    D6_Scenes.Clear()
    if IsValid(projectile) then projectile:Remove() end
    timer.Simple(.12, function()
        check("scene cleanup leaves no authored fixtures", #ents.FindByName("d6_scene_*") == 0)
        if IsValid(pilot) then pilot:Kick() end
        MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
    end)
end

hook.Add("StartCommand", id, function(p, cmd)
    if p ~= pilot then return end
    cmd:ClearButtons()
    cmd:ClearMovement()
    if moveButtons then
        cmd:SetButtons(moveButtons)
        if moveButtons == IN_FORWARD then cmd:SetForwardMove(400) end
    end
    if aim then cmd:SetViewAngles(aim) end
end)

local startAt = CurTime() + .55
timer.Create(id, .04, 0, function()
    if not IsValid(pilot) or not pilot:Alive() then
        check("participating pilot is live", false)
        finish()
        return
    end
    if CurTime() > deadline then
        check("scene action completed before timeout", false,
            ("%s x=%.1f y=%.1f z=%.1f"):format(stage, pilot:GetPos().x, pilot:GetPos().y, pilot:GetPos().z))
        finish()
        return
    end

    if stage == "start" then
        if CurTime() < startAt then return end
        local ok, reason = D6_Scenes.Start(pilot, map == "d6_relay_vault" and "vault" or "hopper")
        if not check("production scene opens from Sandbox", ok, ok and map or reason) then finish(); return end
        check("arrival has active 6DOF flight", pilot:GetNWBool("D6On"))
        if map == "gm_flatgrass" then
            boss = fixture("hopper")
            if not check("Hopper and pilot arrive in the open", IsValid(boss)
                and boss:GetPos():DistToSqr(pilot:GetPos()) > 1700 ^ 2) then finish(); return end
            firstHeight, aim, stage = boss:GetPos().z, (boss:GetPos() - pilot:GetPos()):Angle(), "hopper"
            return
        end

        entry, outlet = fixture("wall_gate"), fixture("ceiling_gate")
        volume, panel = fixture("gravity_volume"), fixture("gravity_panel")
        crate, spider = fixture("crate_1"), fixture("vault_spider")
        if not check("mounted wall and ceiling gates are paired",
            IsValid(entry) and IsValid(outlet) and entry:GetLinkedGate() == outlet
            and entry:GetForward().x < -.99 and outlet:GetForward().z < -.99) then finish(); return end
        if not check("three live crates share a switchable field",
            IsValid(crate) and IsValid(fixture("crate_2")) and IsValid(fixture("crate_3"))
            and IsValid(volume) and IsValid(panel) and panel:GetControlVolume() == volume
            and volume:GetFieldAxis() == 1) then finish(); return end
        if not check("compiled Spider spawns on the north ceiling",
            IsValid(spider) and spider:GetSpiderForm() == 1 and spider:GetUp().z < -.98
            and spider:GetModel() == "models/drmd/spider_compact.mdl") then finish(); return end
        local waypoint = D6_NavSurfaceWaypoint(spider, Vector(2200, 1110, 920))
        if not check("authored ceiling route leads into the north wall", waypoint and waypoint.y > .8) then
            finish()
            return
        end

        local face = entry:GetForward()
        local mins, maxs = pilot:GetHull()
        local offset = (mins + maxs) * 0.5
        pilot:SetPos(entry:GetPos() + face * 138 - offset)
        aim = (-face):Angle()
        D6_Gates.SetPlayerView(pilot, aim)
        firstTransit = pilot.D6_GateSequence
        moveButtons, stage = IN_FORWARD, "transit"
    elseif stage == "transit" and pilot.D6_GateSequence ~= firstTransit then
        moveButtons, aim = nil, nil
        if not check("live input crosses from wall to ceiling with rotated view",
            pilot:GetPos().x > 2100 and pilot:GetPos().z > 1100
            and pilot.D6AngSynced:Forward():Dot(outlet:GetForward()) > .98,
            tostring(pilot:GetPos())) then finish(); return end

        local face = entry:GetForward()
        -- Park beside the exit and give the ceiling guard a visible target.
        pilot:SetPos(Vector(2200, 460, 1300))
        pilot.D6Vel, pilot.D6ThrustCur = Vector(), Vector()
        projectile = D6_Wep.FireProjectile({owner = pilot, pos = entry:GetPos() + face * 80,
            dir = -face, speed = 1000, inherit = 0, swept = true, life = 3,
            physRadius = 2, dmgClass = "energy", art = "shot_arcpulse",
            onHit = function() end})
        if not check("production swept projectile starts in the first chamber", IsValid(projectile)) then finish(); return end
        stage = "shot"
    elseif stage == "shot" and IsValid(projectile) and projectile:GetPos().x > 2100 then
        local shotArrived = projectile:GetPos()
        check("projectile emerges along the exit normal", shotArrived.z > 1050 and shotArrived.z < outlet:GetPos().z)
        firstCrate = crate:GetPos()
        local normal = panel:GetForward()
        pilot:FireBullets({Num = 1, Src = panel:WorldSpaceCenter() + normal * 120, Dir = -normal,
            Spread = vector_origin, Tracer = 1, Damage = 12, Distance = 240,
            Callback = function(_, trace) panelHit = trace.Entity == panel end})
        if not check("a real bullet changes the panel from floor to wall",
            panelHit and volume:GetFieldAxis() == 5) then finish(); return end
        stage = "gravity"
    elseif stage == "gravity" and crate:GetPos().y - firstCrate.y >= 90 and IsValid(spider)
        and spider.D6SpiderCombat and spider.D6SpiderCombat.fireUntil > 0 then
        check("free crate slides to the new lower plane", crate:GetPos().y - firstCrate.y >= 90,
            math.Round(crate:GetPos().y - firstCrate.y, 1) .. " SU")
        check("the compact Spider fires live from the ceiling", spider:GetUp().z < -.95)
        pilot:SetPos(Vector(2200, 1030, 880))
        pilot.D6Vel, pilot.D6ThrustCur = Vector(), Vector()
        stage = "surface"
    elseif stage == "surface" and IsValid(spider) and spider:GetSpiderGrounded()
        and spider:GetSurfaceNormal().y < -.95 then
        check("live Spider reaches the vertical surface with planted contacts", spider:GetPos().z > 1000)
        finish()
    elseif stage == "hopper" and IsValid(boss) then
        peak = math.max(peak, boss:GetPos().z - firstHeight)
        if not dodgeStart and boss:GetHopperPhase() == boss.HopperWindup then
            dodgeStart, moveButtons = pilot:GetPos(), IN_MOVERIGHT
        elseif moveButtons and pilot:GetPos():DistToSqr(dodgeStart) >= 220 ^ 2 then
            moveButtons = nil
        end
        if peak > 450 and boss.D6HopperCycle > 0 and boss:GetHopperPhase() == boss.HopperGround
            and boss.D6HopperShots > 0 then
            check("thrust input evades the warning zone",
                dodgeStart and pilot:GetPos():DistToSqr(dodgeStart) >= 180 ^ 2)
            check("Hopper launches the ground round in the actual arena", true, boss.D6HopperShots)
            check("Hopper completes its committed jump and landing", true, math.Round(peak, 1) .. " SU")
            finish()
        end
    end
end)
