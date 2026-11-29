-- Dedicated gm_construct or gm_flatgrass: +gamemode abaddon_spider +sv_hibernate_think 1.
-- Server console: lua_openscript drmd_spider_gamemode_verify.lua
if not SERVER or not game.IsDedicated() then return end
for _, playerEntity in ipairs(player.GetAll()) do
    if not playerEntity:IsBot() or playerEntity:Nick() ~= "SourceTV" then return end
end

local tag, prefix = "D6SpiderGamemodeSmoke", "[D6 Spider Gamemode QA] "
local checks, failures, pilot, body, enemy = 0, 0, nil, nil, nil
local identified, enemyAim, wings, supportHits = false, false, 0, 0
local phase, initialBody, retiredEnemy, originalDrive, reloadCommands = "encounter", nil, nil, nil, 0
local swapFrom, swapNormal, rematchEnemy, heavyBody
local wingBefore, previousEnemy, selectedWeapon, settleUntil, exitCommands
local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. detail or ""))
    return pass
end

local function finish()
    timer.Remove(tag)
    hook.Remove("EntityTakeDamage", tag)
    hook.Remove("StartCommand", tag)
    if originalDrive then hook.Add("StartCommand", "D6_SpiderInput", originalDrive) end
    if IsValid(pilot) then pilot:Kick("Spider gamemode smoke complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function lethalDamage(target, attacker, source)
    local info = DamageInfo()
    info:SetAttacker(attacker)
    info:SetInflictor(source)
    info:SetDamageType(DMG_BULLET)
    info:SetDamage(target:Health() + 100)
    info:SetDamagePosition(target:WorldSpaceCenter())
    target:TakeDamageInfo(info)
end

local function wing()
    local out = {}
    for slot = 1, 3 do
        local support = D6_Supports.GetEntity(pilot, slot)
        if not IsValid(support) or support:GetOwner() ~= pilot then return end
        out[slot] = support
    end
    return out
end

local function walkingWithWing()
    if not pilot:Alive() or pilot:GetMoveType() ~= MOVETYPE_WALK or pilot:GetNoDraw()
        or pilot:IsFlagSet(FL_NOTARGET) or pilot:GetNWBool("D6On") or not D6_Supports.CanUse(pilot) then return false end
    local current = wing()
    if not current or not wingBefore then return false end
    for slot, support in ipairs(current) do
        if support ~= wingBefore[slot] or support:GetPos():DistToSqr(pilot:GetShootPos()) > 260 ^ 2 then return false end
    end
    return true
end

local map = game.GetMap()
if not check("engine starts registered standalone abaddon_spider",
    engine.ActiveGamemode() == "abaddon_spider" and (map == "gm_construct" or map == "gm_flatgrass"),
    engine.ActiveGamemode() .. " on " .. map) then
    finish()
    return
end
pilot = player.CreateNextBot("Abaddon Spider Gamemode QA")
if not check("unprivileged native pilot joins", IsValid(pilot) and not pilot:IsAdmin()) then finish(); return end

originalDrive = (hook.GetTable().StartCommand or {}).D6_SpiderInput
if not check("production Spider command consumer is loaded", isfunction(originalDrive)) then finish(); return end
hook.Remove("StartCommand", "D6_SpiderInput")
hook.Add("StartCommand", tag, function(ply, cmd)
    if ply == pilot then
        cmd:ClearButtons()
        cmd:ClearMovement()
        if phase == "reload" then
            cmd:SetButtons(IN_RELOAD)
            reloadCommands = reloadCommands + 1
        elseif phase == "exit_key" then
            cmd:SetButtons(IN_USE)
            exitCommands = exitCommands + 1
        end
    end
    return originalDrive(ply, cmd)
end)

local started, deadline = CurTime(), CurTime() + 29
hook.Add("EntityTakeDamage", tag, function(victim, info)
    if victim ~= enemy or info:GetAttacker() ~= pilot then return end
    local source = info:GetInflictor()
    if IsValid(source) and (source:GetClass() == "d6_support"
        or IsValid(source.D6_SourceSupport) and source.D6_SupportShot) then supportHits = supportHits + 1 end
end)

timer.Create(tag, 0.05, 0, function()
    local now = CurTime()
    body = IsValid(pilot) and pilot:GetNW2Entity("D6_PilotedSpider")
    if not identified then
        if not IsValid(body) and now < deadline then return end
        if not check("normal PlayerSpawn automatically assigns a valid compact Spider to the pilot",
            IsValid(body) and body:GetClass() == "d6_spider_turret" and body:GetSpiderForm() == 1
            and body:GetSpiderPilot() == pilot and pilot.D6SpiderSession and body:GetSpiderGrounded()) then
            finish()
            return
        end
        identified = true
        check("standalone mode does not activate the ordinary spacecraft",
            not pilot:GetNWBool("D6On") and pilot:GetMoveType() == MOVETYPE_NONE and pilot:GetNoDraw())
    end
    local session = IsValid(pilot) and pilot.D6SpiderSession
    if session and IsValid(session.enemy) then enemy = session.enemy end
    if phase == "destroy_enemy" then
        local offered = IsValid(initialBody) and initialBody:GetNW2Bool("D6_SpiderRematch")
        if now < deadline and (IsValid(retiredEnemy) or not offered) then return end
        if not check("lethal enemy hit completes destroy animation and exposes the replay prompt",
            not IsValid(retiredEnemy) and offered) then finish(); return end
        phase = "reload"
        return
    elseif phase == "reload" then
        if now < deadline and (not IsValid(enemy) or enemy == retiredEnemy) then return end
        if not check("real reload command starts the next duel with the same occupied body",
            reloadCommands > 0 and IsValid(enemy) and enemy ~= retiredEnemy and enemy:GetSpiderForm() == 2
            and body == initialBody and body:GetSpiderPilot() == pilot and not body:GetNW2Bool("D6_SpiderRematch"),
            string.format("reload_commands=%d new_enemy=%s", reloadCommands, tostring(enemy))) then finish(); return end
        swapFrom, swapNormal, rematchEnemy = body:GetPos(), body:GetSurfaceNormal(), enemy
        phase = "swap"
        concommand.Run(pilot, "d6_spider_mode", {"heavy"}, "heavy")
        return
    elseif phase == "swap" then
        if now < deadline and (IsValid(initialBody) or IsValid(rematchEnemy)) then return end
        local displacement = IsValid(body) and body:GetPos():Distance(swapFrom) or math.huge
        if not check("normal form swap places the occupied heavy on nearby support and clears the previous duel",
            not IsValid(initialBody) and not IsValid(rematchEnemy) and IsValid(body) and body:GetSpiderForm() == 2
            and body:GetSpiderPilot() == pilot and body:GetSpiderGrounded() and body:GetSurfaceNormal():Dot(swapNormal) > 0.95
            and displacement < 200, ("displacement=%.1f SU"):format(displacement)) then finish(); return end
        heavyBody, phase = body, "heavy_encounter"
        return
    elseif phase == "heavy_encounter" then
        if not IsValid(enemy) and now < deadline then return end
        if not check("heavy piloted form receives its own compact opponent",
            IsValid(enemy) and enemy:GetSpiderForm() == 1 and not IsValid(enemy:GetSpiderPilot())) then finish(); return end
        wingBefore, previousEnemy, exitCommands = wing(), enemy, 0
        phase = "exit_key"
        return
    elseif phase == "exit_key" then
        if session and now < deadline then return end
        phase, settleUntil = "walk_after_exit", now + 1.0
        return
    elseif phase == "walk_after_exit" then
        if now < settleUntil then return end
        if not check("real E exits Spider mode and the same three escorts move back to the ordinary pawn",
            exitCommands > 0 and not IsValid(heavyBody) and not IsValid(previousEnemy) and not IsValid(body)
            and not session and walkingWithWing(), tostring(exitCommands) .. " input commands") then finish(); return end
        pilot:Give("weapon_physgun")
        pilot:SelectWeapon("weapon_physgun")
        phase, settleUntil = "reenter", now + 0.30
        return
    elseif phase == "reenter" then
        if now < settleUntil then return end
        selectedWeapon = pilot:GetActiveWeapon()
        concommand.Run(pilot, "d6_spider_mode", {"heavy"}, "heavy")
        heavyBody = pilot:GetNW2Entity("D6_PilotedSpider")
        if not check("normal Spider entry preserves the ordinary active weapon chosen by the player",
            IsValid(selectedWeapon) and selectedWeapon:GetClass() == "weapon_physgun" and pilot:GetActiveWeapon() == selectedWeapon
            and IsValid(heavyBody) and heavyBody:GetSpiderPilot() == pilot) then finish(); return end
        phase = "second_heavy_encounter"
        return
    elseif phase == "second_heavy_encounter" then
        if (not IsValid(enemy) or enemy == previousEnemy) and now < deadline then return end
        if not check("returned heavy receives a fresh opponent", IsValid(enemy) and enemy ~= previousEnemy) then finish(); return end
        phase, settleUntil = "destroy_pilot", now + 1.0
        lethalDamage(heavyBody, enemy, enemy)
        return
    elseif phase == "destroy_pilot" then
        if now < deadline and (now < settleUntil or IsValid(heavyBody) or IsValid(enemy) or not walkingWithWing()) then return end
        check("destroyed piloted Spider clears the duel while its escorts and selected weapon remain with the player",
            not IsValid(heavyBody) and not IsValid(enemy) and not IsValid(body) and not session and walkingWithWing()
            and pilot:GetActiveWeapon() == selectedWeapon)
        finish()
        return
    end
    if IsValid(enemy) and IsValid(body) then
        for _, mount in ipairs(enemy.D6SpiderCombat and enemy.D6SpiderCombat.mounts or {}) do
            if mount.target == body or mount.aimTarget == body then enemyAim = true end
        end
    end
    if IsValid(pilot) and D6_Supports then
        local count = 0
        for slot = 1, 3 do
            local support = D6_Supports.GetEntity(pilot, slot)
            if IsValid(support) and support:GetOwner() == pilot then count = count + 1 end
        end
        wings = math.max(wings, count)
    end
    if now < deadline and not (now >= started + 5 and IsValid(enemy) and enemyAim and wings == 3 and supportHits > 0) then return end
    if not check("automatic encounter spawns the unoccupied hostile opposite Spider form",
        IsValid(enemy) and enemy:GetClass() == "d6_spider_turret" and enemy:GetSpiderForm() == 2
        and not IsValid(enemy:GetSpiderPilot()) and enemyAim,
        string.format("enemy=%s target_acquired=%s", tostring(enemy), tostring(enemyAim))) then finish(); return end
    check("three real support bodies join the Spider wing and damage its enemy autonomously",
        wings == 3 and supportHits > 0, string.format("bodies=%d attributed_hits=%d", wings, supportHits))
    initialBody, retiredEnemy, phase = body, enemy, "destroy_enemy"
    lethalDamage(retiredEnemy, pilot, initialBody)
end)
