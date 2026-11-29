-- A playable Spider uses the same contact solver, rig and turrets as its NPC.
if SERVER then AddCSLuaFile() end
D6_SpiderMode = {}
local M = D6_SpiderMode
local pilotKey = "D6_PilotedSpider"

-- UserCmd yaw/pitch are local to a frame transported across the contact surface.
-- Turning the hull towards WASD must not rotate the camera a second time.
local function viewBasis(spider, input)
    local normal, forward = spider:GetSurfaceNormal(), spider:GetSpiderFrameForward()
    if normal:LengthSqr() < 0.5 then normal = vector_up end
    if forward:LengthSqr() < 0.5 then forward = spider:GetForward() end
    local yaw = math.rad(input.y)
    local heading = forward * math.cos(yaw) - forward:Cross(normal) * math.sin(yaw)
    local right = heading:Cross(normal)
    local pitch = math.rad(math.Clamp(input.p, -85, 85))
    local aim = heading * math.cos(pitch) - normal * math.sin(pitch)
    return heading, right, aim, aim:AngleEx(right:Cross(aim))
end

local function cameraOrigin(ply, spider, aim)
    local heavy = spider:GetSpiderForm() == 2
    local normal = spider:GetSurfaceNormal()
    local pivot = spider:GetPos() + normal * (heavy and 24 or 15)
    local clip = util.TraceHull({
        start = pivot, endpos = pivot - aim * (heavy and 205 or 155) + normal * (heavy and 40 or 32),
        mins = Vector(-4,-4,-4), maxs = Vector(4,4,4), mask = MASK_SOLID, filter = {ply, spider},
    })
    return clip.HitPos + (clip.Hit and clip.HitNormal * 2 or vector_origin)
end

if CLIENT then
    hook.Add("CalcView", "D6_SpiderView", function(ply, _, angles, fov)
        local spider = ply:GetNW2Entity(pilotKey)
        if not IsValid(spider) or not spider.GetSpiderFrameForward then return end
        local _, _, aim, look = viewBasis(spider, angles)
        return {origin=cameraOrigin(ply, spider, aim), angles=look, fov=fov, drawviewer=true}
    end)
    hook.Add("PreDrawViewModel", "D6_SpiderViewModel", function(_, ply)
        if IsValid(ply:GetNW2Entity(pilotKey)) then return true end
    end)
    hook.Add("HUDShouldDraw", "D6_SpiderHUD", function(name)
        if (name == "CHudAmmo" or name == "CHudSecondaryAmmo" or name == "CHudCrosshair")
            and IsValid(LocalPlayer():GetNW2Entity(pilotKey)) then return false end
    end)
    hook.Add("HUDPaint", "D6_SpiderPilot", function()
        local pilot = LocalPlayer()
        local spider = pilot:GetNW2Entity(pilotKey)
        if not IsValid(spider) then return end
        if D6_SupportUI then D6_SupportUI.PaintHUD(ScrW(), ScrH(), D6_SupportUI.Snapshot(pilot)) end
        local x, y = ScrW()/2, ScrH()/2
        surface.SetDrawColor(230,245,238,220)
        surface.DrawLine(x-7,y,x-3,y); surface.DrawLine(x+3,y,x+7,y)
        surface.DrawLine(x,y-7,x,y-3); surface.DrawLine(x,y+3,x,y+7)
        local form = spider:GetSpiderForm() == 2 and "Заградитель" or "Засадник"
        draw.SimpleTextOutlined(form .. "   " .. spider:Health() .. " / " .. spider:GetMaxHealth(),
            "Trebuchet24", x, ScrH()-72, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, color_black)
        local help = spider:GetNW2Bool("D6_SpiderRematch") and "R · новый поединок    E · выход"
            or "WASD · шаг    ЛКМ · огонь    E · выход"
        draw.SimpleTextOutlined(help, "DermaDefaultBold",
            x, ScrH()-47, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, color_black)
    end)
    return
end

local function groundAt(ply, point, normal, filter)
    return util.TraceLine({start=point + normal * 60, endpos=point - normal * 400,
        mask=MASK_SOLID_BRUSHONLY, filter=filter or ply})
end

