#ifndef ABADDON_GEO_LIVE_H
#define ABADDON_GEO_LIVE_H

#include "filesystem.h"
#include "mathlib/vector4d.h"

static ConVar d6_geomod_active("d6_geomod_active","0",FCVAR_REPLICATED|FCVAR_DONTRECORD,"GeoMod session state");
static bool s_geoLive, s_geoCollision;
bool AbaddonGeoLive() { return s_geoLive; }
static void GeoLiveRestore()
{
    if ( s_geoLive ) return;
    s_geoLive=true;
    s_geoCollision=g_PhysWorldObject && g_PhysWorldObject->IsCollisionEnabled();
    if ( s_geoCollision ) g_PhysWorldObject->EnableCollisions(false);
    d6_geomod_active.SetValue(1);
}
static void GeoLiveReset()
{
    if ( s_geoLive && s_geoCollision && g_PhysWorldObject ) g_PhysWorldObject->EnableCollisions(true);
    s_geoLive=false;
    d6_geomod_active.SetValue(0);
    s_nextFall=0;
}

// Geometry comes from the loaded collision model. The mounted BSP is only
// consulted for optional brush material indices (no write, no map change).
class GeoLiveSkins
{
    CUtlVector<int> brushes, sides, info, data;
    static void Read( FileHandle_t file, int lump, int stride, CUtlVector<int> &out )
    {
        int h[4];
        filesystem->Seek(file,8+16*lump,FILESYSTEM_SEEK_HEAD);
        if ( filesystem->Read(h,sizeof(h),file)!=sizeof(h) || h[0]<1036 || h[1]<=0 ||
             h[1]>8388608 || h[1]%stride || h[3] ) return;
        out.SetCount(h[1]/4);
        filesystem->Seek(file,h[0],FILESYSTEM_SEEK_HEAD);
        if ( filesystem->Read(out.Base(),h[1],file)!=h[1] ) out.RemoveAll();
    }
public:
    GeoLiveSkins()
    {
        char path[MAX_PATH];
        Q_snprintf(path,sizeof(path),"maps/%s.bsp",STRING(gpGlobals->mapname));
        FileHandle_t f=filesystem->Open(path,"rb","GAME");
        if ( !f ) return;
        Read(f,18,12,brushes);
        Read(f,19,8,sides);
        Read(f,6,72,info);
        Read(f,2,32,data);
        filesystem->Close(f);
    }
    int Get( int id ) const
    {
        if ( id<0 || id>=brushes.Count()/3 ) return 0;
        int first=brushes[id*3], n=brushes[id*3+1];
        if ( first<0 || n<1 || n>256 || first>sides.Count()/2-n ) return 0;
        bool sky=false;
        for ( int j=first; j<first+n; ++j )
        {
            int ti=sides[2*j]>>16;
            if ( ti<0 || ti>=info.Count()/18 || (sides[2*j+1]&0xff0000) ) continue;
            int flags=info[18*ti+16], tex=info[18*ti+17];
            if ( flags&(SURF_SKY|SURF_SKY2D) ) { sky=true; continue; }
            if ( (flags&SURF_NODRAW) || tex<0 || tex>=data.Count()/8 ) continue;
            int index=data[tex*8+3];
            if ( index>=0 && index<4095 ) return index+1;
        }
        return sky ? -1 : 0;
    }
};

class GeoLiveScene
{
    typedef abaddon::GeoPiece Piece;
    CUtlVector<Piece> pieces;
    GeoLiveSkins skins;
    bool overflow;

    void Add( Piece p )
    {
        if ( overflow ) return;
        for ( int i=0; i<3; ++i )
        {
            float &lo=p.bounds.lo[i], &hi=p.bounds.hi[i];
            lo=MAX(-16384.f,floorf(lo*2+.5f)*.5f);
            hi=MIN(16383.5f,floorf(hi*2+.5f)*.5f);
            if ( !(hi>lo) ) return;
            if ( hi-lo>4096 )
            {
                Piece left=p;
                left.bounds.hi[i]=lo+4096;
                lo+=4096;
                Add(left);
                Add(p);
                return;
            }
        }
        if ( pieces.Count()>=32768 ) { overflow=true; return; }
        pieces.AddToTail(p);
    }

