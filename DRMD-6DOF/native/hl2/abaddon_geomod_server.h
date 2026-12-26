#ifndef ABADDON_GEOMOD_SERVER_H
#define ABADDON_GEOMOD_SERVER_H

#include "igamesystem.h"
#include "entitylist.h"
#include "abaddon_geomod_cut.h"

static ConVar d6_geomod_rockets( "d6_geomod_rockets", "1", 0,
    "Replace the upper plasma feed with demolition rockets on d6_geomod" );

class CAbaddonGeo : public CBaseEntity
{
public:
    DECLARE_CLASS( CAbaddonGeo, CBaseEntity );
    DECLARE_SERVERCLASS();
    DECLARE_DATADESC();

    Vector m_size;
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
    DEFINE_KEYFIELD( m_size, FIELD_VECTOR, "dimensions" ),
    DEFINE_KEYFIELD( m_finish, FIELD_INTEGER, "finish" ),
END_DATADESC()

// Queue changes until after traces, blast occlusion tests and physics callbacks.
// Reserve replacement entities before removing anything. A failed split must
// never erase a room, leave invisible collision or exhaust Source edicts.
class CAbaddonExcavation : public CAutoGameSystemPerFrame
{
    struct Hit { Vector point; float radius; };
    struct Piece { abaddon::GeoBox bounds; int finish; };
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
                Piece piece = {cut.pieces[i], wall->m_finish.Get()};
                plan.AddToTail( piece );
            }
        }
        if ( !old.Count() ) return;
        if ( total - old.Count() + plan.Count() > 768 ||
             gEntList.NumberOfEdicts() + plan.Count() >= MAX_EDICTS - 192 )
        {
            DevMsg( "GeoMod: split deferred by entity budget\n" );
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
        if ( !point.IsValid() || radius < 16 || m_queue.Count() >= 32 ) return;
        Hit hit = {point, radius};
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
