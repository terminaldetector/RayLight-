#ifndef ABADDON_PHASEGATE_H
#define ABADDON_PHASEGATE_H

#include "basehlcombatweapon.h"

// The portal frame uses the same handedness as the GMod phase gun.
// Coordinates are in world space, so a pair cannot follow a level transition.
struct AbaddonGate
{
    Vector center, normal, right, up;

    AbaddonGate( const Vector &point, const QAngle &angles ) : center( point )
    {
        AngleVectors( angles, &normal, &right, &up );
    }

    Vector RotateTo( const AbaddonGate &out, const Vector &v ) const
    {
        return out.up * DotProduct( v, up ) - out.right * DotProduct( v, right )
            - out.normal * DotProduct( v, normal );
    }

    static float Reach( const Vector &half, const Vector &axis )
    {
        return fabsf( axis.x ) * half.x + fabsf( axis.y ) * half.y + fabsf( axis.z ) * half.z;
    }

    bool Fits( const Vector &half, float u, float v ) const
    {
        for ( int i = 0; i < 8; ++i )
        {
            const Vector corner( ( i & 1 ) ? half.x : -half.x, ( i & 2 ) ? half.y : -half.y,
                ( i & 4 ) ? half.z : -half.z );
            const float x = ( u + DotProduct( corner, right ) ) / 48.0f;
            const float y = ( v + DotProduct( corner, up ) ) / 58.0f;
            if ( x*x + y*y > 1.0f )
                return false;
        }
        return true;
    }
};

static bool AbaddonGateEnabled()
{
    return AbaddonCampaignEnabled() || ( gpGlobals->maxClients == 1 &&
        ( !Q_stricmp( STRING( gpGlobals->mapname ), "d6_native_flightlab" ) ||
          !Q_strnicmp( STRING( gpGlobals->mapname ), "d6_geo", 6 ) ||
          !Q_stricmp( STRING( gpGlobals->mapname ), "d6_rogue_reactor" ) ||
          !Q_stricmp( STRING( gpGlobals->mapname ), "d6_reactor_escape" ) ) );
}

class CWeaponD6PhaseGate : public CBaseHLCombatWeapon
{
    DECLARE_CLASS( CWeaponD6PhaseGate, CBaseHLCombatWeapon );
    DECLARE_DATADESC();
public:
    DECLARE_SERVERCLASS();

    CWeaponD6PhaseGate() : m_flNextTransit( 0 ), m_iszMap( NULL_STRING )
    {
        m_vecBlue = vec3_origin;
        m_vecAmber = vec3_origin;
        m_angBlue = vec3_angle;
        m_angAmber = vec3_angle;
        ClearPair();
    }

    void Precache()
    {
        BaseClass::Precache();
        PrecacheModel( "sprites/physbeam.vmt" );
        PrecacheModel( "models/weapons/w_physics.mdl" );
        PrecacheScriptSound( "Weapon_PhysCannon.Launch" );
        PrecacheScriptSound( "Weapon_PhysCannon.Drop" );
        PrecacheScriptSound( "Player.UseDeny" );
    }

    void ClearPair() { m_nPlaced = 0; m_flExpires = 0; }

    void ItemPostFrame()
    {
        CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( GetOwner() );
        if ( !pilot || !AbaddonGateEnabled() || !AbaddonCanEquip( pilot ) )
            return;
        if ( pilot->m_afButtonPressed & IN_RELOAD )
        {
            ClearPair();
            EmitSound( "Weapon_PhysCannon.Drop" );
            return;
        }
        if ( gpGlobals->curtime < m_flNextPrimaryAttack || pilot->GetNextAttack() > gpGlobals->curtime )
            return;
        const int pressed = pilot->m_afButtonPressed & ( IN_ATTACK | IN_ATTACK2 );
        if ( !pressed )
        {
            WeaponIdle();
            return;
        }
        const bool success = Place( pilot, ( pressed & IN_ATTACK ) == 0 );
        m_flNextPrimaryAttack = gpGlobals->curtime + ( success ? 0.48f : 0.23f );
        m_flNextSecondaryAttack = m_flNextPrimaryAttack.Get();
        EmitSound( success ? "Weapon_PhysCannon.Launch" : "Player.UseDeny" );
        if ( success )
        {
            SendWeaponAnim( ACT_VM_PRIMARYATTACK );
            // Placement still traces from the eye. Only recoil and the flash
            // use the port-side emitter, after the server accepts the gate.
            if ( pilot->IsAbaddonFlightEnabled() )
            {
                Vector forward, right, up;
                pilot->EyeVectors( &forward, &right, &up );
                const abaddon::Vec3 offset = abaddon::MountOffset( abaddon::GateEmitter );
                CEffectData flash;
                flash.m_vStart = pilot->WorldSpaceCenter() + forward * (offset.x + 15.55f)
                    + right * offset.y + up * offset.z;
                flash.m_vOrigin = flash.m_vStart;
                flash.m_vNormal = forward;
                flash.m_fFlags = (abaddon::GateEmitter + 1) | abaddon::PlasmaShotFlag;
                CDisablePredictionFiltering sendToOwner;
                CSingleUserRecipientFilter owner( pilot );
                DispatchEffect( "AbaddonMountShot", flash, owner );
            }
        }
    }