local function createBody(ply, form, picked)
    if picked then return D6_Session.SpawnSpider(ply, form, picked) end
    local previous = ply.D6SpiderSession and ply.D6SpiderSession.spider
    if IsValid(previous) then
        local normal, forward = previous:GetSurfaceNormal(), previous:GetSurfaceForward()
        local right = forward:Cross(normal)
        for _, offset in ipairs({right, -right, forward, -forward}) do
            local near = previous:GetPos() + offset * 165
            local replacement = D6_Session.SpawnSpider(ply, form, groundAt(ply, near, normal), forward)
            if IsValid(replacement) then return replacement end
        end
        return
    end
    local eyeTrace = ply:GetEyeTrace()
    if eyeTrace.Hit and eyeTrace.HitPos:DistToSqr(ply:GetShootPos()) <= 420^2 then
        local spider = D6_Session.SpawnSpider(ply, form, eyeTrace)
        if IsValid(spider) then return spider end
    end
    local yaw = Angle(0, ply:EyeAngles().y, 0)
    for _, offset in ipairs({yaw:Forward(), yaw:Right(), -yaw:Right(), -yaw:Forward()}) do
        local tr = groundAt(ply, ply:GetPos() + offset*164, vector_up)
        local spider = D6_Session.SpawnSpider(ply, form, tr)
        if IsValid(spider) then return spider end
    end
end

local function startEncounter(ply, state)
    if not IsValid(ply) or ply.D6SpiderSession ~= state or not IsValid(state.spider) then return end
    if IsValid(state.enemy) then return end
    local spider = state.spider
    spider:SetNW2Bool("D6_SpiderRematch", false)
    local normal, forward = spider:GetSurfaceNormal(), spider:GetSurfaceForward()
    local right = forward:Cross(normal)
    local form = spider:GetSpiderForm() == 1 and 2 or 1
    for _, direction in ipairs({forward, right, -right, -forward}) do
        local tr = groundAt(ply, spider:GetPos() + direction*580, normal, {ply, spider})
        local enemy = D6_Session.SpawnSpider(ply, form, tr, -direction)
        if IsValid(enemy) then
            state.enemy = enemy
            enemy:CallOnRemove("D6_SpiderDuel", function(unit)
                if not IsValid(ply) or ply.D6SpiderSession ~= state or not IsValid(spider) then return end
                spider:SetNW2Bool("D6_SpiderRematch", true)
                if unit:Health() <= 0 then ply:ChatPrint("[Abaddon] Паук Альянса уничтожен. R — новый поединок.") end
            end)
            return
        end
    end
    spider:SetNW2Bool("D6_SpiderRematch", true)
    ply:ChatPrint("[Abaddon] Перейдите к свободной площадке и нажмите R для вызова противника.")
end

function M.Enter(ply, form, trace)
    if not IsValid(ply) or not ply:Alive() or ply:InVehicle() or not D6_Session.IsArena() then return end
    local standalone = engine.ActiveGamemode() == "abaddon_spider"
    if not standalone and not D6_Session.CanEditWorld(ply) then return end
    if form ~= 1 and form ~= 2 then return end
    local previous = ply.D6SpiderSession
    if previous and IsValid(previous.spider) and previous.spider:GetSpiderForm() == form then return previous.spider end
    local spider = createBody(ply, form, trace)
    if not IsValid(spider) then return end
    if previous then M.Exit(ply) end

    local state = {spider=spider, flight=ply.D6On == true, move=ply:GetMoveType(), view=ply:EyeAngles(),
        hidden=ply:GetNoDraw(), intangible=bit.band(ply:GetSolidFlags(), FSOLID_NOT_SOLID) ~= 0,
        noTarget=ply:IsFlagSet(FL_NOTARGET), useHeld=ply:KeyDown(IN_USE)}
    if state.flight then D6_Session.DisableFlight(ply) end
    ply.D6SpiderSession, ply.D6SpiderPreferredForm = state, form
    spider:SetSpiderPilot(ply)
    ply:SetNW2Entity(pilotKey, spider)
    ply:SetMoveType(MOVETYPE_NONE)
    ply:SetNoDraw(true)
    ply:SetNotSolid(true)
    ply:AddFlags(FL_NOTARGET)
    ply:SetEyeAngles(angle_zero)
    spider:CallOnRemove("D6_SpiderPilotExit", function()
        if IsValid(ply) and ply.D6SpiderSession == state then M.Exit(ply, true) end
    end)
    if standalone then timer.Simple(1.5, function() startEncounter(ply, state) end) end
    return spider
