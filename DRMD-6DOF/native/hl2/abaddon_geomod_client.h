#ifndef ABADDON_GEOMOD_CLIENT_H
#define ABADDON_GEOMOD_CLIENT_H

#include "materialsystem/imesh.h"
#include "model_types.h"
#include "materialsystem/MaterialSystemUtil.h"

#include "hl2/abaddon_geo_cells.h"
#include "igamesystem.h"
#include "hl2/abaddon_geo_trace.h"
#include "filesystem.h"
#include "materialsystem/imaterialvar.h"
#include "materialsystem/itexture.h"

static ConVar d6_geomod_active("d6_geomod_active","0",FCVAR_REPLICATED|FCVAR_DONTRECORD,"GeoMod session state");
bool AbaddonGeoLive() { return d6_geomod_active.GetBool() && engine->IsInGame(); }

// Resolve the compiler's one-based string table ID in the mounted map. Keep
// the installed texture and project it in world space instead of stretching
// the old lightmap over newly exposed surfaces.
class CAbaddonFacades : public CAutoGameSystem
{
    CMaterialReference m_mats[4096];
    bool m_tried[4096];
    CUtlVector<char> m_names;
    CUtlVector<int> m_offsets;
    bool m_loaded;

    void ReadTable()
    {
        m_loaded=true;
        FileHandle_t f=filesystem->Open(engine->GetLevelName(),"rb","GAME");
        if ( !f ) return;
        int h[8];
        filesystem->Seek(f,8+43*16,FILESYSTEM_SEEK_HEAD);
        if ( filesystem->Read(h,sizeof(h),f)==sizeof(h) && h[0]>=1036 && h[1]>0 && h[1]<=262144 &&
             h[4]>=1036 && h[5]>0 && h[5]<=16384 && !(h[5]%4) && !h[3] && !h[7] )
        {
            m_names.SetCount(h[1]+1);
            m_names[h[1]]=0;
            m_offsets.SetCount(h[5]/4);
            filesystem->Seek(f,h[0],FILESYSTEM_SEEK_HEAD);
            int n=filesystem->Read(m_names.Base(),h[1],f);
            filesystem->Seek(f,h[4],FILESYSTEM_SEEK_HEAD);
            if ( n!=h[1] || filesystem->Read(m_offsets.Base(),h[5],f)!=h[5] ) m_offsets.RemoveAll();
        }
        filesystem->Close(f);
    }
public:
    CAbaddonFacades() : CAutoGameSystem("AbaddonFacades"), m_loaded(false) { Q_memset(m_tried,0,sizeof(m_tried)); }
    void LevelShutdownPostEntity() OVERRIDE
    {
        for ( int i=0; i<4096; ++i ) if ( m_tried[i] ) m_mats[i].Shutdown();
        Q_memset(m_tried,0,sizeof(m_tried));
        m_names.Purge();
        m_offsets.Purge();
        m_loaded=false;
    }

    IMaterial *Get( int id )
    {
        if ( id<=0 || id>=4096 ) return NULL;
        if ( m_tried[id] ) return m_mats[id];
        m_tried[id]=true;
        if ( !m_loaded ) ReadTable();
        if ( id>m_offsets.Count() ) return NULL;
        int start=m_offsets[id-1];
        if ( start<0 || start>=m_names.Count()-1 ) return NULL;
        const char *path=m_names.Base()+start;
        if ( !*path || Q_strlen(path)>=MAX_PATH || Q_strstr(path,"..") || Q_strstr(path,":") ) return NULL;
        IMaterial *mat=materials->FindMaterial(path,TEXTURE_GROUP_WORLD,false);
        if ( !mat || mat->IsErrorMaterial() ) return NULL;
        bool found=false;
        IMaterialVar *base=mat->FindVar("$basetexture",&found,false);
        if ( !found || !base || base->GetType()!=MATERIAL_VAR_TYPE_TEXTURE ) return NULL;
        ITexture *tex=base->GetTextureValue();
        if ( !tex || tex->IsError() ) return NULL;
        KeyValues *vmt=new KeyValues("UnlitGeneric");
        vmt->SetString("$basetexture",tex->GetName());
        vmt->SetInt("$vertexcolor",1);
        vmt->SetInt("$nocull",1);
        char name[2*MAX_PATH];
        Q_snprintf(name,sizeof(name),"__abaddon_geo_%s",path);
        m_mats[id].Init(name,vmt);
        return m_mats[id];
    }
};
static CAbaddonFacades s_geoFacades;