    void MovePilot( CHL2_Player *pilot, const Vector &before, const Vector &incoming )
    {
        if ( !m_nPlaced )
            return;
        if ( m_iszMap != gpGlobals->mapname || gpGlobals->curtime >= m_flExpires ||
            !AbaddonGateEnabled() || !pilot->IsAlive() )
        {
            ClearPair();
            return;
        }
        if ( m_nPlaced != 3 )
            return;
        const AbaddonGate blue( m_vecBlue.Get(), m_angBlue.Get() );
        const AbaddonGate amber( m_vecAmber.Get(), m_angAmber.Get() );
        MoveProps( blue, amber );
        MoveProps( amber, blue );
        if ( gpGlobals->curtime < m_flNextTransit || !AbaddonCanEquip( pilot ) ||
            pilot->GetMoveParent() || pilot->GetUseEntity() || pilot->IsDucking() )
            return;
        if ( Cross( pilot, blue, amber, before, incoming ) || Cross( pilot, amber, blue, before, incoming ) )
        {
            m_flNextTransit = gpGlobals->curtime + 0.22f;
            EmitSound( "Weapon_PhysCannon.Drop" );
        }
    }

    bool RouteBolt( const trace_t &hit, float radius, Vector &position, Vector &velocity )
    {
        if ( m_nPlaced != 3 || !AbaddonGateEnabled() || m_iszMap != gpGlobals->mapname ||
            m_flExpires <= gpGlobals->curtime || !hit.DidHitWorld() || hit.startsolid )
            return false;
        const AbaddonGate blue( m_vecBlue.Get(), m_angBlue.Get() );
        const AbaddonGate amber( m_vecAmber.Get(), m_angAmber.Get() );
        const bool first = DotProduct( blue.normal, hit.plane.normal ) > 0.99f &&
            blue.center.DistToSqr( hit.endpos ) < 64 * 64;
        const AbaddonGate &in = first ? blue : amber;
        const AbaddonGate &out = first ? amber : blue;
        if ( DotProduct( in.normal, hit.plane.normal ) < 0.99f )
            return false;
        const Vector half( radius, radius, radius );
        const Vector relative = hit.endpos - in.center;
        const float u = DotProduct( relative, in.right );
        const float v = DotProduct( relative, in.up );
        if ( fabsf( DotProduct( relative, in.normal ) - AbaddonGate::Reach( half, in.normal ) ) > 1.0f ||
            !in.Fits( half, u, v ) || !out.Fits( half, -u, v ) )
            return false;
        const Vector target = out.center - out.right*u + out.up*v +
            out.normal * ( AbaddonGate::Reach( half, out.normal ) + 3.0f );
        trace_t freeSpace;
        UTIL_TraceHull( target, target, -half, half, MASK_SHOT_HULL, NULL, COLLISION_GROUP_PROJECTILE, &freeSpace );
        if ( freeSpace.DidHit() )
            return false;
        position = target;
        velocity = in.RotateTo( out, velocity );
        return true;
    }

private:
    // Only transport compact, free bodies. Named puzzle pieces, held props
    // and constrained assemblies remain under the map's own control.
    void MoveProps( const AbaddonGate &in, const AbaddonGate &out )
    {
        CBaseEntity *prop;
        for ( CEntitySphereQuery nearGate( in.center, 112 ); ( prop = nearGate.GetCurrentEntity() ) != NULL;
            nearGate.NextEntity() )
        {
            if ( !prop->ClassMatches( "prop_physics" ) || prop->GetMoveParent() ||
                prop->GetEntityName() != NULL_STRING || prop->GetMoveType() != MOVETYPE_VPHYSICS )
                continue;
            IPhysicsObject *body = prop->VPhysicsGetObject();
            if ( !body || !body->IsMoveable() || body->IsAsleep() || body->IsAttachedToConstraint( false ) ||
                ( body->GetGameFlags() & FVPHYSICS_PLAYER_HELD ) )
                continue;
            const Vector half = ( prop->WorldAlignMaxs() - prop->WorldAlignMins() ) * 0.5f;
            const float radius = half.Length();
            if ( radius >= 33 )
                continue;
            Vector motion;
            body->GetVelocity( &motion, NULL );
            const float speed = -DotProduct( motion, in.normal );
            if ( speed < 5 )
                continue;
            const Vector center = prop->WorldSpaceCenter();
            const float gap = DotProduct( center - in.center, in.normal ) - AbaddonGate::Reach( half, in.normal );
            if ( gap < -1 || gap > speed * TICK_INTERVAL + 1 )
                continue;
            const Vector contact = center + motion * MAX( 0.0f, gap / speed );
            const Vector relative = contact - in.center;
            const float u = DotProduct( relative, in.right );
            const float v = DotProduct( relative, in.up );
            if ( !in.Fits( half, u, v ) || !out.Fits( half, -u, v ) )
                continue;
            trace_t path;
            UTIL_TraceHull( center, contact, -half, half, MASK_SOLID, prop, COLLISION_GROUP_NONE, &path );
            if ( path.DidHit() && !path.DidHitWorld() )
                continue;
            const Vector target = out.center - out.right*u + out.up*v + out.normal*(radius + 4);
            const Vector bounds( radius, radius, radius );
            UTIL_TraceHull( target, target, -bounds, bounds, MASK_SOLID, prop, COLLISION_GROUP_NONE, &path );
            if ( path.DidHit() )
                continue;
            Vector forward, up;
            AngleVectors( prop->GetAbsAngles(), &forward, NULL, &up );
            QAngle rotation;
            VectorAngles( in.RotateTo( out, forward ), in.RotateTo( out, up ), rotation );
            const Vector origin = target - in.RotateTo( out, center - prop->GetAbsOrigin() );
            const Vector velocity = in.RotateTo( out, motion );
            prop->Teleport( &origin, &rotation, &velocity );
        }
    }

