-- Dedicated Sandbox fixture on gm_flatgrass; use an empty test server.
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" then return end

local tag = "D6SpatialVerification"
local origin = Vector(-700, 0, -12654)
local up, across = Vector(0, 0, 1), Vector(1, 0, 0)
local checks, failures = 0, 0
local pilot, panel, volume, prop, override
local aim, buttons = Angle(), 0
local started = CurTime()
local stage, actionAt, propPosition = "gravity", started + 0.8
local roofPosition, sawWall, leftOrigin, held

local function check(name, condition, detail)
    checks = checks + 1
    if not condition then failures = failures + 1 end
    MsgN(("[D6 SPATIAL QA] %s | %s%s"):format(condition and "PASS" or "FAIL", name, detail and " | " .. detail or ""))
    return condition
end

local function finish()
    hook.Remove("StartCommand", tag)
    timer.Remove(tag)
    if IsValid(pilot) then pilot:Kick("spatial verification finished") end
    for _, entity in ipairs({panel or NULL, volume or NULL, prop or NULL, override or NULL, held or NULL}) do
        if IsValid(entity) then entity:Remove() end
    end
    MsgN(("[D6 SPATIAL QA] COMPLETE | %d checks | %d failures"):format(checks, failures))
end

local function worldTrace(from, direction)
    return util.TraceLine({start=from, endpos=from+direction*450, mask=MASK_SOLID_BRUSHONLY})
end

local function spawnProp(position)
    local entity = ents.Create("prop_physics")
    if not IsValid(entity) then return end
    entity:SetModel("models/props_c17/oildrum001.mdl")
    entity:SetPos(position)
    entity:Spawn()
    return entity
end

local north, floor, roof = worldTrace(origin, across), worldTrace(origin, -up), worldTrace(origin, up)
if not check("native pavilion BSP provides actual floor, wall, and ceiling",
    north.HitWorld and north.HitNormal.x < -0.99 and floor.HitWorld and floor.HitNormal.z > 0.99
    and roof.HitWorld and roof.HitNormal.z < -0.99) then finish(); return end

volume, panel = D6_Spatial.SpawnKit(origin, Vector(280, 230, 156), origin+Vector(20, -126, 20), Angle(), 1, 1, true)
if not check("authorable field and panel spawn and link", IsValid(volume) and IsValid(panel)
    and panel:GetControlVolume() == volume and D6_Spatial.SurfaceAt(origin) == volume) then finish(); return end
panel.D6_GravityAxes = {1, 5, 0}
override = ents.Create("d6_spatial_volume")
override:SetPos(origin)
override:ConfigureField(Vector(40, 40, 40), 4, 8, false)
override:Spawn()
local acceleration, winning = D6_Spatial.GravityAt(origin)
check("overlapping fields select the higher priority and leave permission independent",
    winning == override and acceleration:Dot(across) < -590 and D6_Spatial.SurfaceAt(origin) == volume)
override:Remove()

pilot = player.CreateNextBot("D6 Spatial Verify")
if not check("a real human-type player controller is available", IsValid(pilot)) then finish(); return end
hook.Add("StartCommand", tag, function(ply, cmd)
    if ply ~= pilot then return end
    cmd:ClearButtons()
    cmd:ClearMovement()
    cmd:SetButtons(buttons)
    cmd:SetForwardMove(bit.band(buttons, IN_FORWARD) ~= 0 and 335 or 0)
    cmd:SetViewAngles(aim)
    ply.D6AngSynced = aim
end)

