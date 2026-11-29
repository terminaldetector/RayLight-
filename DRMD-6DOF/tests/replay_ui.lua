local root = "../descent_scanner/lua/"
CLIENT = true
TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, TEXT_ALIGN_RIGHT = 0,1,2
TEXT_ALIGN_TOP = 3
TOP = 1
local canvasW, canvasH = tonumber(arg[1]) or 1600, tonumber(arg[2]) or 900
local page = arg[3] or "cockpit"
function ScrW() return canvasW end
function ScrH() return canvasH end
function IsValid(item) return type(item) == "table" and not item.closed end
function Color(r,g,b,a) return {r or 255,g or 255,b or 255,a or 255} end
function math.Clamp(x,a,b) return math.max(a, math.min(x,b)) end
function CurTime() return 14.8 end
function RealTime() return 8.5 end
local Vec = {}; Vec.__index = Vec
function Vector(x,y,z) return setmetatable({x=x,y=y,z=z}, Vec) end
function Vec.__unm(v) return Vector(-v.x,-v.y,-v.z) end
function Vec:Angle() return {} end
function Angle() return {} end
vector_origin = Vector(0,0,0)
local hooks = {}
hook = {Add = function(h,n,f) hooks[n] = f end, Remove = function(h,n) hooks[n] = nil end}
concommand = {Add = function() end}