    bool Place( CHL2_Player *pilot, bool amber )
    {
        Vector aim;
        pilot->EyeVectors( &aim );
        const Vector start = pilot->EyePosition();
        trace_t hit;
        UTIL_TraceLine( start, start + aim * 2600.0f, MASK_SOLID, pilot, COLLISION_GROUP_NONE, &hit );
        if ( !hit.DidHitWorld() || hit.startsolid || ( hit.surface.flags & ( SURF_SKY | SURF_NODRAW ) ) )
            return false;
        const Vector normal = hit.plane.normal;
        Vector vertical = fabsf( normal.z ) > 0.95f ? aim : Vector( 0, 0, 1 );
        vertical -= normal * DotProduct( vertical, normal );
        if ( VectorNormalize( vertical ) < 0.001f )
            vertical = Vector( 1, 0, 0 );
        QAngle angles;
        VectorAngles( normal, vertical, angles );
        Vector center = hit.endpos;
        // A horizontal shot from eye height must admit a standing hull at floor height.
        if ( fabsf( normal.z ) < 0.01f )
        {
            trace_t floor;
            const Vector probe = center + normal * 4;
            UTIL_TraceLine( probe, probe - Vector( 0, 0, 86 ), MASK_SOLID_BRUSHONLY, pilot, COLLISION_GROUP_NONE, &floor );
            if ( floor.DidHitWorld() && floor.plane.normal.z > 0.95f )
                center.z = floor.endpos.z + 58.5f;
        }
        const AbaddonGate gate( center, angles );
        for ( int i = 0; i < 16; ++i )
        {
            const float angle = i * ( 2.0f * M_PI / 16.0f );
            const Vector rim = center + gate.right * ( 48 * cosf( angle ) ) + gate.up * ( 58 * sinf( angle ) );
            trace_t sample;
            UTIL_TraceLine( rim + normal * 4, rim - normal * 4, MASK_SOLID, pilot, COLLISION_GROUP_NONE, &sample );
            if ( !sample.DidHitWorld() || sample.startsolid || ( sample.surface.flags & ( SURF_SKY | SURF_NODRAW ) ) ||
                DotProduct( sample.plane.normal, normal ) < 0.98f || ( sample.endpos - rim ).LengthSqr() > 1 )
                return false;
        }
        if ( m_iszMap != gpGlobals->mapname || m_flExpires < gpGlobals->curtime )
            ClearPair();
        const Vector other = amber ? m_vecBlue.Get() : m_vecAmber.Get();
        if ( ( m_nPlaced & ( amber ? 1 : 2 ) ) && ( center - other ).LengthSqr() < 116 * 116 )
            return false;

        if ( pilot->IsAbaddonFlightEnabled() && !pilot->TrySpendAbaddonEnergy( 18 ) )
            return false;
        if ( amber ) { m_vecAmber = center; m_angAmber = angles; }
        else { m_vecBlue = center; m_angBlue = angles; }
        m_nPlaced = m_nPlaced.Get() | ( amber ? 2 : 1 );
        m_iszMap = gpGlobals->mapname;
        m_flExpires = gpGlobals->curtime + 75.0f;
        return true;
    }

