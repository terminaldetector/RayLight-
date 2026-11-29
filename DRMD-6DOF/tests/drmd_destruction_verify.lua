-- Dedicated Sandbox, empty gm_flatgrass, sv_hibernate_think 1.
-- Copy to garrysmod/lua and run: lua_openscript drmd_destruction_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" then return end
for _, ply in ipairs(player.GetAll()) do
    if not ply:IsBot() or ply:Nick() ~= "SourceTV" then return end
end

local tag, prefix = "D6ActorDestructionSmoke", "[D6 Destruction QA] "
if timer.Exists(tag) then return end
local checks, failures, pilots = 0, 0, {}
local actors, killed = {}, {}
local inflictor, cleanup

local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS | " or "FAIL | ") .. label .. (detail and (" | " .. detail) or ""))
    return pass
end

local function finish()
    timer.Remove(tag)
    hook.Remove("OnNPCKilled", tag)
    hook.Remove("StartCommand", tag)
    for _, state in ipairs(actors) do if IsValid(state.body) then state.body:Remove() end end
    if IsValid(inflictor) then inflictor:Remove() end
    if IsValid(cleanup) then cleanup:Remove() end
    for _, ply in ipairs(pilots) do if IsValid(ply) then ply:Kick("Destruction QA complete") end end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function floor(x, y)
    return util.TraceLine({start=Vector(x,y,-12350), endpos=Vector(x,y,-12950), mask=MASK_SOLID_BRUSHONLY})
end

local function register(label, body, owner, sequence)
    if not check(label .. " spawns through production factory", IsValid(body)) then return false end
    local state = {
        name=label, body=body, owner=owner, sequence=sequence, origin=body:GetPos(), angle=body:GetAngles(),
        cycle=0, fall=0, roll=0,
    }
    actors[#actors + 1] = state
    killed[body] = {count=0}
    return true
end

local function lethal(state)
    local body = state.body
    local info = DamageInfo()
    info:SetAttacker(state.owner)
    info:SetInflictor(inflictor)
    info:SetDamageType(DMG_GENERIC)
    info:SetDamage(100000)
    body:TakeDamageInfo(info)
    if IsValid(body) then body:TakeDamageInfo(info) end
end

hook.Add("OnNPCKilled", tag, function(body, attacker, source)
    local event = killed[body]
    if not event then return end
    event.count = event.count + 1
    event.attacker, event.source = attacker, source
end)

if not check("production actor death code is available", D6_ActorDestruction and D6_Session and D6_Actors) then finish(); return end
pilots = {player.CreateNextBot("Destruction credit A"), player.CreateNextBot("Destruction credit B")}
if not check("two dedicated pilots connected", IsValid(pilots[1]) and IsValid(pilots[2])) then finish(); return end
for _, ply in ipairs(pilots) do ply:GodEnable() end
hook.Add("StartCommand", tag, function(ply, cmd)
    if ply == pilots[1] or ply == pilots[2] then cmd:ClearButtons(); cmd:ClearMovement() end
end)

timer.Simple(0.35, function()
    local one, two = pilots[1], pilots[2]
    inflictor = ents.Create("info_target")
    if not check("separate inflictor is valid", IsValid(inflictor)) then finish(); return end
    inflictor:Spawn()
    local hopper = D6_Session.SpawnHopper(one, floor(6200, 0).HitPos)
    local compact = D6_Session.SpawnSpider(two, 1, floor(4470, -1000), Vector(1,0,0))
    local heavy = D6_Session.SpawnSpider(one, 2, floor(4470, 1000), Vector(1,0,0))
    local drone = SpawnD6Role("assault", floor(3650, 0).HitPos + Vector(0,0,240), nil)
    local validHopper = register("Hopper", hopper, one, "destroy")
    local validCompact = register("compact Spider", compact, two, "destroy")
    local validHeavy = register("heavy Spider", heavy, one, "destroy")
    local validDrone = register("regular combat drone", drone, two)
    if not (validHopper and validCompact and validHeavy and validDrone) then finish(); return end
    cleanup = D6_Actors.Create()
    if IsValid(cleanup) then
        cleanup:SetPos(Vector(3500, -1600, -12620))
        cleanup:Spawn()
        killed[cleanup] = {count=0}
        cleanup:Remove()
    end
    local beforeClouds = #ents.FindByClass("d6_energy_cloud")
    local started, final = CurTime(), CurTime()
    for _, state in ipairs(actors) do
        local body = state.body
        lethal(state)
        local expires = IsValid(body) and body:GetNWFloat("D6_DestructionEnds", 0) or 0
        final = math.max(final, expires)
        check(state.name .. " becomes a live non-solid visual corpse and immediately leaves combat",
            IsValid(body) and body:Health() == 0 and body:GetSolid() == SOLID_NONE and not D6_Actors.IsCombat(body)
            and expires > started + 0.5 and body:GetNWFloat("D6_DestructionStarted", 0) >= started - 0.02)
        local event = killed[body]
        check(state.name .. " credits exact attacker and inflictor only once", event.count == 1
            and event.attacker == state.owner and event.source == inflictor)
        if state.sequence then
            local sequence = IsValid(body) and body:LookupSequence(state.sequence) or -1
            check(state.name .. " starts its authored destroy clip at native duration", sequence >= 0
                and body:GetSequence() == sequence and math.abs(expires - started - body:SequenceDuration(sequence)) < 0.03,
                ("duration=%.3fs"):format(expires - started))
        end
    end
    check("existing cargo rewards arrive exactly once for Hopper and the drone", #ents.FindByClass("d6_energy_cloud") == beforeClouds + 2)

    timer.Create(tag, 0.02, 0, function()
        local now = CurTime()
        for _, state in ipairs(actors) do
            local body = state.body
            if IsValid(body) then
                state.cycle = math.max(state.cycle, body:GetCycle())
                if not state.sequence then
                    local angles = body:GetAngles()
                    state.roll = math.max(state.roll, math.abs(math.AngleDifference(angles.r, state.angle.r)))
                    state.fall = math.max(state.fall, state.origin.z - body:GetPos().z)
                end
            end
        end
        if now < final + 0.18 then return end
        for _, state in ipairs(actors) do
            local animated = state.sequence and state.cycle > 0.65 or not state.sequence and state.roll > 35 and state.fall > 35
            local detail = state.sequence and ("max_cycle=%.3f"):format(state.cycle)
                or ("fall=%.1f SU, roll=%.1f degrees"):format(state.fall, state.roll)
            check(state.name .. " animates before automatic removal without a repeated kill",
                animated and not IsValid(state.body) and killed[state.body].count == 1, detail)
        end
        check("explicit cleanup causes no kill notification or extra cargo", killed[cleanup] and killed[cleanup].count == 0
            and #ents.FindByClass("d6_energy_cloud") == beforeClouds + 2)
        finish()
    end)
end)