    // Intersect a column with the brush half-spaces. Sample only varying
    // axes. A wedge or diagonal wall must not fill its entire bounding box.
    bool Brush( int id, CUtlVector<Vector4D> &planes )
    {
        int flags=0;
        planes.RemoveAll();
        if ( !enginetrace->GetBrushInfo(id,&planes,&flags) || planes.Count()<4 || planes.Count()>512 ) return false;
        if ( !(flags&(CONTENTS_SOLID|CONTENTS_WINDOW|CONTENTS_GRATE)) || (flags&(CONTENTS_SLIME|CONTENTS_WATER)) ) return true;
        Piece p={};
        p.facade=skins.Get(id);
        if ( p.facade<0 ) return true;
        p.finish=(flags&CONTENTS_WINDOW) ? 8 : 0;
        abaddon::GeoBox &box=p.bounds;
        float weights[3]={};
        for ( int a=0; a<3; ++a ) { box.lo[a]=-32768; box.hi[a]=32768; }
        CUtlVector<Vector4D> cuts;
        int axial=0;
        for ( int j=0; j<planes.Count(); ++j )
        {
            const Vector4D &n=planes[j];
            int a=0;
            for ( ; a<3 && fabsf(n[a])<.999999f; ++a ) {}
            if ( a<3 )
            {
                if ( n[a]<0 ) box.lo[a]=-n.w;
                else box.hi[a]=n.w;
                axial|=1<<(2*a+(n[a]>0));
                continue;
            }
            cuts.AddToTail(n);
            for ( int k=0; k<3; ++k ) weights[k]+=fabsf(n[k]);
        }
        if ( axial!=63 ) return false;
        // Different Source interfaces expose n.x=d or n.x+d=0.
        float sign=box.lo[0]>box.hi[0] ? -1.f : 1.f;
        int axis=0;
        for ( int a=0; a<3; ++a )
        {
            box.lo[a]*=sign;
            box.hi[a]*=sign;
            if ( !(box.lo[a]<box.hi[a]) || box.lo[a]<-16385 || box.hi[a]>16385 ) return false;
            if ( weights[a]*(box.hi[a]-box.lo[a])>weights[axis]*(box.hi[axis]-box.lo[axis]) ) axis=a;
        }
        if ( !cuts.Count() ) { Add(p); return true; }
        int u=(axis+1)%3, v=(axis+2)%3;
        int nu=weights[u]>.00001f ? MIN(24,(int)ceilf((box.hi[u]-box.lo[u])/32)) : 1;
        int nv=weights[v]>.00001f ? MIN(24,(int)ceilf((box.hi[v]-box.lo[v])/32)) : 1;
        while ( nu*nv>64 ) { if ( nu>nv ) nu=(nu+1)/2; else nv=(nv+1)/2; }
        for ( int x=0; x<nu; ++x ) for ( int y=0; y<nv; ++y )
        {
            Piece part=p;
            abaddon::GeoBox &r=part.bounds;
            float du=(box.hi[u]-box.lo[u])/nu, dv=(box.hi[v]-box.lo[v])/nv;
            r.lo[u]=box.lo[u]+x*du;
            r.hi[u]=box.lo[u]+(x+1)*du;
            r.lo[v]=box.lo[v]+y*dv;
            r.hi[v]=box.lo[v]+(y+1)*dv;
            for ( int i=0; i<cuts.Count(); ++i )
            {
                const Vector4D &n=cuts[i];
                float d=sign*n.w-.5f*((r.lo[u]+r.hi[u])*n[u]+(r.lo[v]+r.hi[v])*n[v]);
                if ( n[axis]>.00001f ) r.hi[axis]=MIN(r.hi[axis],d/n[axis]);
                else if ( n[axis]<-.00001f ) r.lo[axis]=MAX(r.lo[axis],d/n[axis]);
                else if ( d<0 ) { r.hi[axis]=r.lo[axis]; break; }
            }
            Add(part);
        }
        return true;
    }
    void Terrain( const Vector &minPos, const Vector &maxPos )
    {
        CPhysCollide *terrain=enginetrace->GetCollidableFromDisplacementsInAABB(minPos,maxPos);
        if ( !terrain ) return;
        Vector *vertices=NULL;
        int count=physcollision->CreateDebugMesh(terrain,&vertices);
        for ( int i=0; i+2<count && !overflow; i+=3 )
        {
            Piece p={};
            p.finish=14;
            const Vector *t=vertices+i;
            int thin=0;
            for ( int k=0; k<3; ++k )
            {
                p.bounds.lo[k]=MIN(t[0][k],MIN(t[1][k],t[2][k]));
                p.bounds.hi[k]=MAX(t[0][k],MAX(t[1][k],t[2][k]));
                if ( p.bounds.hi[k]-p.bounds.lo[k]<p.bounds.hi[thin]-p.bounds.lo[thin] ) thin=k;
            }
            p.bounds.hi[thin]=(p.bounds.hi[thin]+p.bounds.lo[thin])*.5f;
            p.bounds.lo[thin]-=24;
            Add(p);
        }
        if ( vertices ) physcollision->DestroyDebugMesh(count,vertices);
        physcollision->DestroyCollide(terrain);
    }