    bool Cross( CHL2_Player *pilot, const AbaddonGate &in, const AbaddonGate &out,
        const Vector &before, const Vector &incoming )
    {
        const Vector half = ( pilot->WorldAlignMaxs() - pilot->WorldAlignMins() ) * 0.5f;
        const Vector after = pilot->WorldSpaceCenter();
        const Vector delta = after - in.center;
        const float dist = DotProduct( delta, in.normal ) - AbaddonGate::Reach( half, in.normal );
        const float approach = DotProduct( before - after, in.normal );
        if ( dist < -1 || dist > 3.0f || approach < -0.01f || ( before - after ).LengthSqr() > 128*128 )
            return false;
        // Ground contact has zero downward speed. Walking over a floor gate still enters it.
        if ( approach < 0.01f && ( in.normal.z < 0.95f || !pilot->GetGroundEntity() ) )
            return false;

        float u = DotProduct( delta, in.right );
        float v = DotProduct( delta, in.up );
        // A walking player's eye is above the hull centre. Ease the contact
        // toward the middle of the opening only after the centre has entered.
        const float x = u / 32.0f, y = v / 42.0f;
        if ( x*x + y*y > 1 )
            return false;
        for ( int step = 0; step < 4 && ( !in.Fits( half, u, v ) || !out.Fits( half, -u, v ) ); ++step )
        {
            const float scale = float( 3-step ) / ( 4-step );
            u *= scale;
            v *= scale;
        }
        if ( !in.Fits( half, u, v ) || !out.Fits( half, -u, v ) )
            return false;
        const Vector destination = out.center - out.right * u + out.up * v
            + out.normal * ( AbaddonGate::Reach( half, out.normal ) + 7 );
        const Vector origin = destination - ( after - pilot->GetAbsOrigin() );
        trace_t clear;
        UTIL_TraceHull( origin, origin, pilot->WorldAlignMins(), pilot->WorldAlignMaxs(),
            MASK_PLAYERSOLID, pilot, COLLISION_GROUP_PLAYER_MOVEMENT, &clear );
        if ( clear.DidHit() || clear.startsolid || clear.allsolid )
            return false;

        Vector forward, up;
        pilot->EyeVectors( &forward, NULL, &up );
        QAngle look;
        VectorAngles( in.RotateTo( out, forward ), in.RotateTo( out, up ), look );
        if ( !pilot->IsAbaddonFlightEnabled() )
        {
            look[PITCH] = clamp( AngleNormalize( look[PITCH] ), -89.0f, 89.0f );
            look[ROLL] = 0;
        }
        Vector motion = pilot->GetAbsVelocity();
        // Source can already have clipped this tick's incoming normal velocity at the wall.
        const float lost = DotProduct( motion - incoming, in.normal );
        if ( lost > 0 )
            motion -= in.normal * lost;
        Vector velocity = in.RotateTo( out, motion );
        const float speed = DotProduct( velocity, out.normal );
        if ( speed < 80 )
            velocity += out.normal * ( 80 - speed );
        pilot->SetGroundEntity( NULL );
        pilot->Teleport( &origin, NULL, &velocity );
        pilot->SnapEyeAngles( look );
        pilot->m_Local.m_flFallVelocity = 0;
        return true;
    }

