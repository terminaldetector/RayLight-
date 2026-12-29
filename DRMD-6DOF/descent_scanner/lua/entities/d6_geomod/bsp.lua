-- Server-only, read-only import of model zero from the mounted VBSP. The
-- file never leaves GAME. Resolve all ranges before creating any entities.
local floor,abs,min,max=math.floor,math.abs,math.min,math.max
local function short(s,p)
    local a,b=s:byte(p+1,p+2)
    return a+b*256
end
local function long(s,p)
    local x=short(s,p)+short(s,p+2)*65536
    return x>=2147483648 and x-4294967296 or x
end
local function real(s,p)
    local a,b,c,d=s:byte(p+1,p+4)
    local exponent=d%128*2+floor(c/128)
    assert(exponent<255,"non-finite coordinate")
    if exponent==0 then return 0 end
    return (d<128 and 1 or -1)*(1+(a+b*256+c%128*65536)/8388608)*2^(exponent-127)
end
local function vector(s,p)
    return Vector(real(s,p),real(s,p+4),real(s,p+8))
end

local function read(f)
    local header=f:Read(1036)
    assert(header and #header==1036 and header:sub(1,4)=="VBSP","invalid BSP")
    local version=long(header,4)
    assert(version>=19 and version<=21,"unsupported BSP version")
    local budget=96*1024*1024
    local function lump(id,stride)
        local p=8+16*id
        local off,n,raw=long(header,p),long(header,p+4),long(header,p+12)
        if n==0 then return "" end
        assert(off>=1036 and n>0 and off+n<=f:Size() and raw>=0,"invalid lump")
        budget=budget-max(raw,n)
        assert(budget>=0,"map exceeds read budget")
        f:Seek(off)
        local s=f:Read(n)
        assert(s and #s==n,"short read")
        if raw>0 then
            assert(s:sub(1,4)=="LZMA" and long(s,4)==raw and long(s,8)==n-17,"bad compressed lump")
            -- Convert Valve's wrapper to the LZMA-alone header of util.Decompress.
            s=util.Decompress(s:sub(13,17)..s:sub(5,8)..string.rep("\0",4)..s:sub(18),raw)
            assert(s and #s==raw,"cannot decompress geometry")
        end
        assert(#s%stride==0,"unsupported lump layout")
        return s
    end
    local nodes,models,leafbrush=lump(5,32),lump(14,48),lump(17,2)
    local leafVersion=long(header,8+16*10+8)
    assert(leafVersion==0 or leafVersion==1,"unsupported leaf layout")
    local stride=leafVersion==0 and 56 or 32
    local leaves,brushes,sides,planes=lump(10,stride),lump(18,12),lump(19,8),lump(1,20)
    local info,tex=lump(6,72),lump(2,32)
    local ids,seen,stack={},{},{long(models,36)}
    while #stack>0 do
        local i=table.remove(stack)
        if not seen[i] then
            seen[i]=true
            if i>=0 then
                assert(i<#nodes/32,"invalid BSP node")
                stack[#stack+1]=long(nodes,32*i+4)
                stack[#stack+1]=long(nodes,32*i+8)
            else
                local k=(-1-i)*stride
                assert(k<#leaves,"invalid leaf")
                local first=short(leaves,k+24)
                for j=first,first+short(leaves,k+26)-1 do
                    local b=short(leafbrush,2*j)
                    assert(b<#brushes/12,"invalid leaf brush")
                    ids[b]=true
                end
            end
        end
    end

    local out={}
    local function add(a,b,finish,skin)
        for j=1,3 do
            a[j]=max(-16384,floor(a[j]*2+.5)*.5)
            b[j]=min(16383.5,floor(b[j]*2+.5)*.5)
            if a[j]>=b[j] then return end
            if b[j]-a[j]>4096 then
                local mid=Vector(b)
                mid[j]=a[j]+4096
                add(Vector(a),mid,finish,skin)
                a[j]=mid[j]
                add(a,b,finish,skin)
                return
            end
        end
        assert(#out<32768,"map exceeds cell budget")
        out[#out+1]={lo=a,hi=b,finish=finish,facade=skin,scars=0,role=0,circuit=0}
    end
    local function material(i)
        if i>=#info/72 then return 0 end
        local flags=long(info,i*72+64)
        if bit.band(flags,6)~=0 then return -1 end
        if bit.band(flags,128)~=0 then return 0 end
        local index=long(info,i*72+68)
        if index<0 or index>=#tex/32 then return 0 end
        local id=long(tex,index*32+12)
        return id>=0 and id<4095 and id+1 or 0
    end

    local function brush(id)
        local p=12*id
        local flags=long(brushes,p+8)
        if bit.band(flags,11)==0 or bit.band(flags,48)~=0 then return end
        local first,n=long(brushes,p),long(brushes,p+4)
        assert(first>=0 and n>=4 and n<=256 and first+n<=#sides/8,"invalid brush")
        local lo,hi=Vector(-32768,-32768,-32768),Vector(32768,32768,32768)
        local weight,cuts,skin,sky=Vector(),{},0,false
        for j=first,first+n-1 do
            local side=8*j
            local plane=20*short(sides,side)
            local normal,d,axis=vector(planes,plane),real(planes,plane+12),long(planes,plane+16)+1
            local bevel=sides:byte(side+7)~=0
            if axis>=1 and axis<=3 and abs(normal[axis])>.9999 then
                if normal[axis]<0 then lo[axis]=max(lo[axis],-d)
                else hi[axis]=min(hi[axis],d) end
            elseif not bevel then
                cuts[#cuts+1]={n=normal,d=d}
                for a=1,3 do weight[a]=weight[a]+abs(normal[a]) end
            end
            if not bevel and skin==0 then
                local m=material(short(sides,side+2))
                if m<0 then sky=true else skin=m end
            end
        end
        if sky and skin==0 then return end
        local finish=bit.band(flags,2)~=0 and 8 or 0
        local a=1
        for j=1,3 do
            assert(lo[j]>=-16385 and hi[j]<=16385 and hi[j]>lo[j],"invalid axial bounds")
            if weight[j]*(hi[j]-lo[j])>weight[a]*(hi[a]-lo[a]) then a=j end
        end
        if #cuts==0 then add(lo,hi,finish,skin) return end
        local u,v=a%3+1,(a+1)%3+1
        local function count(j) return weight[j]>.00001 and min(24,math.ceil((hi[j]-lo[j])/32)) or 1 end
        local nu,nv=count(u),count(v)
        while nu*nv>64 do
            if nu>nv then nu=math.ceil(nu*.5) else nv=math.ceil(nv*.5) end
        end
        local du,dv=(hi[u]-lo[u])/nu,(hi[v]-lo[v])/nv
        for x=0,nu-1 do for y=0,nv-1 do
            local l,h=Vector(lo),Vector(hi)
            l[u],h[u]=lo[u]+x*du,lo[u]+(x+1)*du
            l[v],h[v]=lo[v]+y*dv,lo[v]+(y+1)*dv
            for _,cut in ipairs(cuts) do
                local normal=cut.n
                local d=cut.d-.5*((l[u]+h[u])*normal[u]+(l[v]+h[v])*normal[v])
                if normal[a]>.00001 then h[a]=min(h[a],d/normal[a])
                elseif normal[a]<-.00001 then l[a]=max(l[a],d/normal[a])
                elseif d<0 then h[a]=l[a] break end
            end
            add(l,h,finish,skin)
        end end
    end
    for id in pairs(ids) do brush(id) end

    -- Rebuild the position grid of each displacement, including vertical
    -- cliffs. A thin slab leaves tunnels underneath the surface accessible.
    local disp=lump(26,176)
    if #disp>0 then
        local faces,verts,edges,surf,delta=lump(7,56),lump(3,12),lump(12,4),lump(13,4),lump(33,20)
        if #faces==0 then faces=lump(58,56) end
        for i=0,#disp-1,176 do
            if bit.band(long(disp,i+32),11)~=0 then
                local face=56*short(disp,i+36)
                local power=long(disp,i+20)
                assert(power>=2 and power<=4 and short(faces,face+8)==4,"invalid displacement")
                local start,corner,first,best=vector(disp,i),{},0,math.huge
                for j=0,3 do
                    local edge=long(surf,(long(faces,face+4)+j)*4)
                    corner[j]=vector(verts,short(edges,abs(edge)*4+(edge<0 and 2 or 0))*12)
                    local dist=start:DistToSqr(corner[j])
                    if dist<best then first,best=j,dist end
                end
                local grid,n={},2^power
                for j=0,(n+1)^2-1 do
                    local u,v=floor(j/(n+1))/n,j%(n+1)/n
                    local l=LerpVector(u,corner[first],corner[(first+1)%4])
                    local r=LerpVector(u,corner[(first+3)%4],corner[(first+2)%4])
                    local k=20*(long(disp,i+12)+j)
                    grid[j]=LerpVector(v,l,r)+vector(delta,k)*real(delta,k+12)
                end
                local normal=vector(planes,short(faces,face)*20)
                local axis=1
                for j=2,3 do if abs(normal[j])>abs(normal[axis]) then axis=j end end
                local positive=(normal[axis]>0)~=(faces:byte(face+3)~=0)
                local skin=max(0,material(short(faces,face+10)))
                for y=0,n-1 do for x=0,n-1 do
                    local k=y*(n+1)+x
                    local a,b,avg=Vector(grid[k]),Vector(grid[k]),0
                    for _,j in ipairs({k,k+1,k+n+1,k+n+2}) do
                        for t=1,3 do
                            a[t]=min(a[t],grid[j][t])
                            b[t]=max(b[t],grid[j][t])
                        end
                        avg=avg+grid[j][axis]*.25
                    end
                    if positive then a[axis]=a[axis]-32 b[axis]=avg
                    else b[axis]=b[axis]+32 a[axis]=avg end
                    add(a,b,14,skin)
                end end
            end
        end
    end
    assert(#out>0,"no supported world geometry")
    return out
end

return function()
    local f=file.Open("maps/"..game.GetMap()..".bsp","rb","GAME")
    if not f then return nil,"map is not mounted" end
    local ok,result=pcall(read,f)
    f:Close()
    if not ok then return nil,result end
    return result
end