// The base entity replicates the same bounds the server uses for SOLID_BBOX.
// Project the panel grid in world space so it stays put when a face splits.
class C_AbaddonGeo : public C_BaseEntity
{
public:
    DECLARE_CLASS( C_AbaddonGeo, C_BaseEntity );
    DECLARE_CLIENTCLASS();
    int m_finish, m_scars, m_facade;
    char m_compound[abaddon::GeoWire];
    CUtlVector<abaddon::GeoCell> m_cells;
    void OnDataChanged( DataUpdateType_t type ) OVERRIDE
    {
        BaseClass::OnDataChanged(type);
        if ( !m_compound[0] ) { m_cells.RemoveAll(); if ( m_finish!=15 ) s_geoFacades.Get(m_facade); return; }
        m_cells.SetCount(abaddon::GeoCells);
        int n=abaddon::GeoCell::Decode(m_compound,m_cells.Base());
        m_cells.SetCountNonDestructively(n);
        for ( int i=0; i<n; ++i ) s_geoFacades.Get(m_cells[i].facade);
    }
    bool TestCollision( const Ray_t &ray, unsigned mask, trace_t &tr ) OVERRIDE
    {
        return abaddon::GeoCell::Trace(m_cells.Base(),m_cells.Count(),ray,mask,tr);
    }
    bool ShouldDraw() OVERRIDE { return !IsDormant() && !IsEffectActive( EF_NODRAW ); }
    RenderGroup_t GetRenderGroup() OVERRIDE { return m_finish == 8 ? RENDER_GROUP_TRANSLUCENT_ENTITY : RENDER_GROUP_OPAQUE_ENTITY; }
    bool IsTransparent() OVERRIDE { return m_finish == 8; }
    void GetRenderBounds( Vector &low, Vector &high ) OVERRIDE
    {
        low = CollisionProp()->OBBMins();
        high = CollisionProp()->OBBMaxs();
        if ( m_finish == 6 ) { low -= Vector(8,8,8); high += Vector(8,8,8); }
    }
    int DrawModel( int flags ) OVERRIDE
    {
        if ( !( flags & STUDIO_RENDER ) ) return 0;
        Vector low = CollisionProp()->OBBMins() + GetAbsOrigin();
        Vector high = CollisionProp()->OBBMaxs() + GetAbsOrigin();
        if ( !m_compound[0] ) DrawBox(low,high,m_finish,m_scars,m_facade);
        for ( int i=0; i<m_cells.Count(); ++i )
        {
            const abaddon::GeoCell &c=m_cells[i];
            if ( !engine->CullBox(c.lo,c.hi) ) DrawBox(c.lo,c.hi,c.finish,c.scars,c.facade);
        }
        return 1;
    }
    void DrawBox( const Vector &low, const Vector &high, int finish, int scars, int facade )
    {
        const Vector size = high-low;
        const bool space = finish == 13;
        int axis = size.x < size.y ? 0 : 1;
        if ( size.z < size[axis] ) axis = 2;
        const float center[] = {3296,0,704};
        const int face = axis*2+(GetAbsOrigin()[axis] > center[axis] ? 1 : 0);
        const int slot = finish==15 ? 5+clamp(facade-1,0,5) : space ? 5+face : finish == 8 ? 1 : finish == 9 ? 2 :
            finish >= 10 && finish <= 12 ? 3 : finish == 4 || finish == 14 ? 4 : 0;
        int broken = 0;
        for ( int i = 0; i < 6; ++i ) broken += (scars >> i) & 1;
        if ( broken < 6 ) DrawFaces( low, high, slot, false, 6-broken, finish, scars, facade );
        if ( broken ) DrawFaces( low, high, 11, true, broken, finish, scars, 0 );
    }

