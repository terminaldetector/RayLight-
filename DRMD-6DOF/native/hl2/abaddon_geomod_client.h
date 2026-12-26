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
    int m_finish;
    bool ShouldDraw() OVERRIDE { return !IsDormant() && !IsEffectActive( EF_NODRAW ); }
    RenderGroup_t GetRenderGroup() OVERRIDE { return RENDER_GROUP_OPAQUE_ENTITY; }
    void GetRenderBounds( Vector &low, Vector &high ) OVERRIDE
    {
        low = CollisionProp()->OBBMins();
        high = CollisionProp()->OBBMaxs();
    }
    int DrawModel( int flags ) OVERRIDE
    {
        if ( !( flags & STUDIO_RENDER ) ) return 0;
        static CMaterialReference panel;
        if ( !panel ) panel.Init( "drmd/geomod_panel", TEXTURE_GROUP_OTHER );
        CMatRenderContextPtr context( materials );
        context->Bind( panel );
        IMesh *mesh = context->GetDynamicMesh();
        CMeshBuilder builder;
        builder.Begin( mesh, MATERIAL_QUADS, 6 );
        Vector low, high;
        GetRenderBounds( low, high );
        low += GetAbsOrigin();
        high += GetAbsOrigin();
        const int colors[][3] = { {146,170,183}, {247,144,54}, {65,110,135}, {46,218,201} };
        const int *rgb = colors[m_finish & 3];
        for ( int a = 0; a < 3; ++a )
        {
            int u = (a+1)%3, v = (a+2)%3;
            for ( int side = 0; side < 2; ++side )
            {
                const float light = a == 2 ? (side ? 1.f : 0.48f) : (a == 0 ? 0.84f : 0.66f);
                for ( int i = 0; i < 4; ++i )
                {
                    Vector p;
                    p[a] = side ? high[a] : low[a];
                    p[u] = (i == 1 || i == 2) ? high[u] : low[u];
                    p[v] = ((i >= 2) != (side != 0)) ? high[v] : low[v];
                    builder.Position3fv( p.Base() );
                    builder.TexCoord2f( 0, p[u]/128.f, p[v]/128.f );
                    builder.Color4ub( (byte)(rgb[0]*light), (byte)(rgb[1]*light), (byte)(rgb[2]*light), 255 );
                    builder.AdvanceVertex();
                }
            }
        }
        builder.End();
        mesh->Draw();
        return 1;
    }
};
IMPLEMENT_CLIENTCLASS_DT( C_AbaddonGeo, DT_AbaddonGeo, CAbaddonGeo )
    RecvPropInt( RECVINFO( m_finish ) ),
END_RECV_TABLE()
#endif
