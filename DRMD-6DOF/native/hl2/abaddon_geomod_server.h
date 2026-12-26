#ifndef ABADDON_GEOMOD_SERVER_H
#define ABADDON_GEOMOD_SERVER_H

#include "igamesystem.h"
#include "entitylist.h"
#include "abaddon_geomod_cut.h"

static ConVar d6_geomod_rockets( "d6_geomod_rockets", "1", FCVAR_REPLICATED,
    "Upper plasma feed fires rockets: 0 off, 1 on d6_geomod, 2 on all maps", true, 0, true, 2 );

class CAbaddonGeo : public CBaseEntity
{
public:
    DECLARE_CLASS( CAbaddonGeo, CBaseEntity );
    DECLARE_SERVERCLASS();
    DECLARE_DATADESC();

    Vector m_size;
    bool m_placed;
    CNetworkVar( int, m_finish );
    // Model-less entities normally have transmission disabled.
    int UpdateTransmitState() OVERRIDE { return SetTransmitState( FL_EDICT_PVSCHECK ); }
    void Spawn() OVERRIDE
    {
        BaseClass::Spawn();
        if ( !m_size.IsValid() || m_size.x <= 0 || m_size.y <= 0 || m_size.z <= 0 ||
             m_size.x > 4096 || m_size.y > 4096 || m_size.z > 4096 )
        {
            UTIL_Remove( this );
            return;
        }
        SetMoveType( MOVETYPE_NONE );
        SetSolid( SOLID_BBOX );
        UTIL_SetSize( this, -0.5f*m_size, 0.5f*m_size );
        VPhysicsInitStatic();
        m_takedamage = DAMAGE_EVENTS_ONLY;
        AddEffects( EF_NOSHADOW );
    }
    void TraceAttack( const CTakeDamageInfo &info, const Vector &dir, trace_t *tr,
                      CDmgAccumulator *accumulator ) OVERRIDE;
};

LINK_ENTITY_TO_CLASS( d6_geomod, CAbaddonGeo );
IMPLEMENT_SERVERCLASS_ST( CAbaddonGeo, DT_AbaddonGeo )
    SendPropInt( SENDINFO( m_finish ), 2, SPROP_UNSIGNED ),
END_SEND_TABLE()
BEGIN_DATADESC( CAbaddonGeo )
    DEFINE_FIELD( m_placed, FIELD_BOOLEAN ),
    DEFINE_KEYFIELD( m_size, FIELD_VECTOR, "dimensions" ),
    DEFINE_KEYFIELD( m_finish, FIELD_INTEGER, "finish" ),
END_DATADESC()

// Queue changes until after traces, blast occlusion tests and physics callbacks.
// Reserve replacement entities before removing anything. A failed split must
// never erase a room, leave invisible collision or exhaust Source edicts.
class CAbaddonExcavation : public CAutoGameSystemPerFrame
{
    struct Hit { Vector point; float radius; };
    struct Piece { abaddon::GeoBox bounds; int finish; bool placed; };
    CUtlVector<Hit> m_queue;

    void Excavate( const Hit &event )
    {
        CUtlVector<CAbaddonGeo *> old, spawned;
        CUtlVector<Piece> plan;
        int total = 0;
        CBaseEntity *e = NULL;
        while ( ( e = gEntList.FindEntityByClassname( e, "d6_geomod" ) ) != NULL )
        {
            if ( e->IsMarkedForDeletion() ) continue;
            ++total;
            CAbaddonGeo *wall = static_cast<CAbaddonGeo *>( e );
            const Vector center = wall->GetAbsOrigin();
            abaddon::GeoBox box;
            for ( int i = 0; i < 3; ++i )
            {
                box.lo[i] = center[i] - wall->m_size[i]*0.5f;
                box.hi[i] = center[i] + wall->m_size[i]*0.5f;
            }
            abaddon::GeoCut cut;
            if ( !cut.Carve( box, event.point.Base(), event.radius ) ) continue;
            old.AddToTail( wall );
            for ( int i = 0; i < cut.count; ++i )
            {
                Piece piece = {cut.pieces[i], wall->m_finish.Get(), wall->m_placed};
                plan.AddToTail( piece );
            }
        }
        if ( !old.Count() ) return;
        if ( total - old.Count() + plan.Count() > 768 ||
             gEntList.NumberOfEdicts() + plan.Count() >= MAX_EDICTS - 192 )
        {
            DevMsg( "GeoMod: split skipped by entity budget\n" );
            return;
        }
        for ( int i = 0; i < plan.Count(); ++i )
        {
            CAbaddonGeo *wall = static_cast<CAbaddonGeo *>( CreateEntityByName( "d6_geomod" ) );
            if ( !wall ) break;
            const abaddon::GeoBox &b = plan[i].bounds;
            Vector center;
            for ( int j = 0; j < 3; ++j )
            {
                center[j] = 0.5f*( b.lo[j] + b.hi[j] );
                wall->m_size[j] = b.hi[j] - b.lo[j];
            }
            wall->SetAbsOrigin( center );
            wall->m_finish = plan[i].finish;
            wall->m_placed = plan[i].placed;
            if ( DispatchSpawn( wall ) < 0 ) break;
            spawned.AddToTail( wall );
        }
        CUtlVector<CAbaddonGeo *> &retire = spawned.Count() == plan.Count() ? old : spawned;
        for ( int i = 0; i < retire.Count(); ++i )
        {
            retire[i]->SetSolid( SOLID_NONE );
            UTIL_Remove( retire[i] );
        }
        if ( spawned.Count() == plan.Count() )
            UTIL_Smoke( event.point, event.radius * 0.048f, 16 );
    }
public:
    CAbaddonExcavation() : CAutoGameSystemPerFrame( "AbaddonExcavation" ) {}
    void Queue( const Vector &point, float radius )
    {
        if ( !point.IsValid() || radius < 16 ) return;
        Vector center;
        for ( int j = 0; j < 3; ++j ) center[j] = abaddon::GeoCut::Snap( point[j] );
        for ( int i = 0; i < m_queue.Count(); ++i )
        {
            if ( m_queue[i].point != center ) continue;
            m_queue[i].radius = MAX( radius, m_queue[i].radius );
            return;
        }
        if ( m_queue.Count() >= 32 ) return;
        Hit hit = {center, radius};
        m_queue.AddToTail( hit );
    }
    void LevelShutdownPreEntity() OVERRIDE { m_queue.RemoveAll(); }
    void FrameUpdatePostEntityThink() OVERRIDE
    {
        for ( int i = 0; i < m_queue.Count(); ++i )
            Excavate( m_queue[i] );
        m_queue.RemoveAll();
    }
};
static CAbaddonExcavation s_excavation;

