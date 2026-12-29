-- Server-only. Join pieces across solid intersections or shared faces.
-- An edge or point touching its neighbour is not a structural support.
local function root(a)
    while a.parent ~= a do
        a.parent = a.parent.parent
        a = a.parent
    end
    return a
end

local function contact(a,b)
    local planes = 0
    for j=1,3 do
        if a.hi[j] < b.lo[j] or b.hi[j] < a.lo[j] then return false end
        if a.hi[j] == b.lo[j] or b.hi[j] == a.lo[j] then planes = planes+1 end
    end
    return planes <= 1
end

local function connect(parts)
    table.sort(parts,function(a,b) return a.lo.x < b.lo.x end)
    for i,part in ipairs(parts) do
        local a = root(part)
        for j=i+1,#parts do
            local other = parts[j]
            if other.lo.x > part.hi.x then break end
            if contact(part,other) then
                local b = root(other)
                b.parent = a
                a.fixed = a.fixed or b.fixed
            end
        end
    end
end

local function panels()
    local parts, panes = {}, {}
    for _,e in ipairs(ents.FindByClass("d6_geomod")) do
        if not e:IsMarkedForDeletion() and not e.Falling and not e.GeoCells and e.GeoRole ~= 3
            and (e.GeoCircuit or 0) == 0 then
            local half, pos = e:GetGeoSize()*.5, e:GetPos()
            local item = {lo=pos-half, hi=pos+half, fixed=e.GeoRole~=1, ent=e}
            if e:GetGeoFinish()==8 then
                if e.GeoRole==1 then panes[#panes+1] = item end
            else
                item.parent = item
                parts[#parts+1] = item
            end
        end
    end
    connect(parts)
    for _,part in ipairs(parts) do
        if not root(part).fixed then part.ent:Drop() end
    end
    -- Glass can lose its frame but cannot support neighbouring pieces.
    for _,pane in ipairs(panes) do
        local framed = false
        for _,part in ipairs(parts) do
            if part.lo.x>pane.hi.x then break end
            if root(part).fixed and contact(pane,part) then framed = true break end
        end
        if not framed then pane.ent:Shatter() end
    end
end

-- The entity enclosing a cell is not a support. Store the lowest original
-- face in each component before cutting. A detached roof never becomes ground.
local function grouped(seed,spawn,pack,stats)
    local parts,loose,panes,unassigned={},{},{},false
    for _,e in ipairs(ents.FindByClass("d6_geomod")) do
        if e.GeoCells and not e:IsMarkedForDeletion() then
            for _,c in ipairs(e.GeoCells) do
                local part={lo=c.lo,hi=c.hi,ent=e,cell=c,fixed=c.role==2}
                if c.finish==8 then panes[#panes+1]=part
                else
                    if c.role==0 then unassigned=true end
                    part.parent=part
                    parts[#parts+1]=part
                end
            end
        end
    end
    if (#parts==0 and #panes==0) or (seed and not unassigned) then return end
    connect(parts)
    if seed then
        for _,p in ipairs(parts) do
            local r=root(p)
            r.bottom=math.min(r.bottom or math.huge,p.lo.z)
        end
        for _,p in ipairs(parts) do
            if p.cell.role==0 then p.cell.role=p.lo.z==root(p).bottom and 2 or 1 end
        end
        return
    end
    for _,p in ipairs(parts) do
        if not root(p).fixed then loose[#loose+1]=p end
    end
    for _,pane in ipairs(panes) do
        local framed=false
        for _,p in ipairs(parts) do
            if p.lo.x>pane.hi.x then break end
            if root(p).fixed and contact(pane,p) then framed=true break end
        end
        if not framed then loose[#loose+1]=pane end
    end
    table.sort(loose,function(a,b) return a.lo.z<b.lo.z end)
    local take=math.min(#loose,24,math.max(0,7796-ents.GetEdictCount()))
    local batches={}
    for i=1,take do
        local p=loose[i]
        batches[p.ent]=batches[p.ent] or {}
        batches[p.ent][p.cell]=true
    end
    for e,drop in pairs(batches) do
        local kept={}
        for _,c in ipairs(e.GeoCells) do
            if not drop[c] then kept[#kept+1]=c end
        end
        local made=pack(kept,spawn,e.GeoLive,1)
        if made then
            local start,ok=#made+1,true
            for c in pairs(drop) do
                local part=spawn({pos=(c.lo+c.hi)*.5,size=c.hi-c.lo,live=e.GeoLive,
                    finish=c.finish,scars=c.scars,facade=c.facade,role=1})
                if not part then ok=false break end
                made[#made+1]=part
            end
            if ok then
                e:SetNotSolid(true)
                e:Remove()
                for j=start,#made do
                    made[j]:Drop()
                    stats.fallen=stats.fallen+1
                end
            else
                for _,item in ipairs(made) do item:SetNotSolid(true) item:Remove() end
                stats.refused=stats.refused+1
            end
        else stats.refused=stats.refused+1 end
    end
    return take<#loose
end

return function(seed,spawn,pack,stats)
    if not seed then panels() end
    return grouped(seed,spawn,pack,stats)
end