    static int Compare( const Piece *a, const Piece *b )
    {
        for ( int k=0; k<3; ++k )
        {
            float d=floorf(a->bounds.lo[k]/4096)-floorf(b->bounds.lo[k]/4096);
            if ( d!=0 ) return d<0 ? -1 : 1;
        }
        return Piece::Compare<2>(a,b);
    }
public:
    GeoLiveScene() : overflow(false) {}
    bool Load( CBasePlayer *pilot )
    {
        const Vector limit(16384,16384,16384);
        CUtlVector<int> ids;
        CUtlVector<Vector4D> planes;
        enginetrace->GetBrushesInAABB(-limit,limit,&ids,CONTENTS_SOLID|CONTENTS_WINDOW|CONTENTS_GRATE);
        for ( int i=0; i<ids.Count() && !overflow; ++i )
            if ( !Brush(ids[i],planes) ) { Warning("GeoMod: invalid brush %d\n",ids[i]); return false; }
        Terrain(-limit,limit);
        if ( overflow || !pieces.Count() ) return false;
        for ( int j=0; j<pieces.Count(); ++j ) pieces[j].original=-1;
        pieces.SetCountNonDestructively(Piece::Compact(pieces.Base(),pieces.Count()));
        pieces.Sort(Compare);
        int count=pieces.Count();
        Msg("GeoMod: %d brushes, %d cells\n",ids.Count(),count);
        if ( count>640*abaddon::GeoCells || gEntList.NumberOfEdicts()+(count+15)/16>=MAX_EDICTS-256 ) return false;
        CUtlVector<CAbaddonGeo*> made;
        if ( !GeoPack(pieces.Base(),count,true,made) || made.Count()>640 )
        {
            GeoRollback(made);
            return false;
        }
        CTraceFilterSimple base(pilot,COLLISION_GROUP_PLAYER_MOVEMENT);
        CGeoDynamicFilter filter(&base);
        trace_t tr;
        const Vector pos=pilot->GetAbsOrigin();
        UTIL_TraceHull(pos,pos,pilot->WorldAlignMins(),pilot->WorldAlignMaxs(),MASK_PLAYERSOLID,&filter,&tr);
        if ( tr.startsolid )
        {
            GeoRollback(made);
            Warning("GeoMod: move to open space before enabling.\n");
            return false;
        }
        GeoCheckGroups(true);
        return true;
    }
};

CON_COMMAND( d6_geomod_live, "1: activate destructible world in memory. 0: return to the original map" )
{
    CBasePlayer *pilot=UTIL_GetCommandClient();
    if ( !pilot || gpGlobals->maxClients!=1 ) return;
    bool enable=args.ArgC()<2 || atoi(args[1])!=0;
    if ( enable==s_geoLive ) return;
    if ( !enable )
    {
        trace_t tr;
        UTIL_TraceHull(pilot->GetAbsOrigin(),pilot->GetAbsOrigin(),pilot->WorldAlignMins(),pilot->WorldAlignMaxs(),
            MASK_PLAYERSOLID_BRUSHONLY,pilot,COLLISION_GROUP_PLAYER_MOVEMENT,&tr);
        if ( tr.startsolid ) pilot->Teleport(&s_geoEntry,NULL,&vec3_origin);
        GeoLiveReset();
        CBaseEntity *it=NULL;
        while ( (it=gEntList.FindEntityByClassname(it,"d6_geomod"))!=NULL )
        {
            CAbaddonGeo *e=static_cast<CAbaddonGeo*>(it);
            if ( e->m_live ) { e->SetSolid(SOLID_NONE); UTIL_Remove(e); }
        }
        Msg("GeoMod Live off\n");
        return;
    }
    if ( !pilot->IsAlive() || pilot->IsInAVehicle() ) return;
    if ( gEntList.FindEntityByClassname(NULL,"d6_geomod") )
    {
        Warning("GeoMod: map already contains GeoMod solids. Clear test panels first.\n");
        return;
    }
    s_geoEntry=pilot->GetAbsOrigin();
    GeoLiveScene scene;
    if ( !scene.Load(pilot) )
    {
        Warning("GeoMod: unsupported world or insufficient edicts. Original collision retained.\n");
        return;
    }
    s_geoFallen=0;
    GeoLiveRestore();
    Msg("GeoMod Live on. d6_geomod_live 0 returns to the original BSP.\n");
}
#endif