end

function M.Exit(ply, removing, skipFlight)
    local state = ply.D6SpiderSession
    if not state then return end
    ply.D6SpiderSession = nil
    ply:SetNW2Entity(pilotKey, NULL)
    local spider = state.spider
    if IsValid(spider) and not removing then
        D6_SpiderCombat.ClearPilotInput(spider)
        spider:SetSpiderPilot(NULL)
        spider:Remove()
    end
    if IsValid(state.enemy) then state.enemy:Remove() end
    ply:SetMoveType(state.move)
    ply:SetNoDraw(state.hidden)
    ply:SetNotSolid(state.intangible)
    if not state.noTarget then ply:RemoveFlags(FL_NOTARGET) end
    ply:SetEyeAngles(state.view)
    if state.flight and not skipFlight and ply:Alive() then D6_Session.EnableFlight(ply) end
end

concommand.Add("d6_spider_mode", function(ply, _, args)
    if not IsValid(ply) or not ply:IsPlayer() then return end
    if args[1] == "exit" then M.Exit(ply); return end
    if CurTime() < (ply.D6SpiderSwitchAt or 0) then return end
    ply.D6SpiderSwitchAt = CurTime()+0.5
    local form = ({compact=1,heavy=2})[args[1] or "compact"]
    if not form or not IsValid(M.Enter(ply, form)) then
        ply:ChatPrint("[Abaddon] Нужна свободная опора. В Sandbox режим доступен хозяину или администратору арены.")
    end
end)

hook.Add("StartCommand", "D6_SpiderInput", function(ply, cmd)
    local state = ply.D6SpiderSession
    if not state then return end
    local spider = state.spider
    if not IsValid(spider) or not ply:Alive() then M.Exit(ply, not IsValid(spider)); return end
    local use = cmd:KeyDown(IN_USE)
    if use and not state.useHeld then
        cmd:ClearButtons(); cmd:ClearMovement()
        M.Exit(ply)
        return
    end
    state.useHeld = use
    local reload = cmd:KeyDown(IN_RELOAD)
    if reload and not state.reloadHeld and spider:GetNW2Bool("D6_SpiderRematch")
        and CurTime() >= (state.nextRetry or 0) then
        state.nextRetry = CurTime()+1
        startEncounter(ply, state)
    end
    state.reloadHeld = reload
    local heading, right, aim = viewBasis(spider, cmd:GetViewAngles())
    local movement = heading * cmd:GetForwardMove() + right * cmd:GetSideMove()
    if movement:LengthSqr() > 1 then movement:Normalize() end
    local camera = cameraOrigin(ply, spider, aim)
    local target = util.TraceLine({start=camera, endpos=camera+aim*8192,
        mask=MASK_SHOT, filter={spider,ply}}).HitPos
    spider:SetDesiredMotion(movement, 1)
    spider:SetAimDirection((target - spider:GetPos()):GetNormalized())
    D6_SpiderCombat.SetPilotInput(spider, ply, target, cmd:KeyDown(IN_ATTACK))
    cmd:ClearButtons()
    cmd:ClearMovement()
end)

hook.Add("SetupPlayerVisibility", "D6_SpiderVisibility", function(ply)
    local state = ply.D6SpiderSession
    if state and IsValid(state.spider) then AddOriginToPVS(state.spider:GetPos()) end
end)
hook.Add("EntityTakeDamage", "D6_SpiderParkedPilot", function(ent)
    if ent:IsPlayer() and ent.D6SpiderSession then return true end
end)
hook.Add("PlayerNoClip", "D6_SpiderNoClip", function(ply)
    if ply.D6SpiderSession then return false end
end)
hook.Add("PlayerDeath", "D6_SpiderExitOnDeath", function(ply) M.Exit(ply, false, true) end)
hook.Add("PlayerDisconnected", "D6_SpiderDisconnect", function(ply) M.Exit(ply, false, true) end)
hook.Add("PlayerSilentDeath", "D6_SpiderSilentDeath", function(ply) M.Exit(ply, false, true) end)
hook.Add("PreCleanupMap", "D6_SpiderCleanup", function()
    for _, ply in ipairs(player.GetAll()) do M.Exit(ply) end
end)
