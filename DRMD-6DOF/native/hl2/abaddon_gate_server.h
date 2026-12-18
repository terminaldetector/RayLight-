#ifndef ABADDON_GATE_SERVER_H
#define ABADDON_GATE_SERVER_H

#include "itempents.h"
#include "recipientfilter.h"

// The portal adapter is deliberately limited to map-owned Abaddon arenas.
// Retail map progression can rely on walking through a point_viewcontrol or trigger.
class CAbaddonPhaseGate : public CPointEntity
{
    DECLARE_CLASS( CAbaddonPhaseGate, CPointEntity );
    DECLARE_DATADESC();
public:
    void Spawn();
    void Precache() { PrecacheModel( "sprites/laserbeam.vmt" ); }
    static void Place( int polarity );
    int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }
private:
    struct Basis
    {
        Vector n, r, u;
        Basis( const QAngle &angles ) { AngleVectors( angles, &n, &r, &u ); }
        float Reach( const Vector &h ) const { return fabsf(n.x)*h.x + fabsf(n.y)*h.y + fabsf(n.z)*h.z; }
        bool Fits( float x, float y, const Vector &h ) const
        {
            for ( int mask = 0; mask < 8; ++mask )
            {
                const Vector corner( mask&1 ? h.x : -h.x, mask&2 ? h.y : -h.y, mask&4 ? h.z : -h.z );
                const float a = (x + DotProduct(corner, r)) / 48, b = (y + DotProduct(corner, u)) / 58;
                if ( a*a + b*b > 1 ) return false;
            }
            return true;
        }
        Vector Across( const Basis &out, const Vector &v ) const
        {
            return -out.n * DotProduct(v,n) - out.r * DotProduct(v,r) + out.u * DotProduct(v,u);
        }
    };
    void GateThink();
    void Outline();
    void Cross( CHL2_Player *pilot, const Vector &now, const Vector &old );
    CHandle<CAbaddonPhaseGate> m_hExit;
    int m_iPolarity;
    float m_flExpires, m_flDrawAt;
    bool m_bHaveLast;
    Vector m_vecLast;
};
LINK_ENTITY_TO_CLASS( abaddon_phase_gate, CAbaddonPhaseGate );
BEGIN_DATADESC( CAbaddonPhaseGate )
    DEFINE_FIELD( m_hExit, FIELD_EHANDLE ),
    DEFINE_FIELD( m_iPolarity, FIELD_INTEGER ),
    DEFINE_FIELD( m_flExpires, FIELD_TIME ),
    DEFINE_FIELD( m_flDrawAt, FIELD_TIME ),
    DEFINE_FIELD( m_bHaveLast, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_vecLast, FIELD_POSITION_VECTOR ),
    DEFINE_THINKFUNC( GateThink ),
END_DATADESC()

void CAbaddonPhaseGate::Spawn()
{
    BaseClass::Spawn();
    Precache();
    SetSolid( SOLID_NONE );
    m_flExpires = gpGlobals->curtime + 75;
    SetThink( &CAbaddonPhaseGate::GateThink );
    SetNextThink( gpGlobals->curtime + TICK_INTERVAL );
}

void CAbaddonPhaseGate::Place( int polarity )
{
    const char *map = STRING( gpGlobals->mapname );
    if ( Q_stricmp(map, "d6_rogue_reactor") && Q_stricmp(map, "d6_native_flightlab") ) return;
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !pilot || !pilot->IsAbaddonFlightEnabled() || !pilot->CanAbaddonFly() ) return;
    trace_t hit;
    const Vector eye = pilot->EyePosition();
    UTIL_TraceLine( eye, eye + pilot->EyeDirection3D() * 2400, MASK_SOLID, pilot, COLLISION_GROUP_NONE, &hit );
    if ( !hit.DidHitWorld() || hit.startsolid || (hit.surface.flags & SURF_SKY) ) return;
    const Vector normal = hit.plane.normal, center = hit.endpos + normal * 1.5f;
    QAngle angle; VectorAngles( normal, angle );
    const Basis plane( angle );
    for ( int i = 0; i < 8; ++i )
    {
        const float t = (M_PI_F / 4) * i;
        Vector edge = center + plane.r*(48*cosf(t)) + plane.u*(58*sinf(t));
        trace_t sample;
        UTIL_TraceLine( edge + normal*4, edge - normal*5, MASK_SOLID, pilot, COLLISION_GROUP_NONE, &sample );
        if ( sample.startsolid || !sample.DidHitWorld() || (sample.surface.flags & SURF_SKY) ||
            DotProduct( sample.plane.normal, normal ) < .97f ) return;
    }
    CAbaddonPhaseGate *same = NULL, *other = NULL;
    CBaseEntity *ent = NULL;
    while ( (ent = gEntList.FindEntityByClassname( ent, "abaddon_phase_gate" )) != NULL )
    {
        CAbaddonPhaseGate *gate = static_cast<CAbaddonPhaseGate *>(ent);
        if ( gate->GetOwnerEntity() != pilot || gate->IsMarkedForDeletion() ) continue;
        if ( gate->m_iPolarity == polarity ) same = gate; else other = gate;
    }
    if ( other && other->GetAbsOrigin().DistToSqr(center) < 96*96 ) return;
    CAbaddonPhaseGate *gate = static_cast<CAbaddonPhaseGate *>(
        CBaseEntity::Create( "abaddon_phase_gate", center, angle, pilot ) );
    if ( !gate ) return;
    if ( !pilot->TrySpendAbaddonEnergy(18) ) { UTIL_Remove(gate); return; }
    gate->m_iPolarity = polarity;
    gate->m_hExit = other;
    if ( other ) { other->m_hExit = gate; other->m_bHaveLast = false; }
    if ( same ) UTIL_Remove( same );
}

