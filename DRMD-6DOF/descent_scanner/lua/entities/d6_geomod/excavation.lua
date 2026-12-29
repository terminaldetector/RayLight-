-- Plan a whole tick without creating temporary physics objects. Mirrors
-- abaddon_geomod_cut.h / GeoPiece. Never mutate the prior plan on rejection.
local band, bor, shl = bit.band, bit.bor, bit.lshift

local function nearby(lo, hi, hits)
    for _, hit in ipairs(hits) do
        local p, d = hit.point, hit.radius+16
        if hi.x>=p.x-d and hi.y>=p.y-d and hi.z>=p.z-d and
            lo.x<=p.x+d and lo.y<=p.y+d and lo.z<=p.z+d then return true end
    end
end

local function carve(piece, hit, out)
    local a, b, p, r = piece.lo, piece.hi, hit.point, hit.radius
    local mid = r < 48 and r or math.floor(r*.625/16+.5)*16
    local edges = {p.z-r, p.z-mid, p.z+mid, p.z+r}
    local bottom, changed = a.z, false
    local function add(x0,y0,z0,x1,y1,z1)
        if x1<=x0 or y1<=y0 or z1<=z0 then return end
        local lo, hi, scars = Vector(x0,y0,z0), Vector(x1,y1,z1), piece.scars
        for j=1,3 do
            if lo[j]~=a[j] then scars = bor(scars,shl(1,2*j-2)) end
            if hi[j]~=b[j] then scars = bor(scars,shl(2,2*j-2)) end
        end
        out[#out+1] = {lo=lo,hi=hi,scars=scars,facade=piece.facade,finish=piece.finish,group=piece.group,
            role=(piece.role==2 and z0~=a.z) and 1 or piece.role, circuit=piece.circuit}
    end
    for i=1,3 do
        local w = i==2 and r or mid
        local x0,x1 = math.max(a.x,p.x-w),math.min(b.x,p.x+w)
        local y0,y1 = math.max(a.y,p.y-w),math.min(b.y,p.y+w)
        local z0,z1 = math.max(bottom,edges[i]),math.min(b.z,edges[i+1])
        if x0<x1 and y0<y1 and z0<z1 then
            if not out then return true end -- A glass pane shatters in one piece.
            changed = true
            add(a.x,a.y,bottom,b.x,b.y,z0)
            add(a.x,a.y,z0,x0,b.y,z1)
            add(x1,a.y,z0,b.x,b.y,z1)
            add(x0,a.y,z0,x1,y0,z1)
            add(x0,y1,z0,x1,b.y,z1)
            bottom = z1
        end
    end
    if changed then add(a.x,a.y,bottom,b.x,b.y,b.z) end
    return changed
end

local function join(a,b,axis)
    if (a.original and b.original) or a.circuit~=0 or b.circuit~=0 or
        a.facade~=b.facade or a.finish~=b.finish or a.role~=b.role or a.group~=b.group or
        (axis==3 and a.role==2) or a.hi[axis]~=b.lo[axis] or b.hi[axis]-a.lo[axis]>4096 then return end
    for j=1,3 do
        if j~=axis and (a.lo[j]~=b.lo[j] or a.hi[j]~=b.hi[j]) then return end
    end
    local low, high = shl(1,2*axis-2), shl(2,2*axis-2)
    local scars = bor(band(a.scars,b.scars,bit.bnot(low+high)),band(a.scars,low),band(b.scars,high))
    return {lo=a.lo,hi=b.hi,facade=a.facade,finish=a.finish,role=a.role,group=a.group,circuit=0,scars=scars}
end

local function compact(pieces)
    local initial = #pieces
    for axis=1,3 do
        if #pieces<2 then break end
        table.sort(pieces,function(a,b)
            for j=1,3 do
                if j~=axis then
                    if a.lo[j]~=b.lo[j] then return a.lo[j]<b.lo[j] end
                    if a.hi[j]~=b.hi[j] then return a.hi[j]<b.hi[j] end
                end
            end
            return a.lo[axis]<b.lo[axis]
        end)
        local n = 1
        for i=2,#pieces do
            local merged = join(pieces[n],pieces[i],axis)
            if merged then pieces[n] = merged
            else n = n+1; pieces[n] = pieces[i] end
        end
        for i=#pieces,n+1,-1 do pieces[i]=nil end
    end
    return initial-#pieces
end

local function fits(plan, freePieces, freeEdicts)
    if #plan>freePieces then return false end
    for _,piece in ipairs(plan) do
        if not piece.original then
            freeEdicts = freeEdicts-1
            if freeEdicts<0 then return false end
        end
    end
    return true
end

