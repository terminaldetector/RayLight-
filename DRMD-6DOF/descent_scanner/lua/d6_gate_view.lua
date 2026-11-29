-- Two reusable targets, one level of recursion. Apertures use the main camera's
-- screen projection, so stepping sideways changes the view through the rim.
local G = D6_Gates
local pool, frames = {}, {}
local maxViews, targetSize = 2, 512
local aperture = CreateMaterial("d6_gate_aperture","UnlitGeneric",{["$basetexture"]="vgui/white", ["$nocull"]="1"})

local function renderTarget(slot)
    if pool[slot] then return pool[slot] end
    local name = "d6_gate_window_" .. slot
    local target = GetRenderTargetEx(name, targetSize, targetSize, RT_SIZE_DEFAULT,
        MATERIAL_RT_DEPTH_SEPARATE, 12, 0, IMAGE_FORMAT_BGRA8888)
    if not target or target:IsError() then return end
    local item = {target=target,width=target:Width(),height=target:Height(),
        material=CreateMaterial(name .. "_screen","UnlitGeneric",{
        ["$basetexture"]=target:GetName(),["$ignorez"]="1",["$nolod"]="1",
    })}
    pool[slot] = item
    return item
end

local function visibleThroughBSP(origin, gate)
    local center = gate:GetPos()
    local trace = {start=origin,endpos=center,mask=MASK_SOLID_BRUSHONLY}
    if not util.TraceLine(trace).Hit then return true end
    local right, up = gate:GetRight()*G.width*.88, gate:GetUp()*G.height*.88
    for i=0,7 do
        local angle = i*math.pi/4
        trace.endpos = center + right*math.cos(angle) + up*math.sin(angle)
        if not util.TraceLine(trace).Hit then return true end
    end
    return false
end

hook.Add("RenderScene","D6_GateWindows",function(origin,angles,fov)
    if G.Rendering or D6_RearViewPass then return end
    if G.ViewFrame == FrameNumber() then return end
    G.ViewFrame = FrameNumber()
    table.Empty(frames)
    local views = {}
    local aspect = render.GetViewSetup().aspect or 0
    if aspect <= 0 then aspect = ScrW()/math.max(ScrH(),1) end
    local horizontal = math.tan(math.rad(fov)*.5)
    local vertical = horizontal/aspect
    local forward, right, up = angles:Forward(), angles:Right(), angles:Up()
    local radius = math.max(G.width,G.height)
    local horizontalMargin = radius*math.sqrt(1 + horizontal^2)
    local verticalMargin = radius*math.sqrt(1 + vertical^2)
    for _, entry in ipairs(ents.FindByClass("d6_phase_gate")) do
        local exit = entry:GetLinkedGate()
        if not IsValid(exit) or entry:IsDormant() or exit:IsDormant() then continue end
        local delta = entry:GetPos()-origin
        local distance = delta:LengthSqr()
        if distance > 2400^2 or delta:Dot(entry:GetForward()) >= 0 then continue end
        local depth = delta:Dot(forward)
        if depth < -radius or math.abs(delta:Dot(right)) > depth*horizontal + horizontalMargin
            or math.abs(delta:Dot(up)) > depth*vertical + verticalMargin then continue end
        views[#views+1] = {gate=entry,exit=exit,distance=distance}
    end
    if #views > maxViews then
        for _, pair in ipairs(views) do pair.visible = visibleThroughBSP(origin,pair.gate) end
    end
    table.sort(views,function(a,b)
        if a.visible ~= b.visible then return a.visible end
        return a.distance < b.distance
    end)
    for i = 1, math.min(#views,maxViews) do
        local slot, pair = renderTarget(i), views[i]
        if not slot then continue end
        local normal = pair.exit:GetForward()
        local viewOrigin = G.MapPoint(origin,pair.gate,pair.exit)
        local viewAngles = G.MapAngles(angles,pair.gate,pair.exit)
        local distance = normal:Dot(pair.exit:GetPos()+normal*.1)
        G.Rendering = true
        render.PushRenderTarget(slot.target)
        render.Clear(9,15,19,255,true,true)
        local wasClipping = render.EnableClipping(true)
        render.PushCustomClipPlane(normal,distance)
        local ok, err = pcall(render.RenderView, {
            origin=viewOrigin,angles=viewAngles,
            x=0,y=0,w=slot.width,h=slot.height,aspect=aspect,fov=fov,znear=1,
            drawviewmodel=false,drawhud=false,drawmonitors=false,dopostprocess=false,drawviewer=true,
        })
        render.PopCustomClipPlane()
        render.EnableClipping(wasClipping)
        render.PopRenderTarget()
        G.Rendering = false
        if ok then frames[pair.gate] = slot.material
        elseif not slot.hadError then ErrorNoHalt("[D6] Portal view failed: " .. tostring(err) .. "\n") end
        slot.hadError = not ok
    end
end)

function G.DrawWindow(gate,origin,right,up,ring,segments,opening)
    local mat = frames[gate]
    if not mat or G.Rendering or D6_RearViewPass then return false end
    local mask = 0x80
    render.SetStencilEnable(true)
    render.SetStencilWriteMask(mask)
    render.SetStencilTestMask(mask)
    render.SetStencilCompareFunction(STENCIL_ALWAYS)
    render.SetStencilFailOperation(STENCIL_KEEP)
    render.SetStencilZFailOperation(STENCIL_KEEP)
    -- Clear only the portal bit. The world mesh then sets it where depth permits.
    render.SetStencilPassOperation(STENCIL_ZERO)
    render.PerformFullScreenStencilOperation()
    render.SetStencilReferenceValue(mask)
    render.SetStencilPassOperation(STENCIL_REPLACE)
    render.OverrideColorWriteEnable(true,false)
    render.OverrideAlphaWriteEnable(true,false)
    render.SetMaterial(aperture)
    mesh.Begin(MATERIAL_TRIANGLES,segments)
    local previous = origin + right*(G.width*opening)
    for i = 1, segments do
        local point = origin + right*(ring[i][1]*G.width*opening) + up*(ring[i][2]*G.height*opening)
        mesh.Position(origin); mesh.AdvanceVertex()
        mesh.Position(previous); mesh.AdvanceVertex()
        mesh.Position(point); mesh.AdvanceVertex()
        previous = point
    end
    mesh.End()
    render.OverrideColorWriteEnable(false)
    render.OverrideAlphaWriteEnable(false)
    render.SetStencilCompareFunction(STENCIL_EQUAL)
    render.SetStencilPassOperation(STENCIL_KEEP)
    cam.Start2D()
    surface.SetMaterial(mat)
    surface.SetDrawColor(255,255,255,255)
    surface.DrawTexturedRect(0,0,ScrW(),ScrH())
    cam.End2D()
    render.SetStencilCompareFunction(STENCIL_ALWAYS)
    render.SetStencilPassOperation(STENCIL_ZERO)
    render.PerformFullScreenStencilOperation()
    render.SetStencilEnable(false)
    render.SetStencilWriteMask(0xff)
    render.SetStencilTestMask(0xff)
    render.SetStencilReferenceValue(0)
    render.SetStencilPassOperation(STENCIL_KEEP)
    return true
end
