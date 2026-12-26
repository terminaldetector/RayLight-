#ifndef ABADDON_GEOMOD_CLIENT_H
#define ABADDON_GEOMOD_CLIENT_H

#include "materialsystem/imesh.h"
#include "model_types.h"
#include "materialsystem/MaterialSystemUtil.h"

// The base entity replicates the same bounds the server uses for SOLID_BBOX.
// Project the panel grid in world space so it stays put when a face splits.
class C_AbaddonGeo : public C_BaseEntity
{
public:
    DECLARE_CLASS( C_AbaddonGeo, C_BaseEntity );
    DECLARE_CLIENTCLASS();
    int m_finish, m_scars;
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
        const Vector size = high-low;
        const bool space = m_finish == 13;
        int axis = size.x < size.y ? 0 : 1;
        if ( size.z < size[axis] ) axis = 2;
        const float center[] = {3296,0,704};
        const int face = axis*2+(GetAbsOrigin()[axis] > center[axis] ? 1 : 0);
        const int slot = space ? 5+face : m_finish == 8 ? 1 : m_finish == 9 ? 2 :
            m_finish >= 10 && m_finish <= 12 ? 3 : m_finish == 4 || m_finish == 14 ? 4 : 0;
        int broken = 0;
        for ( int i = 0; i < 6; ++i ) broken += (m_scars >> i) & 1;
        if ( broken < 6 ) DrawFaces( low, high, slot, false, 6-broken );
        if ( broken ) DrawFaces( low, high, 11, true, broken );
        return 1;
    }

    void DrawFaces( const Vector &low, const Vector &high, int slot, bool broken, int count )
    {
        const Vector size = high-low;
        const bool space = m_finish == 13;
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
        context->Bind( refs[slot] );
        IMesh *mesh = context->GetDynamicMesh();
        CMeshBuilder builder;
        builder.Begin( mesh, MATERIAL_QUADS, count );
        const int colors[][3] = {
            {146,170,183},{247,144,54},{65,110,135},{46,218,201},
            {193,171,148},{90,104,127},{43,60,77},{255,57,32},
            {255,255,255},{255,155,42},{255,212,56},{75,255,122},
            {64,228,255},{255,255,255},{253,146,57},{130,159,167}};
        const int core[] = {164,158,150};
        const int *rgb = broken ? core : colors[m_finish & 15];
        const float scale[] = {6592,2176,1664};
        const float offset[] = {0,-1088,-128};
        for ( int a = 0; a < 3; ++a )
        {
            int u = (a+1)%3, v = (a+2)%3;
            for ( int side = 0; side < 2; ++side )
            {
                if ( ((m_scars & (1 << (2*a+side))) != 0) != broken ) continue;
                const float light = !broken && (m_finish >= 8 || m_finish == 3 || m_finish == 7) ? 1.f : a == 2 ? (side ? 1.f : 0.48f) : (a == 0 ? 0.84f : 0.66f);
                for ( int i = 0; i < 4; ++i )
                {
                    Vector p;
                    p[a] = side ? high[a] : low[a];
                    p[u] = (i == 1 || i == 2) ? high[u] : low[u];
                    p[v] = ((i >= 2) != (side != 0)) ? high[v] : low[v];
                    builder.Position3fv( p.Base() );
                    float s = p[u]/128.f, t = p[v]/128.f;
                    if ( space ) { s = (p[u]-offset[u])/scale[u]; t = (p[v]-offset[v])/scale[v]; }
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
    RecvPropInt( RECVINFO( m_scars ) ),
    RecvPropInt( RECVINFO( m_finish ) ),
END_RECV_TABLE()
#endif