void CAbaddonPhaseGate::Outline()
{
    const Basis basis(GetAbsAngles());
    const Vector center = GetAbsOrigin();
    CBroadcastRecipientFilter recipients;
    const int beam = modelinfo->GetModelIndex( "sprites/laserbeam.vmt" );
    Vector a = center + basis.r*48;
    for ( int i = 1; i <= 16; ++i )
    {
        const float t = i * (2*M_PI_F / 16);
        const Vector b = center + basis.r*(48*cosf(t)) + basis.u*(58*sinf(t));
        te->BeamPoints( recipients, 0, &a, &b, beam, 0, 0, 0, .55f, 3, 3, 0, 0,
            m_iPolarity ? 255 : 62, m_iPolarity ? 155 : 212, m_iPolarity ? 68 : 249, m_hExit ? 240 : 125, 0 );
        a = b;
    }
}

void CAbaddonPhaseGate::Cross( CHL2_Player *pilot, const Vector &now, const Vector &old )
{
    const Basis in(GetAbsAngles()), out(m_hExit->GetAbsAngles());
    const Vector half = pilot->CollisionProp()->OBBSize() * .5f;
    const float skin = in.Reach(half) + 3;
    const float a = DotProduct(old - GetAbsOrigin(), in.n) - skin;
    const float b = DotProduct(now - GetAbsOrigin(), in.n) - skin;
    if ( a <= 0 || b > 0 ) return;
    const Vector local = old + (now-old)*(a/(a-b)) - GetAbsOrigin();
    const float u = DotProduct(local,in.r), v = DotProduct(local,in.u);
    if ( !in.Fits(u,v,half) || !out.Fits(-u,v,half) ) return;
    const Vector exit = m_hExit->GetAbsOrigin() + out.n*(out.Reach(half)+8) - out.r*u + out.u*v;
    trace_t blocked;
    UTIL_TraceHull( exit, exit, -half, half, MASK_PLAYERSOLID, pilot, COLLISION_GROUP_PLAYER_MOVEMENT, &blocked );
    if ( blocked.startsolid || blocked.allsolid || blocked.DidHit() ) return;
    Vector forward, up;
    AngleVectors( pilot->EyeAngles(), &forward, NULL, &up );
    QAngle view; VectorAngles( in.Across(out,forward), in.Across(out,up), view );
    const Vector origin = exit - (now - pilot->GetAbsOrigin());
    const Vector velocity = in.Across(out, pilot->GetAbsVelocity());
    pilot->Teleport( &origin, NULL, &velocity );
    pilot->SnapEyeAngles( view );
    m_hExit->m_bHaveLast = false;
}

void CAbaddonPhaseGate::GateThink()
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( GetOwnerEntity() );
    const float now = gpGlobals->curtime;
    if ( !pilot || !pilot->IsAlive() || now >= m_flExpires ) { UTIL_Remove(this); return; }
    if ( now >= m_flDrawAt ) { Outline(); m_flDrawAt = now + .5f; }
    if ( m_hExit && pilot->IsAbaddonFlightEnabled() && pilot->CanAbaddonFly() )
    {
        if ( m_bHaveLast ) Cross( pilot, pilot->WorldSpaceCenter(), m_vecLast );
        m_vecLast = pilot->WorldSpaceCenter();
        m_bHaveLast = true;
    }
    else m_bHaveLast = false;
    SetNextThink( now + TICK_INTERVAL );
}
CON_COMMAND( abaddon_gate_a, "Place the blue arena phase gate" ) { CAbaddonPhaseGate::Place(0); }
CON_COMMAND( abaddon_gate_b, "Place the amber arena phase gate" ) { CAbaddonPhaseGate::Place(1); }
#endif
