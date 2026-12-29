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

return function()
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