// Temporary, saveable test geometry. Never remove a level-authored volume,
// trigger, or campaign brush when clearing a player's test pieces.
static int AbaddonGeoCount( bool clear, int &placed )
{
    int count = 0;
    placed = 0;
    CBaseEntity *e = NULL;
    while ( ( e = gEntList.FindEntityByClassname( e, "d6_geomod" ) ) != NULL )
    {
        if ( e->IsMarkedForDeletion() ) continue;
        ++count;
        if ( !static_cast<CAbaddonGeo *>( e )->m_placed ) continue;
        ++placed;
        if ( clear ) UTIL_Remove( e );
    }
    return count;
}

CON_COMMAND( d6_geomod_status, "Print live GeoMod pieces and Source edict usage" )
{
    int placed;
    const int count = AbaddonGeoCount( false, placed );
    Msg( "ABADDON_GEOMOD pieces=%d placed=%d edicts=%d/%d\n", count, placed,
        gEntList.NumberOfEdicts(), MAX_EDICTS );
}

CON_COMMAND( d6_geomod_clear, "Clear only player-placed GeoMod surfaces and their remnants" )
{
    if ( gpGlobals->maxClients != 1 ) return;
    int placed;
    AbaddonGeoCount( true, placed );
    Msg( "ABADDON_GEOMOD cleared=%d\n", placed );
}

CON_COMMAND( d6_geomod_wall, "Aim at flat ground to place a destructible panel" )
{
    CBasePlayer *pilot = UTIL_GetCommandClient();
    int placed;
    if ( !pilot || !pilot->IsAlive() || gpGlobals->maxClients != 1 ||
         AbaddonGeoCount( false, placed ) >= 768 || gEntList.NumberOfEdicts() >= MAX_EDICTS-192 ) return;
    Vector aim;
    AngleVectors( pilot->EyeAngles(), &aim );
    trace_t tr;
    UTIL_TraceLine( pilot->EyePosition(), pilot->EyePosition() + 4096*aim, MASK_SOLID,
        pilot, COLLISION_GROUP_NONE, &tr );
    if ( !tr.DidHitWorld() || tr.startsolid || (tr.surface.flags & SURF_SKY) || tr.plane.normal.z < .95f )
    {
        Msg( "GeoMod: aim at a flat stretch of world floor.\n" );
        return;
    }
    const Vector half = fabsf(aim.x) > fabsf(aim.y) ? Vector(32,256,160) : Vector(256,32,160);
    const Vector center( abaddon::GeoCut::Snap(tr.endpos.x), abaddon::GeoCut::Snap(tr.endpos.y),
        ceilf(tr.endpos.z/16.f)*16.f + half.z );
    UTIL_TraceHull( center, center, -half, half, MASK_SOLID, NULL, COLLISION_GROUP_NONE, &tr );
    if ( tr.DidHit() )
    {
        Msg( "GeoMod: need free space for a 512 x 64 x 320 wall.\n" );
        return;
    }
    CAbaddonGeo *wall = static_cast<CAbaddonGeo *>( CreateEntityByName( "d6_geomod" ) );
    if ( !wall ) return;
    wall->SetAbsOrigin( center );
    wall->m_size = half*2.f;
    wall->m_finish = 1;
    wall->m_placed = true;
    DispatchSpawn( wall );
}

// Engine radius damage visits BodyTarget (normally a distant wall center).
// Process the explosion once, independently of how many pieces it touched.
void AbaddonGeoBlast( const Vector &point, float damage, float radius )
{
    if ( damage <= 0 || radius <= 0 || !gEntList.FindEntityByClassname( NULL, "d6_geomod" ) ) return;
    s_excavation.Queue( point, clamp( MIN( radius * 0.75f, damage * 1.6f ), 16.f, 192.f ) );
}

void CAbaddonGeo::TraceAttack( const CTakeDamageInfo &info, const Vector &dir, trace_t *tr,
                               CDmgAccumulator *accumulator )
{
    if ( info.GetDamage() > 0 && ( info.GetDamageType() & ( DMG_BULLET | DMG_BUCKSHOT | DMG_CLUB ) ) )
        s_excavation.Queue( tr->endpos + dir*8.f, info.GetDamage() >= 20.f ? 32.f : 16.f );
    BaseClass::TraceAttack( info, dir, tr, accumulator );
}
#endif