local function run()
    local now = CurTime()
    if now - started > 14 then
        check("scene completes before watchdog", false, stage .. " at " .. tostring(pilot:GetPos())
            .. ", normal " .. tostring(D6_Spatial.SurfaceNormal(pilot)))
        finish()
        return
    end
    if now < actionAt then return end
    if stage == "gravity" then
        local mins, maxs = D6_Spatial.PlayerHull(pilot)
        local eye = pilot:GetShootPos().z - pilot:GetPos().z
        check("scanner has a compact scaled hull and its native eye fits inside", math.abs(mins.x + 22.4) < 0.1
            and math.abs(maxs.z - 48) < 0.1 and eye > 0 and eye < maxs.z,
            ("%s / Z %.1f"):format(tostring(maxs), eye))
        pilot:SetPos(floor.HitPos + Vector(-22, 14, 3))
        check("panel use changes the local field, world gravity is untouched",
            (function()
                panel:Use(pilot)
                return volume:GetFieldAxis() == 5 and D6_Spatial.GravityAt(origin).y > 590
                    and physenv.GetGravity().z < -590
            end)())
        propPosition = origin + Vector(-65, -45, -16)
        prop, held = spawnProp(propPosition), spawnProp(propPosition+Vector(-64, 0, 0))
        if not check("free and held physics fixtures spawn", IsValid(prop) and IsValid(held)) then finish(); return end
        held.D6_BeingHeld = true
        held:GetPhysicsObject():EnableGravity(false)
        stage, actionAt = "prop", now + 0.63
    elseif stage == "prop" then
        local body, heldBody = prop:GetPhysicsObject(), held:GetPhysicsObject()
        check("free VPhysics accelerates toward the local wall", body:GetVelocity().y > 120
            and prop:GetPos().y - propPosition.y > 25 and not body:IsGravityEnabled(),
            tostring(body:GetVelocity()))
        check("held VPhysics is not taken over by the field", math.abs(heldBody:GetVelocity().y) < 2)
        pilot:SetPos(floor.HitPos + Vector(-28, 0, 2))
        aim = Angle(90, 0, 0)
        pilot.D6Vel = vector_origin
        pilot.D6AngSynced = aim
        stage, actionAt = "attach", now + 0.12
    elseif stage == "attach" then
        check("user surface action attaches to BSP in the field using the actual scanner hull",
            D6_Spatial.ToggleSurface(pilot) and D6_Spatial.SurfaceNormal(pilot).z > 0.95,
            tostring(pilot:GetPos()))
        aim, buttons = Angle(0, 0, 0), IN_FORWARD
        stage = "ascend"
    elseif stage == "ascend" then
        local normal = D6_Spatial.SurfaceNormal(pilot)
        if normal and normal.x < -0.95 then
            if not sawWall then
                sawWall = true
                check("floor-to-wall turn preserves a checked body position", pilot:GetPos().x < north.HitPos.x-14,
                    tostring(pilot:GetPos()))
            end
            aim = Angle(-65, 0, 0)
        end
        if normal and normal.z < -0.95 then
            roofPosition = pilot:GetPos()
            check("wall-to-ceiling turn preserves a checked body position", sawWall
                and roofPosition.z + select(2, D6_Spatial.PlayerHull(pilot)).z < roof.HitPos.z-1, tostring(roofPosition))
            aim, stage, actionAt = Angle(0, 180, 0), "ceiling", now + 0.25
        end
    elseif stage == "ceiling" then
        check("ceiling input runs along the plane while the field points sideways",
            D6_Spatial.SurfaceActive(pilot) and roofPosition.x - pilot:GetPos().x > 40
            and math.abs(pilot:GetPos().z - roofPosition.z) < 3, tostring(pilot:GetPos()))
        leftOrigin = pilot:GetPos()
        buttons, stage, actionAt = IN_JUMP, "detach", now + 0.07
    elseif stage == "detach" then
        buttons, stage, actionAt = 0, "shot", now + 0.32
        check("jump peels off and restores free flight", not D6_Spatial.SurfaceActive(pilot)
            and pilot:GetNWBool("D6On") and pilot:GetPos().z < leftOrigin.z - 1)
    elseif stage == "shot" then
        local toward = (panel:WorldSpaceCenter()-pilot:GetShootPos()):GetNormalized()
        pilot:FireBullets({Num=1, Src=pilot:GetShootPos(), Dir=toward, Spread=vector_origin, Damage=8,
            Distance=2048, Tracer=0})
        stage, actionAt = "restore", now + 0.28
    elseif stage == "restore" then
        local body = prop:GetPhysicsObject()
        check("an actual engine bullet advances linked panel and restores prop gravity",
            volume:GetFieldAxis() == 0 and body:IsGravityEnabled(), tostring(volume:GetFieldAxis()))
        local original = pilot.D6SpatialOriginalHull
        D6_Session.DisableFlight(pilot)
        local mins, maxs = pilot:GetHull()
        local duckMins, duckMaxs = pilot:GetHullDuck()
        check("disabling flight restores ordinary standing, duck, and eye bounds", original and not pilot.D6SpatialOriginalHull
            and mins == original.mins and maxs == original.maxs and duckMins == original.duckMins
            and duckMaxs == original.duckMaxs and pilot:GetViewOffset() == original.view
            and pilot:GetViewOffsetDucked() == original.duckView)
        finish()
    end
end

timer.Create(tag, 0.02, 0, function()
    local ok, message = xpcall(run, debug.traceback)
    if not ok then check("runtime executes without error", false, message); finish() end
end)
