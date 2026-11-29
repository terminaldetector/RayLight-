-- Empty dedicated Sandbox, gm_flatgrass, default d6_profile auto.
-- Server console: lua_openscript drmd_support_regular_sandbox_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" or engine.ActiveGamemode() ~= "sandbox" then return end
for _, other in ipairs(player.GetAll()) do
    if not other:IsBot() or other:Nick() ~= "SourceTV" then return end
end

local tag, prefix = "D6RegularSandboxSupportSmoke", "[D6 Regular Sandbox Support QA] "
if timer.Exists(tag) then return end
local S = D6_Supports
local checks, failures, inputs, attacks = 0, 0, 0, 0
local pilot, crew, cover, friend, rear, front
local stage, nextAt, deadline = "spawn", CurTime() + 1.0, CurTime() + 34
local view, movement = Angle(), false
local travelStart, travelPeak, walkStart, aimStart, greatestStep
local stock, selection, readiness, originalShots, steadyShots
local impacts, typed = {}, {}
local ordinary = false
local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. tostring(detail) or ""))
    return pass
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand", tag)
    hook.Remove("EntityTakeDamage", tag)
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == pilot then shot:Remove() end
    end
    for _, fixture in ipairs({cover or NULL, friend or NULL, rear or NULL, front or NULL}) do
        if IsValid(fixture) then fixture:Remove() end
    end
    if IsValid(pilot) then pilot:Kick("Regular Sandbox support smoke complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function required(label, passed, detail)
    if check(label, passed, detail) then return true end
    finish()
    return false
end

local function crewNow()
    local out = {}
    for slot = 1, 3 do
        local body = S.GetEntity(pilot, slot)
        if not IsValid(body) or body:GetOwner() ~= pilot then return end
        out[slot] = body
    end
    return out
end

local function sameCrew(nearby)
    for slot, body in ipairs(crew) do
        if not IsValid(body) or S.GetEntity(pilot, slot) ~= body then return false end
        if nearby and body:GetPos():DistToSqr(pilot:GetShootPos()) > nearby ^ 2 then return false end
    end
    return #crew == 3
end

local function checkWeapon(class)
    local selected = pilot:GetActiveWeapon()
    return IsValid(selected) and selected:GetClass() == class
end

local function shotTime()
    local total = 0
    for _, body in ipairs(crew) do total = total + body:GetNWFloat("D6_SupportShotAt", 0) end
    return total
end

local function floor(point)
    local trace = util.TraceLine({start=point + Vector(0, 0, 256), endpos=point - Vector(0, 0, 512), mask=MASK_SOLID_BRUSHONLY})
    return trace.HitWorld and not trace.StartSolid and trace.HitNormal.z > 0.99 and trace.HitPos or nil
end

local function createStockNPC(class, point)
    point = floor(point)
    if not point then return end
    local actor = ents.Create(class)
    if not IsValid(actor) then return end
    actor:SetPos(point + Vector(0, 0, 2))
    actor:Spawn()
    actor:Activate()
    actor:SetMoveType(MOVETYPE_NONE)
    actor:SetMaxHealth(900)
    actor:SetHealth(900)
    return actor
end

local function makeActors()
    local base = pilot:GetPos()
    front = createStockNPC("npc_combine_s", base + Vector(475, 0, 0))
    friend = createStockNPC("npc_citizen", base + Vector(142, -232, 0))
    local slab = floor(base + Vector(262, 0, 0))
    if not slab then return false end
    cover = ents.Create("prop_physics")
    if not IsValid(cover) then return false end
    cover:SetModel("models/hunter/blocks/cube4x4x4.mdl")
    cover:SetPos(slab + Vector(0, 0, 96))
    cover:Spawn()
    local physics = cover:GetPhysicsObject()
    if not IsValid(front) or not IsValid(friend) or not IsValid(physics) then return false end
    physics:EnableMotion(false)
    return true
end

local function countProjectiles()
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == pilot then
            if not shot.D6_SupportShot then ordinary = true end
            if IsValid(shot.D6_SourceSupport) then typed[shot.D6_SourceSupport.D6_SupportKind] = true end
        end
    end
end

local function setupQuiet(now)
    if not required("real neutral and hostile stock NPCs and an opaque hull are mounted", makeActors()) then return end
    stock, selection, readiness, originalShots = pilot:GetAmmoCount(S.Ammo), pilot:GetNW2Int("D6_SupportSelected", 1), {}, shotTime()
    for slot = 1, 3 do readiness[slot] = pilot:GetNW2Float("D6_SupportReady" .. slot, 0) end
    -- Probe removed legacy controls once. This is deliberate negative stimulus.
    concommand.Run(pilot, "d6_support_select", {"3"}, "3")
    concommand.Run(pilot, "d6_support_action", {"3"}, "3")
    concommand.Run(pilot, "d6_support_recall", {"3"}, "3")
    stage, nextAt = "quiet", now + 1.05
end

local function tick()
    local now = CurTime()
    if now > deadline then required("smoke finishes before timeout", false, stage); return end
    if not IsValid(pilot) then required("pilot remains present", false); return end
    countProjectiles()

    if stage == "spawn" and now >= nextAt then
        if not required("normal unprivileged Sandbox spawn gets its wing in default flight, without mode commands",
            not pilot:IsAdmin() and not pilot:IsListenServerHost() and pilot:GetNWBool("D6On") and crewNow()
            and D6_Session.IsArena() and GetConVar("d6_profile"):GetString() == "auto") then return end
        pilot:Give("weapon_physgun")
        pilot:SelectWeapon("weapon_physgun")
        local landing = floor(Vector(5600, 0, -12797))
        if not required("open test lane is real flatgrass BSP", landing ~= nil) then return end
        pilot:SetPos(landing + Vector(0, 0, 165))
        pilot.D6Vel, pilot.D6ThrustCur = Vector(), Vector()
        stage, nextAt = "settle", now + 1.7
    elseif stage == "settle" and now >= nextAt then
        crew = crewNow()
        if not required("wing settles in the open lane while ordinary physgun is equipped",
            crew and sameCrew(235) and checkWeapon("weapon_physgun")) then return end
        travelStart, travelPeak, movement = pilot:GetPos(), 0, true
        stage, nextAt = "cruise", now + 1.7
    elseif stage == "cruise" then
        travelPeak = math.max(travelPeak, pilot.D6Vel and pilot.D6Vel:Length() or 0)
        if now < nextAt then return end
        local moved = pilot:GetPos():Distance(travelStart)
        check("actual flight input reaches cruise and the same wing follows", travelPeak > 320 and moved > 250
            and sameCrew(245) and checkWeapon("weapon_physgun"), ("speed=%.1f SU/s distance=%.1f SU"):format(travelPeak, moved))
        movement, stage, nextAt = false, "brake", now + 1.25
    elseif stage == "brake" and now >= nextAt then
        aimStart, greatestStep = {}, 0
        for slot, body in ipairs(crew) do aimStart[slot] = body:GetPos() - pilot:GetShootPos() end
        view = Angle(-53, 167, 42)
        stage, nextAt = "aim", now + 0.20
    elseif stage == "aim" then
        for slot, body in ipairs(crew) do
            local point = body:GetPos() - pilot:GetShootPos()
            greatestStep = math.max(greatestStep, point:Distance(aimStart[slot]))
            aimStart[slot] = point
        end
        if now < nextAt then return end
        local applied = pilot:EyeAngles()
        check("large idle view turns leave the wing orbit continuous", sameCrew(245) and greatestStep < 18
            and math.abs(math.AngleDifference(applied.y, 0)) > 120 and math.abs(applied.p) > 30,
            ("max relative sample step=%.1f SU yaw=%.0f pitch=%.0f"):format(greatestStep, applied.y, applied.p))
        view = Angle()
        concommand.Run(pilot, "6dof_toggle", {}, "")
        stage, nextAt = "landing", now + 1.1
    elseif stage == "landing" and now >= nextAt then
        if not required("single flight exit keeps the same three live escorts and selected physgun on foot",
            not pilot:GetNWBool("D6On") and pilot:GetMoveType() == MOVETYPE_WALK and pilot:OnGround()
            and S.CanUse(pilot) and sameCrew(245) and checkWeapon("weapon_physgun")) then return end
        pilot:Give("weapon_pistol")
        pilot:SelectWeapon("weapon_pistol")
        walkStart, movement = pilot:GetPos(), true
        stage, nextAt = "walk", now + 0.78
    elseif stage == "walk" and now >= nextAt then
        movement = false
        local moved = pilot:GetPos():Distance(walkStart)
        check("ordinary walking input moves the same wing without changing the selected pistol",
            moved > 75 and sameCrew(245) and checkWeapon("weapon_pistol"), ("distance=%.1f SU"):format(moved))
        stage, nextAt = "settle_walk", now + 0.20
    elseif stage == "settle_walk" and now >= nextAt then
        setupQuiet(now)
    elseif stage == "quiet" and now >= nextAt then
        local unchanged, occluded = true, true
        for slot, body in ipairs(crew) do
            unchanged = unchanged and pilot:GetNW2Float("D6_SupportReady" .. slot, 0) == readiness[slot]
            occluded = occluded and not S.Visible(pilot, body:GetPos(), front, body)
        end
        check("legacy select, activate and recall inputs do not control the wing or consume stock",
            unchanged and stock > 0 and pilot:GetAmmoCount(S.Ammo) == stock
            and pilot:GetNW2Int("D6_SupportSelected", 1) == selection and shotTime() == originalShots)
        if not required("covered hostile and neutral stock citizens do not trigger automatic fire",
            S.IsHostile(pilot, front) and not S.IsHostile(pilot, friend) and occluded and shotTime() == originalShots) then return end
        rear = createStockNPC("npc_combine_s", pilot:GetPos() + Vector(-465, 85, 0))
        if not required("natural stock Combine behind the unchanged view is hostile and visible",
            IsValid(rear) and rear:Disposition(pilot) == D_HT and S.Visible(pilot, pilot:GetShootPos(), rear)
            and (rear:WorldSpaceCenter() - pilot:GetShootPos()):GetNormalized():Dot(pilot:EyeAngles():Forward()) < -0.80) then return end
        stage, nextAt = "rear", now + 3.65
    elseif stage == "rear" and now >= nextAt then
        local count = impacts[rear] or 0
        check("all three default escorts fire hands-off at a rear threat, including Stvor",
            count > 0 and typed.reflector and typed.interceptor and typed.bulwark and not pilot:GetNWBool("D6On"),
            ("rear_hits=%d prism=%s interceptor=%s stvor=%s"):format(count, tostring(typed.reflector), tostring(typed.interceptor), tostring(typed.bulwark)))
        check("neutral and still-covered NPCs remain unhurt during the rear fight",
            friend:Health() == 900 and front:Health() == 900 and not impacts[friend] and not impacts[front])
        rear:Remove()
        cover:Remove()
        steadyShots, stage, nextAt = shotTime(), "retarget", now + 2.9
    elseif stage == "retarget" and now >= nextAt then
        check("escorts autonomously switch to the second stock hostile once cover clears",
            (impacts[front] or 0) > 0 and shotTime() > steadyShots, "front_hits=" .. tostring(impacts[front] or 0))
        check("ordinary weapon and support stock stay unchanged throughout hands-off combat",
            checkWeapon("weapon_pistol") and pilot:GetAmmoCount(S.Ammo) == stock and not ordinary
            and inputs > 0 and attacks == 0, ("commands=%d attacks=%d"):format(inputs, attacks))
        pilot:Spectate(OBS_MODE_ROAMING)
        stage, nextAt = "spectator", now + 0.50
    elseif stage == "spectator" and now >= nextAt then
        check("observer mode releases active support bodies", not S.CanUse(pilot) and not crewNow())
        finish()
    end
end

if not required("production support manager is loaded", S and D6_Session and D6_Wep) then return end
pilot = player.CreateNextBot("Abaddon Ordinary Sandbox")
if not required("unprivileged Sandbox pilot joins", IsValid(pilot)) then return end
pilot:GodEnable()

hook.Add("StartCommand", tag, function(ply, cmd)
    if ply ~= pilot then return end
    inputs = inputs + 1
    if cmd:KeyDown(IN_ATTACK) or cmd:KeyDown(IN_ATTACK2) then attacks = attacks + 1 end
    cmd:ClearButtons()
    cmd:ClearMovement()
    cmd:SetViewAngles(view)
    pilot:SetEyeAngles(view)
    if pilot:GetNWBool("D6On") then pilot.D6AngSynced = view end
    if movement then cmd:SetButtons(IN_FORWARD); cmd:SetForwardMove(320) end
end)
hook.Add("EntityTakeDamage", tag, function(target, info)
    if info:GetAttacker() ~= pilot then return end
    local shot = info:GetInflictor()
    if IsValid(shot) and shot.D6_SupportShot and IsValid(shot.D6_SourceSupport) then
        impacts[target] = (impacts[target] or 0) + 1
    end
end)

timer.Create(tag, 0.02, 0, function()
    local ok, err = xpcall(tick, debug.traceback)
    if not ok then check("runtime error", false, err); finish() end
end)