local commands, fonts = {}, {}
local ox, oy, clip = 0,0,nil
local function add(kind, fields)
    fields.kind = kind
    fields.clip = clip
    commands[#commands + 1] = fields
end

surface = {color = Color(255,255,255)}
function surface.CreateFont(name, options) fonts[name] = {size=options.size, weight=options.weight} end
function surface.SetDrawColor(col) surface.color = col end
function surface.DrawRect(x,y,w,h) add("rect",{x=x+ox,y=y+oy,w=w,h=h,color=surface.color}) end
function surface.DrawLine(a,b,c,d) add("line",{x=a+ox,y=b+oy,x2=c+ox,y2=d+oy,color=surface.color}) end
function surface.DrawPoly(points)
    local coords = {}
    for i, p in ipairs(points) do coords[i] = {p.x+ox,p.y+oy} end
    add("poly",{points=coords,color=surface.color})
end
draw = {NoTexture = function() end}
function draw.SimpleText(text,font,x,y,color,align,vertical)
    add("text",{text=text,font=font,x=x+ox,y=y+oy,color=color,align=align,vertical=vertical})
end

dofile(root .. "d6_arsenal.lua")
dofile(root .. "d6_reactor.lua")
dofile(root .. "d6_weapon_feed.lua")
dofile(root .. "d6_interface.lua")
dofile(root .. "d6_hangar.lua")

local A, U = D6_Arsenal, D6_Interface
local mounts = A.Normalize()
local arsenal = {}
for _, item in ipairs(A.Order) do arsenal[item.class] = {GetClass=function() return item.class end} end
local ply = {
    GetWeapon=function(_, class) return arsenal[class] end, GetNWBool=function() return true end,
    IsAdmin=function() return true end, GetNW2Int=function() return 0 end,
    GetNW2String=function(_, key, fallback) return mounts[tonumber(key:match("(%d)$"))] or fallback end,
    GetActiveWeapon=function() return arsenal[D6_Arsenal.Defaults[4]] end,
}
function LocalPlayer() return ply end

-- Exercise the real feed -> HUD status contract. In Lua zero is truthy, so
-- unlimited and utility feeds must not replace useful prompts with "0 / 0".
do
    local weapon, held, reloadAt
    local oldFlight, oldEnergy, oldBalance, oldMobility, oldGame =
        D6_FlightHUDState, D6_Energy, D6_Balance, D6_Mobility, game
    local subject = {
        GetActiveWeapon=function() return weapon end,
        EyeAngles=function() return {y=0} end,
        GetVelocity=function() return {Length=function() return 0 end} end,
        Health=function() return 100 end, GetMaxHealth=function() return 100 end,
        GetNWFloat=function(_,_,fallback) return fallback end,
        GetNW2Float=function(_,_,fallback) return fallback end,
        GetNW2Int=function(_,_,fallback) return fallback end,
        GetNW2String=function(_,key,fallback) return mounts[tonumber(key:match("(%d)$"))] or fallback end,
        GetNWBool=function(_,_,fallback) return fallback end,
        GetAmmoCount=function() return 3 end,
    }
    D6_FlightHUDState = function() return {roll=0} end
    D6_Energy = {Get=function() return 100 end, GetMax=function() return 100 end}
    D6_Balance = {Tier=function() end}
    D6_Mobility = {DashCooldown=1}
    game = {GetMap=function() return "HUD regression" end}
    local function status(class)
        weapon = {
            GetClass=function() return class end, GetOwner=function() return subject end,
            GetNWFloat=function(_,_,fallback) return fallback end,
            GetNW2Int=function(_,_,fallback) return math.min(fallback,2) end,
            GetNW2Float=function() return reloadAt or 0 end,
            GetNextPrimaryFire=function() return 0 end,
            GetNWEntity=function(_,key) return key=="D6_RailHeld" and held or nil end,
        }
        return U.Snapshot(subject).weaponStatus
    end
    assert(status("weapon_d6_mg") == "К стрельбе готово", "continuous feed has no 0/0 series")
    assert(status("weapon_d6_whiplash") == "ЛКМ  сцепление  /  ПКМ  притяжение", "hook guide survives zero capacity")
    assert(status("weapon_d6_phasegate") == "ЛКМ  вход  /  ПКМ  выход", "portal guide survives zero capacity")
    held = {}
    assert(status("weapon_d6_gravy_railgun") == "Объект захвачен", "held-prop status survives zero capacity")
    assert(status("weapon_d6_plasma") == "Серия   2 / 6", "capacitor shows its local series")
    assert(status("weapon_d6_flak") == "К стрельбе готово", "series label is capacitor-only")
    assert(status("weapon_d6_heavy") == "Боезапас   03", "finite reserve takes precedence over local capacity")
    reloadAt = CurTime()+1.5
    assert(status("weapon_d6_plasma") == "Перезарядка · 1.5 с", "active reload takes precedence over series")
    D6_FlightHUDState, D6_Energy, D6_Balance, D6_Mobility, game =
        oldFlight, oldEnergy, oldBalance, oldMobility, oldGame
end

D6_Session = {IsArena=function() return page ~= "campaign" end, CanEditWorld=function() return true end}
D6_Art = {Draw=function() end}
function RunConsoleCommand(cmd, slot, class)
    if cmd == "d6_mount_set" then assert(A.Assign(mounts, tonumber(slot), class)) end
    if cmd == "d6_mine_set" then assert(A.AssignMine(mounts, slot)) end
end
local selection = 0
input = {SelectWeapon = function(wep) selection = wep:GetClass() end}
render = {SetScissorRect = function() end}
cam = {IgnoreZ=function() end, End3D=function() end}
function cam.Start3D(_,_,_,x,y,w,h)
    add("image",{x=x,y=y,w=w,h=h})
end

local Panel = {}; Panel.__index = Panel
local frame
local function panel(kind,parent)
    return setmetatable({kind=kind,parent=parent,children={},x=0,y=0,w=0,h=0},Panel)
end
function Panel:Add(kind) local p=panel(kind,self); self.children[#self.children+1]=p; return p end
function Panel:SetSize(w,h) self.w,self.h=w,h end
function Panel:SetPos(x,y) self.x,self.y=x,y end
function Panel:Center() self.x,self.y=(canvasW-self.w)/2,(canvasH-self.h)/2 end
function Panel:LocalToScreen(x,y)
    if self.parent then local px, py = self.parent:LocalToScreen(0,0); return self.x+x+px,self.y+y+py end
    return self.x+x,self.y+y
end
function Panel:SetText(t) self.text=t end
function Panel:SetFont(f) self.font=f end
function Panel:SetTextColor(c) self.textColor=c end
function Panel:SetTall(h) self.h=h end
function Panel:SetEnabled(isEnabled) self.enabled=isEnabled end
function Panel:IsEnabled() return self.enabled ~= false end
function Panel:IsHovered() return false end
function Panel:SetTitle() end
function Panel:ShowCloseButton() end
function Panel:MakePopup() end
function Panel:SetCursor() end
function Panel:SetTooltip() end
function Panel:GetVBar() return {btnGrip={}} end
function Panel:Dock() self.docked=true end
function Panel:DockMargin(_,_,right,bottom) self.marginR,self.marginB=right,bottom end
function Panel:Clear() self.children={} end
function Panel:Close() self.closed=true end
vgui = {Create=function(kind) frame=panel(kind); return frame end}

local function paint(p, parentClip)
    ox,oy=p:LocalToScreen(0,0)
    clip=parentClip
    if p.Paint then p:Paint(p.w,p.h) end
    if p.font and p.text and p.text ~= "" then
        draw.SimpleText(p.text,p.font,0,2,p.textColor,TEXT_ALIGN_LEFT,TEXT_ALIGN_TOP)
    end
    local y=0
    if p.kind=="DScrollPanel" then parentClip={ox,oy,p.w,p.h} end
    for _, child in ipairs(p.children) do
        if child.docked then
            child.x,child.y,child.w=0,y,p.w-child.marginR
            y=y+child.h+child.marginB
        end
        if not child.docked or child.y < p.h then paint(child,parentClip) end
    end
end

local resourceCases = 0
local function verifyResourceGauges(state)
    local fills, backgrounds, labels = {}, {}, {}
    local colors = U.colors
    for _, cmd in ipairs(commands) do
        if cmd.kind == "rect" then
            for _, name in ipairs({"hull","shield","energy"}) do
                if cmd.color == colors[name] then
                    assert(not fills[name], "one fill per resource")
                    fills[name] = cmd
                end
            end
            if cmd.color[1]==53 and cmd.color[2]==70 and cmd.color[3]==72 then
                backgrounds[#backgrounds+1] = cmd
            end
        elseif cmd.kind == "text" then
            labels[cmd.text] = labels[cmd.text] or {}
            labels[cmd.text][cmd.color] = true
        end
    end
    local hull, shield, energy = fills.hull, fills.shield, fills.energy
    assert(hull and shield and energy, "fixed red hull, blue shield, yellow energy fills")
    assert(hull.y==shield.y and hull.h==shield.h and energy.y>hull.y, "defense shares one row; energy has the second")
    local tracks = {}
    for _, bg in ipairs(backgrounds) do
        if bg.x==hull.x then tracks[#tracks+1] = bg end
    end
    assert(#tracks==2 and tracks[1].w==tracks[2].w, "exactly two main resource tracks")
    local width = tracks[1].w
    local total = math.max(state.hpMax+state.shieldMax,1)
    local function near(a,b) return math.abs(a-b)<0.001 end
    assert(near(shield.x-hull.x,width*state.hpMax/total), "shield origin follows maximum capacity, not damage")
    assert(near(hull.w,width*math.Clamp(state.hp,0,state.hpMax)/total), "hull fill owns its fixed segment")
    assert(near(shield.w,width*math.Clamp(state.shield,0,state.shieldMax)/total), "shield fill owns its fixed segment")
    assert(near(energy.w,width*math.Clamp(state.energy/math.max(state.energyMax,1),0,1)), "energy fill is independent")
    local hpLabel = string.format("%d / %d",state.hp,state.hpMax)
    local shieldLabel = string.format("%d / %d",state.shield,state.shieldMax)
    assert(labels[hpLabel] and labels[hpLabel][colors.hull], "hull numeric damage state remains red")
    assert(labels[shieldLabel] and labels[shieldLabel][colors.shield], "shield numeric damage state remains blue")
    resourceCases = resourceCases + 1
end

-- Exercise the real support menu and its HUD without pretending to run GMod.
-- Entity/network/render boundaries are replaced; drawing/layout functions are not.
if page == "supports" or page == "support_cockpit" then
    local settings={d6_support_key=17, d6_support_cycle_key=17, d6_support_legacy_keys=1}
    local keyReads,settingReads=0,0
    function CreateClientConVar(name, value)
        settings[name]=settings[name] or tonumber(value)
        return {GetInt=function() settingReads=settingReads+1; return settings[name] end}
    end
    function GetConVar(name) return CreateClientConVar(name,0) end
    input.IsKeyDown=function(key) keyReads=keyReads+1; return key==17 end
    OBS_MODE_NONE=0
    function ply:IsPlayer() return true end
    function ply:Alive() return true end
    function ply:InVehicle() return false end
    function ply:GetObserverMode() return OBS_MODE_NONE end
    function ply:GetAmmoCount() return 3 end
    function ply:GetNW2Float(key, fallback)
        return key=="D6_SupportReady2" and CurTime()+1.4 or fallback
    end
    local supportEntities={}
    for i=1,3 do
        supportEntities[i]={GetOwner=function() return ply end,
            GetNWString=function(_,key,fallback)
                return key=="D6_SupportState" and (i==3 and "active" or "docked") or fallback
            end}
    end
    function ply:GetNW2Entity(key) return supportEntities[tonumber(key:match("(%d)$"))] end
    dofile(root .. "d6_supports.lua")
    local oldAdd,oldCommand = concommand.Add,RunConsoleCommand
    local registered,calls={},{}
    local aliases={"+d6_support", "-d6_support", "d6_support_cycle", "d6_support_select",
        "d6_support_action", "d6_support_recall"}
    local function staleShortcut()
        RunConsoleCommand("d6_support_action","2")
    end
    for _, alias in ipairs(aliases) do registered[alias]=staleShortcut end
    concommand.Add=function(name,call) registered[name]=call end
    RunConsoleCommand=function(command) calls[#calls+1]=command end
    hooks.D6_SupportShortcuts=staleShortcut
    local weaponBindings=hooks.D6_SelectMount
    dofile(root .. "d6_supports_client.lua")
    assert(hooks.D6_SupportShortcuts==nil and hooks.D6_SelectMount==weaponBindings,
        "upgrade removes the old support key poll and keeps the weapon bind handler")
    for _, alias in ipairs(aliases) do registered[alias](ply,alias,{"17"},"17") end
    assert(#calls==0 and keyReads==0 and settingReads==0
        and settings.d6_support_key==17 and settings.d6_support_legacy_keys==1,
        "old G binds and archived shortcut settings have no effect and are not rewritten")
    concommand.Add,RunConsoleCommand=oldAdd,oldCommand
    local arena,use,paintHUD=D6_Session.IsArena,D6_Supports.CanUse,D6_SupportUI.PaintHUD
    local nwBool,getBody=ply.GetNWBool,ply.GetNW2Entity
    local flight,spider,campaign,eligible,groundDraws=false,nil,false,true,0
    D6_Session.IsArena=function() return not campaign end
    D6_Supports.CanUse=function() return eligible end
    function ply:GetNWBool(key) return key=="D6On" and flight end
    function ply:GetNW2Entity(key) if key=="D6_PilotedSpider" then return spider end; return getBody(self,key) end
    D6_SupportUI.PaintHUD=function() groundDraws=groundDraws+1 end
    hooks.D6_SupportGroundHUD()
    flight=true; hooks.D6_SupportGroundHUD()
    flight=false; spider={}; hooks.D6_SupportGroundHUD()
    spider=nil; campaign=true; hooks.D6_SupportGroundHUD()
    campaign=false; eligible=false; hooks.D6_SupportGroundHUD()
    assert(groundDraws==1, "ground HUD only draws for an eligible on-foot arena player")
    D6_Session.IsArena,D6_Supports.CanUse,D6_SupportUI.PaintHUD=arena,use,paintHUD
    ply.GetNWBool,ply.GetNW2Entity=nwBool,getBody
    local original=ply.GetNW2Entity
    ply.GetNW2Entity=function() return nil end
    assert(D6_SupportUI.Snapshot(ply).slots[1].label=="ОЖИДАНИЕ", "missing body is not falsely escorting")
    ply.GetNW2Entity=original
    local prism = supportEntities[1]
    local getNetworked = prism.GetNWString
    for phase, label in pairs({redirect="ОТРАЖЕНИЕ", charged_fire="РАЗРЯД"}) do
        function prism:GetNWString(key, fallback)
            if key == "D6_SupportState" then return "active" end
            if key == "D6_SupportCombat" then return phase end
            return fallback
        end
        local slot = D6_SupportUI.Snapshot(ply).slots[1]
        assert(slot.label == label, "Prisma HUD does not match its server combat phase")
        if phase == "charged_fire" then assert(slot.color[1] > slot.color[3], "Prisma burst color is amber") end
    end
    prism.GetNWString = getNetworked
    local ammoCount = ply.GetAmmoCount
    function ply:GetAmmoCount() return 0 end
    local empty = D6_SupportUI.Snapshot(ply)
    assert(empty.slots[1].label == "ЭСКОРТ" and empty.slots[2].label == "ЩИТ" and empty.slots[3].label=="ПЕРЕХВАТ"
        and empty.selected==nil and empty.ammo==0,
        "An empty enhancement stock should still show autonomous escort and the docked Stvor guard")
    ply.GetAmmoCount = ammoCount
end

if page == "intro" then
    U.PaintGround(canvasW,canvasH,"ДИРЕКТИВА 04 · Разогнать протест у станции",
        "Диспетчер Альянса · Очистить площадь",2)
elseif page == "cockpit" or page == "beam" or page == "flight" or page == "episode" or page == "rogue" or page == "boss"
    or page == "coolant" or page == "critical" or page == "shaft_escape" or page == "support_cockpit" then
    local mountPalette = {}
    for i, class in ipairs(mounts) do mountPalette[i] = A.Families[A.Entries[class].family] end
    local state = {
        map="Полигон · арена",roll=-16,yaw=14,speed=846,warning="",assist=true,boost=false,
        hp=92,hpMax=100,shield=63,shieldMax=100,energy=78,energyMax=100,mounts=mountPalette,active=4,
        weapon="Гравирельс",weaponGroup="Ускоритель",accent=A.Families.rail.color,weaponStatus="Объект захвачен",
        charge=0.74,dash=0.63,kick=0.22,trial="Волна 4 / 4   ·   Тяжёлая группа Альянса",drift={-0.53,-0.4},damage=0,
    }
    if page == "support_cockpit" then state.supports=D6_SupportUI.Snapshot(ply) end
    if page == "beam" then
        state.weapon, state.weaponGroup, state.weaponStatus = "Гиперлуч", "Оптика", "Гиперлуч активен"
        state.energy, state.mounts[4], state.accent, state.trial = 53, A.Families.optic, A.Families.optic.color, ""
        state.charge, state.kick, state.speed, state.warning = 0, 0.66, 424, ""
    elseif page == "flight" then
        state.energy, state.speed, state.warning, state.trial = 66, 2590, "Сцепление активно", ""
        state.roll, state.charge, state.kick, state.weaponStatus = -31, 0, 0, "К стрельбе готово"
    elseif page == "episode" then
        state.map, state.order, state.deadline = "Реакторный отсек", "РАСПАД · Эвакуационный шлюз", 38.1
        state.trial, state.warning, state.charge = "", "", 0
    elseif page == "boss" then
        state.map, state.order = "Реакторный зал", "ПЕРЕГРЕВ · проходить через разрывы в залпах"
        state.boss, state.bossHP, state.phase = "Дуговой штурмовик",.37,3
        state.trial,state.warning="", ""
    elseif page == "rogue" then
        state.trial, state.warning, state.charge = "Забег 38271 · Волна 3 / 5", "", 0
        state.hp,state.shield,state.energy = 89,47,65
    elseif page == "coolant" then
        state.map, state.order = "Реакторный зал", "Отключить контуры охлаждения"
        state.reactorPhase,state.reactorDown,state.reactorTotal,state.reactorHeat = 1,1,3,.24
        state.trial = ""
    elseif page == "critical" then
        state.map, state.order = "Реакторный зал", "КРИТИЧЕСКАЯ МАССА · пробить ядро"
        state.reactorPhase,state.reactorHP = 2,.53
        state.trial = ""
    elseif page == "shaft_escape" then
        state.map, state.order, state.deadline, state.deadlineSpan = "Шахта", "Аварийный выход открыт", 27,40
        state.reactorPhase,state.trial = 3,"Забег 38271 · Реактор / выход"
    end
    for _, changes in ipairs({{}, {hp=100,shield=0}, {hp=20,shield=100},
        {hp=150,hpMax=200,shield=25}, {hp=100,shield=0,shieldMax=0,energy=0},
        {hp=0,hpMax=0,shield=0,shieldMax=0}}) do
        local sample = {}
        for key, value in pairs(state) do sample[key] = value end
        for key, value in pairs(changes) do sample[key] = value end
        commands = {}
        U.PaintHUD(canvasW, canvasH, sample)
        verifyResourceGauges(sample)
    end
    commands = {}
    U.PaintHUD(canvasW, canvasH, state)
    local reactorLabel = ({coolant="КОНТУРЫ  1/3    ·    КРИТИЧНОСТЬ  24%",
        critical="ЦЕЛОСТНОСТЬ ЯДРА",shaft_escape="ДО РАСПАДА  27"})[page]
    if reactorLabel then
        local found = false
        for _, command in ipairs(commands) do
            if command.text == reactorLabel then found = true; break end
        end
        assert(found, "current reactor phase publishes the matching HUD label")
    end
    if page=="rogue" then
        local scale=U.Scale(canvasW,canvasH)
        local w,h=math.min(canvasW-38,491*scale),290*scale
        local x,y=(canvasW-w)*.5,(canvasH-h)*.5
        ox,oy=x,y
        U.PaintDraft(w,h,scale,38271,3)
        U.Text("×","label",w-36*scale,32.5*scale,U.colors.muted,TEXT_ALIGN_CENTER,TEXT_ALIGN_CENTER)
        local cards={
            {name="Конденсатор",note="+20 к пределу энергии и +20 к запасу"},
            {name="Ремонтные пластины",note="+24 к пределу корпуса и ремонт 24 единиц"},
            {name="Векторные сопла",note="+15% к набору скорости"},
        }
        for i,card in ipairs(cards) do
            ox,oy=x+19*scale,y+(90+(i-1)*61)*scale
            U.PaintUpgrade(w-38*scale,54*scale,scale,card,i==1)
        end
    end
elseif page == "supports" then
    D6_SupportUI.Open()
    assert(frame and frame.w <= canvasW-20 and frame.h <= canvasH-20, "support frame fits viewport")
    paint(frame)
    local list
    for _, p in ipairs(frame.children) do if p.kind=="DScrollPanel" then list=p end end
    assert(list and #list.children==5, "five selectable support types")
    local oldCommand,calls=RunConsoleCommand,{}
    RunConsoleCommand=function(...) calls[#calls+1]={...} end
    frame.children[3]:DoClick()
    assert(#calls==0, "selecting a slot only changes the configuration panel")
    list.children[4]:DoClick()
    assert(#calls==1 and calls[1][1]=="d6_support_set" and calls[1][2]=="2" and calls[1][3]=="missile",
        "installing an item sends only the loadout assignment for the chosen slot")
    RunConsoleCommand=oldCommand
else
    D6_Hangar.Open()
    assert(frame and frame.w <= canvasW-20 and frame.h <= canvasH-20, "frame fits viewport")
    paint(frame)
    if page ~= "campaign" then
        local original = mounts[4]
        local list
        for _, p in ipairs(frame.children) do if p.kind == "DScrollPanel" then list=p end end
        assert(list and #list.children == #A.Order - 2)
        list.children[1].DoClick()
        assert(mounts[4] == A.Order[1].class and mounts[1] == original, "mounts swap")
        local mineCard
        for _, p in ipairs(frame.children) do if p.D6_MountSlot==5 then mineCard=p end end
        assert(mineCard, "mine bay card is present")
        mineCard.DoClick()
        assert(#list.children == 2, "mine bay exposes only mine systems")
        list.children[2].DoClick()
        assert(selection == 0 and mounts[5] == "weapon_d6_gravmine", "mine configuration preserves the active weapon")
    end
end

for _, cmd in ipairs(commands) do
    if cmd.kind == "rect" or cmd.kind == "image" then
        assert(cmd.x > -1 and cmd.x + cmd.w <= canvasW+1 and cmd.y > -1 and cmd.y+cmd.h <= canvasH+16, "layout bounds")
    end
end

local function json(value)
    if type(value)=="string" then return string.format("%q",value) end
    if type(value)=="number" then return string.format("%.4f",value) end
    local items={}
    if value[1] ~= nil then
        for _, v in ipairs(value) do items[#items+1]=json(v) end
        return "[" .. table.concat(items,",") .. "]"
    end
    for key,v in pairs(value) do items[#items+1]=json(key)..":"..json(v) end
    return "{" .. table.concat(items,",") .. "}"
end
local out = io.open(page.."-"..canvasW..".json", "w")
out:write(json({cmds=commands,fonts=fonts,w=canvasW,h=canvasH}))
out:close()
print("PASS | "..page.." | "..canvasW.."×"..canvasH.." | "..#commands.." paint operations | "..resourceCases.." resource states | 8 feed statuses")
