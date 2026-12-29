-- The server stages the entire layer before switching collision and rendering.
-- It is never written to maps/, including on cleanup and failure paths.
local readWorld=include("bsp.lua")
local function less(a,b)
    for j=1,3 do
        local x,y=math.floor(a.lo[j]/4096),math.floor(b.lo[j]/4096)
        if x~=y then return x<y end
    end
    return a.lo.x<b.lo.x
end

return function(spawn,pack,compact,resolve,reset)
    local entry,disabled
    local function stop(ply)
        if not entry then return end
        SetGlobalBool("D6GeoLive",false)
        if IsValid(disabled) then disabled:EnableCollisions(true) end
        if IsValid(ply) then
            local a,b=ply:GetHull()
            local pos=ply:GetPos()
            local tr=util.TraceHull({start=pos,endpos=pos,mins=a,maxs=b,filter=ply,mask=MASK_PLAYERSOLID_BRUSHONLY})
            if tr.StartSolid or not util.IsInWorld(pos) then
                ply:SetPos(entry)
                ply:SetLocalVelocity(vector_origin)
                ply.D6Vel=Vector()
            end
        end
        for _,e in ipairs(ents.FindByClass("d6_geomod")) do
            if e.GeoLive then e:SetNotSolid(true) e:Remove() end
        end
        entry,disabled=nil,nil
        reset()
    end
    hook.Add("PreCleanupMap","D6_GeoLiveReset",function() stop(player.GetHumans()[1]) end)
    hook.Add("ShutDown","D6_GeoLiveShutdown",function() stop() end)
    concommand.Add("d6_geomod_live",function(ply,_,args)
        if not game.SinglePlayer() or not IsValid(ply) then return end
        if args[1]=="0" then stop(ply) return end
        if entry or not ply:Alive() or ply:InVehicle() then return end
        if ents.FindByClass("d6_geomod")[1] then
            print("GeoMod: already destructible or test panels present")
            return
        end
        local plan,err=readWorld()
        if not plan then print("GeoMod: "..tostring(err)) return end
        compact(plan)
        table.sort(plan,less)
        if #plan>10240 or ents.GetEdictCount()+math.ceil(#plan/16)>=7700 then
            print("GeoMod: insufficient space for "..#plan.." cells, keeping BSP")
            return
        end
        local made=pack(plan,spawn,true,640)
        if not made then print("GeoMod: failed to stage collision, keeping BSP") return end
        local a,b=ply:GetHull()
        local pos=ply:GetPos()
        local tr=util.TraceHull({start=pos,endpos=pos,mins=a,maxs=b,filter=ply,
            ignoreworld=true,mask=MASK_PLAYERSOLID})
        if tr.StartSolid then
            for _,e in ipairs(made) do e:SetNotSolid(true) e:Remove() end
            print("GeoMod: move to open space before enabling")
            return
        end
        resolve(true)
        entry=pos
        reset()
        local body=game.GetWorld():GetPhysicsObject()
        if IsValid(body) and body:IsCollisionEnabled() then
            disabled=body
            body:EnableCollisions(false)
        end
        SetGlobalBool("D6GeoLive",true)
        print("GeoMod Live: "..#plan.." cells in "..#made.." groups. d6_geomod_live 0 restores BSP")
    end)
end
