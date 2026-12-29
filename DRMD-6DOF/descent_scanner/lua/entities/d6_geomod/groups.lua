-- Package immutable cells in the same format as the native client. Subdivide
-- on wide gaps as well as packet size to stay inside Source's network bounds.
return function(plan,spawn,live,limit)
    local made, i = {}, 1
    local function rollback()
        for _,e in ipairs(made) do e:SetNotSolid(true) e:Remove() end
    end
    while i<=#plan do
        if #made>=limit or ents.GetEdictCount()>=7799 then rollback() return end
        local wire = {}
        local lo,hi = Vector(16384,16384,16384),Vector(-16384,-16384,-16384)
        while #wire<16 and i<=#plan do
            local c = plan[i]
            local a,b = c.lo,c.hi
            local fits = true
            for j=1,3 do
                if math.max(hi[j],b[j])-math.min(lo[j],a[j])>8192 then fits=false break end
            end
            if not fits then break end
            for j=1,3 do
                lo[j]=math.min(lo[j],a[j])
                hi[j]=math.max(hi[j],b[j])
            end
            wire[#wire+1]=string.format("%04x%04x%04x%04x%04x%04x%x%02x%03x",
                a.x*2+32768,a.y*2+32768,a.z*2+32768,b.x*2+32768,b.y*2+32768,b.z*2+32768,
                c.finish,c.scars+64*c.role,c.facade)
            i=i+1
        end
        if #wire==0 then rollback() return end
        local part=spawn({pos=(lo+hi)*.5,size=hi-lo,role=0,live=live,compound=table.concat(wire)})
        if not part then rollback() return end
        made[#made+1]=part
    end
    return made
end