-- Repack only a touched cluster. The original collision stays active until
-- the last replacement has a valid multiconvex, including zero-piece cuts.
local function repack(e,hits,spawn,stats,total)
    local plan, last = e.GeoCells, nil
    for _,hit in ipairs(hits) do
        local trial, changed = {}, false
        for _,piece in ipairs(plan) do
            if carve(piece,hit,trial) then changed = true
            else trial[#trial+1] = piece end
        end
        if changed then
            local saved = compact(trial)
            local n = math.ceil(#trial/16)
            if total-1+n<=768 and (n==0 or ents.GetEdictCount()+n<7800) then
                plan, last = trial, hit
                stats.joins = stats.joins+saved
            else stats.refused = stats.refused+1 end
        end
    end
    if not last then return total end
    local made = {}
    for i=1,#plan,16 do
        local wire = {}
        local lo, hi = Vector(16384,16384,16384), Vector(-16384,-16384,-16384)
        for j=i,math.min(i+15,#plan) do
            local cell = plan[j]
            local a,b = cell.lo,cell.hi
            for axis=1,3 do
                lo[axis]=math.min(lo[axis],a[axis])
                hi[axis]=math.max(hi[axis],b[axis])
            end
            wire[#wire+1]=string.format("%04x%04x%04x%04x%04x%04x%x%02x%03x",
                a.x*2+32768,a.y*2+32768,a.z*2+32768,b.x*2+32768,b.y*2+32768,b.z*2+32768,
                cell.finish,cell.scars,cell.facade)
        end
        local part = spawn({pos=(lo+hi)*.5,size=hi-lo,role=0,compound=table.concat(wire)})
        if not part then
            for _,item in ipairs(made) do item:Remove() end
            stats.refused=stats.refused+1
            return total
        end
        made[#made+1]=part
    end
    e:SetNotSolid(true)
    e:Remove()
    local dust=EffectData()
    dust:SetOrigin(last.point)
    dust:SetNormal(vector_up)
    dust:SetScale(last.radius/48)
    util.Effect("ThumperDust",dust)
    return total-1+#made
end

return function(hits, spawn, stats)
    local groups = {}
    local old, plan, accepted = {}, {}, {}
    local total, joins = 0, 0
    for _,e in ipairs(ents.FindByClass("d6_geomod")) do
        if not e:IsMarkedForDeletion() then
            total = total+1
            local mat = e:GetGeoFinish()
            if not e.Falling and e.GeoRole~=3 and (mat<10 or mat>12) then
                local h, p = e:GetGeoSize()*.5, e:GetPos()
                local lo, hi = p-h, p+h
                if nearby(lo,hi,hits) then
                    local piece = {lo=lo,hi=hi,finish=mat,original=e,role=e.GeoRole or 0,
                        group=e.GeoGroup,circuit=e.GeoCircuit or 0,scars=e:GetGeoScars()}
                    piece.facade=e:GetGeoFacade()
                    if e.GeoCells then groups[#groups+1]=e
                    elseif mat==8 then
                        for _,hit in ipairs(hits) do
                            if carve(piece,hit) then e:Shatter(); total=total-1; break end
                        end
                    else
                        plan[#plan+1] = piece
                        old[e] = true
                    end
                end
            end
        end
    end
    for _,e in ipairs(groups) do total=repack(e,hits,spawn,stats,total) end
    if #plan==0 then return end
    local freePieces, freeEdicts = 768-total+#plan, 7799-ents.GetEdictCount()
    for _,hit in ipairs(hits) do
        local trial, changed = {}, false
        for _,piece in ipairs(plan) do
            if carve(piece,hit,trial) then changed = true
            else trial[#trial+1] = piece end
        end
        if changed then
            local saved = 0
            if not fits(trial,freePieces,freeEdicts) then saved = compact(trial) end
            if fits(trial,freePieces,freeEdicts) then
                plan = trial
                joins = joins+saved
                accepted[#accepted+1] = hit
            else stats.refused = stats.refused+1 end
        end
    end
    if #accepted==0 then return end
    joins = joins+compact(plan)
    local created = {}
    for _,piece in ipairs(plan) do
        if piece.original then old[piece.original] = nil
        else
            piece.pos, piece.size = (piece.lo+piece.hi)*.5, piece.hi-piece.lo
            local ent = spawn(piece)
            if not ent then
                for _,rollback in ipairs(created) do rollback:Remove() end
                stats.refused = stats.refused+#accepted
                return
            end
            created[#created+1] = ent
        end
    end
    for ent in pairs(old) do
        ent:SetNotSolid(true)
        ent:Remove()
    end
    stats.joins = stats.joins+joins
    for _,hit in ipairs(accepted) do
        local dust = EffectData()
        dust:SetOrigin(hit.point)
        dust:SetNormal(vector_up)
        dust:SetScale(hit.radius/48)
        util.Effect("ThumperDust",dust)
    end
    return true
end