    void DrawFaces( const Vector &low, const Vector &high, int slot, bool broken, int count, int finish, int scars, int facade )
    {
        const Vector size = high-low;
        const bool space = finish == 13;
        static const char *const names[] = {"panel","glass","gate","switch","strata",
            "stars0","stars1","stars2","stars3","stars4","stars5","fracture"};
        static CMaterialReference refs[12];
        if ( !refs[slot] )
        {
            char path[64];
            Q_snprintf(path,sizeof(path),"drmd/geomod_%s",names[slot]);
            refs[slot].Init(path,TEXTURE_GROUP_OTHER);
        }
        CMatRenderContextPtr context( materials );
        IMaterial *original=slot==0 || slot==4 ? s_geoFacades.Get(facade) : NULL;
        IMaterial *base=refs[slot];
        context->Bind(original ? original : base);
        IMesh *mesh = context->GetDynamicMesh();
        CMeshBuilder builder;
        builder.Begin( mesh, MATERIAL_QUADS, count );
        const int colors[][3] = {
            {146,170,183},{247,144,54},{65,110,135},{46,218,201},
            {193,171,148},{90,104,127},{43,60,77},{255,57,32},
            {255,255,255},{255,155,42},{255,212,56},{75,255,122},
            {64,228,255},{255,255,255},{253,146,57},{130,159,167}};
        const int core[] = {164,158,150};
        const int *rgb = broken ? core : (original || finish==15) ? colors[13] : colors[finish & 15];
        const float scale[] = {6592,2176,1664};
        const float offset[] = {0,-1088,-128};
        for ( int a = 0; a < 3; ++a )
        {
            int u = (a+1)%3, v = (a+2)%3;
            for ( int side = 0; side < 2; ++side )
            {
                if ( ((scars & (1 << (2*a+side))) != 0) != broken ) continue;
                const float light = !broken && (finish >= 8 || finish == 3 || finish == 7) ? 1.f : a == 2 ? (side ? 1.f : 0.48f) : (a == 0 ? 0.84f : 0.66f);
                for ( int i = 0; i < 4; ++i )
                {
                    Vector p;
                    p[a] = side ? high[a] : low[a];
                    p[u] = (i == 1 || i == 2) ? high[u] : low[u];
                    p[v] = ((i >= 2) != (side != 0)) ? high[v] : low[v];
                    builder.Position3fv( p.Base() );
                    float s = p[u]/128.f, t = p[v]/128.f;
                    if ( original )
                    {
                        int horizontal=(a==0 ? 1 : 0), vertical=(a==2 ? 1 : 2);
                        s=p[horizontal]*4.f/MAX(original->GetMappingWidth(),1);
                        t=-p[vertical]*4.f/MAX(original->GetMappingHeight(),1);
                    }
                    else if ( finish==15 ) { s=(p[u]-low[u])/size[u]; t=(p[v]-low[v])/size[v]; }
                    else if ( space ) { s = (p[u]-offset[u])/scale[u]; t = (p[v]-offset[v])/scale[v]; }
                    else if ( slot == 3 || slot == 1 ) { s = (p[u]-low[u])/size[u]; t = (high[v]-p[v])/size[v]; }
                    builder.TexCoord2f( 0, s, t );
                    builder.Color4ub( (byte)(rgb[0]*light), (byte)(rgb[1]*light), (byte)(rgb[2]*light), 255 );
                    builder.AdvanceVertex();
                }
            }
        }
        builder.End();
        mesh->Draw();
    }
};
IMPLEMENT_CLIENTCLASS_DT( C_AbaddonGeo, DT_AbaddonGeo, CAbaddonGeo )
    RecvPropString( RECVINFO( m_compound ) ),
    RecvPropInt( RECVINFO( m_facade ) ),
    RecvPropInt( RECVINFO( m_scars ) ),
    RecvPropInt( RECVINFO( m_finish ) ),
END_RECV_TABLE()
#endif