    CNetworkVector( m_vecBlue );
    CNetworkVector( m_vecAmber );
    CNetworkQAngle( m_angBlue );
    CNetworkQAngle( m_angAmber );
    CNetworkVar( int, m_nPlaced );
    float m_flExpires;
    float m_flNextTransit;
    string_t m_iszMap;
};

IMPLEMENT_SERVERCLASS_ST( CWeaponD6PhaseGate, DT_WeaponD6PhaseGate )
    SendPropVector( SENDINFO( m_vecBlue ), -1, SPROP_COORD ),
    SendPropVector( SENDINFO( m_vecAmber ), -1, SPROP_COORD ),
    SendPropQAngles( SENDINFO( m_angBlue ), 12 ),
    SendPropQAngles( SENDINFO( m_angAmber ), 12 ),
    SendPropInt( SENDINFO( m_nPlaced ), 2, SPROP_UNSIGNED ),
END_SEND_TABLE()

LINK_ENTITY_TO_CLASS( weapon_d6_phasegate, CWeaponD6PhaseGate );
PRECACHE_WEAPON_REGISTER( weapon_d6_phasegate );

BEGIN_DATADESC( CWeaponD6PhaseGate )
    DEFINE_FIELD( m_vecBlue, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecAmber, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_angBlue, FIELD_VECTOR ),
    DEFINE_FIELD( m_angAmber, FIELD_VECTOR ),
    DEFINE_FIELD( m_nPlaced, FIELD_INTEGER ),
    DEFINE_FIELD( m_flExpires, FIELD_TIME ),
    DEFINE_FIELD( m_flNextTransit, FIELD_TIME ),
    DEFINE_FIELD( m_iszMap, FIELD_STRING ),
END_DATADESC()

// Grant only the gate. The K and J channels already belong to the flight rig.
static bool AbaddonSelectGate( CHL2_Player *pilot )
{
    CBaseCombatWeapon *gate = pilot->Weapon_OwnsThisType( "weapon_d6_phasegate" );
    if ( !gate )
    {
        pilot->GiveNamedItem( "weapon_d6_phasegate" );
        gate = pilot->Weapon_OwnsThisType( "weapon_d6_phasegate" );
    }
    return gate && ( pilot->GetActiveWeapon() == gate || pilot->Weapon_Switch( gate ) );
}

CON_COMMAND( d6_campaign_pair, "Equip the central phase gun and Abaddon cannon in flight" )
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !AbaddonGateEnabled() || !AbaddonCanEquip( pilot ) )
        return;
    if ( !AbaddonSelectGate( pilot ) )
    {
        ClientPrint( pilot, HUD_PRINTCENTER, "Cannot equip the phase gun yet." );
        return;
    }
    if ( !pilot->IsAbaddonFlightEnabled() )
        pilot->SetAbaddonFlightEnabled( true );
}

CON_COMMAND( d6_portal, "Select the Abaddon phase gun, or switch back to the flight mounts" )
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !AbaddonGateEnabled() || !AbaddonCanEquip( pilot ) )
        return;
    CBaseCombatWeapon *active = pilot->GetActiveWeapon();
    if ( !active || !active->ClassMatches( "weapon_d6_phasegate" ) )
        AbaddonSelectGate( pilot );
    else if ( pilot->IsAbaddonFlightEnabled() && !pilot->SwitchToNextBestWeapon( active ) &&
              pilot->GetActiveWeapon() == active && active->Holster() )
        pilot->ClearActiveWeapon(); // No other inventory yet. Keep ownership for P.
}

#endif
