#ifndef ABADDON_ENEMY_SERVER_H
#define ABADDON_ENEMY_SERVER_H

// Included by the HL2 server player translation unit, after cbase.
#include "ai_basenpc.h"
#include "beam_shared.h"
#include "itempents.h"
#include "recipientfilter.h"
#include "abaddon_projectile_server.h"
#include "abaddon_enemy_frame.h"
#include "effect_dispatch_data.h"
#include "entitylist.h"
#include "te_effect_dispatch.h"

namespace abaddon_enemy
{
enum Role { INTERCEPTOR, ENFORCER, ARC };
enum Phase { SEARCH, WINDUP, VOLLEY, RECOVER };
enum Payload { BOLT, ROCKET, PLASMA };
enum EnforcerMode { CANNONS, MISSILES, RAM, QUAKE };
static const float ramSpeed = 1335.f;
static const float ramRadius = 88.f;
static const float quakeRadius = 430.f;

static const char *const npcClass[] = { "npc_abaddon_interceptor", "npc_abaddon_enforcer", "npc_abaddon_arc_elite" };
static const char *const model[] = { "models/drmd/interceptor.mdl", "models/drmd/combine_elite.mdl", "models/drmd/combine_arc_elite.mdl" };
static const char *const ribbon = "sprites/bluelaser1.vmt";
static ConVar trace( "abaddon_enemy_trace", "0", FCVAR_NONE, "Log native Abaddon enemy windups and shots." );

struct Lane
{
	float horizontal, vertical;
	int port, payload;
	float speed, damage;
};

struct Airframe
{
	float modelScale, radius, height, standoff, speed, sideSpeed, liftSpeed;
	int hull, shield, armor;
};

static const Airframe aircraft[] =
{
	{ 1.15f, 27, 16, 510, 515, 275, 160, 95, 0, 0 },
	{ 2.25f, 63, 54, 700, 280, 155, 110, 820, 120, 99 },
	{ 2.45f, 76, 57, 740, 330, 125, 195, 1010, 184, 148 },
};

static void TraceHull( CBaseEntity *skip, CBaseEntity *owner, const Vector &start,
	const Vector &end, const Vector &extent, unsigned int mask, int group, trace_t &hit )
{
	CTraceFilterSkipTwoEntities filter( skip, owner, group );
	UTIL_TraceHull( start, end, -extent, extent, mask, &filter, &hit );
}

static bool Clear( CBaseEntity *npc, const Vector &start, const Vector &end, CBaseEntity *target = NULL )
{
	trace_t hit;
	TraceHull( npc, NULL, start, end, vec3_origin, MASK_SHOT, COLLISION_GROUP_NONE, hit );
	return !hit.startsolid && ( !hit.DidHit() || hit.m_pEnt == target );
}

static Vector Limit( const Vector &value, float limit )
{
	float length = value.Length();
	return length > limit ? value * ( limit / length ) : value;
}

static abaddon::Vec3 Components( const Vector &v )
{
	return abaddon::Vec3( v.x, v.y, v.z );
}

static Vector SourceVector( const abaddon::Vec3 &v )
{
	return Vector( v.x, v.y, v.z );
}

static QAngle ModelAngles( const QAngle &aim )
{
	matrix3x4_t flight, correction, modelToWorld;
	AngleMatrix( aim, flight );
	AngleMatrix( QAngle( 0, -90, 0 ), correction );
	ConcatTransforms( flight, correction, modelToWorld );
	QAngle modelAngles;
	MatrixAngles( modelToWorld, modelAngles );
	return modelAngles;
}
}

class CAbaddonEnemy : public CAI_BaseNPC
{
	DECLARE_CLASS( CAbaddonEnemy, CAI_BaseNPC );
	DECLARE_DATADESC();
public:
	void Precache();
	void Spawn();
	void PostNPCInit();
	int OnTakeDamage_Alive( const CTakeDamageInfo &info );
	void Event_Killed( const CTakeDamageInfo &info );
	Class_T Classify() { return CLASS_MANHACK; }
	Disposition_t IRelationType( CBaseEntity *target )
	{
		return target && target->IsPlayer() ? D_HT : BaseClass::IRelationType( target );
	}
	bool CreateVPhysics() { return false; }
	bool CanBecomeRagdoll() { return false; }
	int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }
private:
	void Tactics();
	void PulseRegulators( float now );
	CBasePlayer *Observe();
	void Move( const Vector &want, const Vector &facing, float dt );
	void EvaluateEvasion( float now );
	abaddon::FlightBasis AimFrame( const Vector &direction, float turnLimit ) const;
	bool SquadAllows( CBasePlayer *target, float now );
	void Commit( CBasePlayer *target, const Vector &aim, float now );
	void BeginEnforcerMove( CBasePlayer *target, float now );
	void StepEnforcerMove( CBasePlayer *target, float now, float dt );
	void FireWave( int wave );
	int BuildWave( int wave, abaddon_enemy::Lane *lanes ) const;
	bool FireLane( const abaddon_enemy::Lane &lane );
	Vector AimPoint( const abaddon_enemy::Lane &lane ) const;
	Vector Muzzle( int port, bool upper ) const;
	void Warn();
	string_t m_group;
	EHANDLE m_target;
	EHANDLE m_regulators[2];
	int m_locked;
	float m_shield, m_armor, m_nextPulse;
	Vector m_velocity, m_seen, m_aim, m_right, m_up, m_forward, m_referenceUp, m_escape;
	QAngle m_pose;
	float m_lastStep, m_lastSeen, m_nextObserve, m_readyAt, m_fireAt, m_nextWave;
	float m_range, m_interval, m_recovery, m_evadeUntil, m_nextEvade, m_bank;
	float m_nextSpecial;
	int m_specialCount;
	int m_role, m_phase, m_mode, m_cycle, m_wave, m_waveCount, m_side;
	bool m_overheat, m_wantsAttack;
};

LINK_ENTITY_TO_CLASS( npc_abaddon_interceptor, CAbaddonEnemy );
LINK_ENTITY_TO_CLASS( npc_abaddon_enforcer, CAbaddonEnemy );
LINK_ENTITY_TO_CLASS( npc_abaddon_arc_elite, CAbaddonEnemy );
BEGIN_DATADESC( CAbaddonEnemy )
	DEFINE_KEYFIELD( m_group, FIELD_STRING, "abaddonsquad" ),
	DEFINE_FIELD( m_target, FIELD_EHANDLE ),
	DEFINE_ARRAY( m_regulators, FIELD_EHANDLE, 2 ),
	DEFINE_FIELD( m_locked, FIELD_INTEGER ),
	DEFINE_FIELD( m_shield, FIELD_FLOAT ),
	DEFINE_FIELD( m_armor, FIELD_FLOAT ),
	DEFINE_FIELD( m_nextPulse, FIELD_TIME ),
	DEFINE_FIELD( m_velocity, FIELD_VECTOR ),
	DEFINE_FIELD( m_seen, FIELD_POSITION_VECTOR ),
	DEFINE_FIELD( m_aim, FIELD_POSITION_VECTOR ),
	DEFINE_FIELD( m_right, FIELD_VECTOR ),
	DEFINE_FIELD( m_up, FIELD_VECTOR ),
	DEFINE_FIELD( m_forward, FIELD_VECTOR ),
	DEFINE_FIELD( m_referenceUp, FIELD_VECTOR ),
	DEFINE_FIELD( m_escape, FIELD_VECTOR ),
	DEFINE_FIELD( m_pose, FIELD_VECTOR ),
	DEFINE_FIELD( m_lastStep, FIELD_TIME ),
	DEFINE_FIELD( m_lastSeen, FIELD_TIME ),
	DEFINE_FIELD( m_nextObserve, FIELD_TIME ),
	DEFINE_FIELD( m_readyAt, FIELD_TIME ),
	DEFINE_FIELD( m_fireAt, FIELD_TIME ),
	DEFINE_FIELD( m_nextWave, FIELD_TIME ),
	DEFINE_FIELD( m_range, FIELD_FLOAT ),
	DEFINE_FIELD( m_interval, FIELD_FLOAT ),
	DEFINE_FIELD( m_recovery, FIELD_FLOAT ),
	DEFINE_FIELD( m_evadeUntil, FIELD_TIME ),
	DEFINE_FIELD( m_nextEvade, FIELD_TIME ),
	DEFINE_FIELD( m_bank, FIELD_FLOAT ),
	DEFINE_FIELD( m_nextSpecial, FIELD_TIME ),
	DEFINE_FIELD( m_specialCount, FIELD_INTEGER ),
	DEFINE_FIELD( m_role, FIELD_INTEGER ),
	DEFINE_FIELD( m_phase, FIELD_INTEGER ),
	DEFINE_FIELD( m_mode, FIELD_INTEGER ),
	DEFINE_FIELD( m_cycle, FIELD_INTEGER ),
	DEFINE_FIELD( m_wave, FIELD_INTEGER ),
	DEFINE_FIELD( m_waveCount, FIELD_INTEGER ),
	DEFINE_FIELD( m_side, FIELD_INTEGER ),
	DEFINE_FIELD( m_overheat, FIELD_BOOLEAN ),
	DEFINE_FIELD( m_wantsAttack, FIELD_BOOLEAN ),
	DEFINE_THINKFUNC( Tactics ),
END_DATADESC()

static void AbaddonPrecacheEnemies()
{
	using namespace abaddon_enemy;
	for ( int i = 0; i < 3; ++i )
		CBaseEntity::PrecacheModel( model[i] );
	CBaseEntity::PrecacheModel( ribbon );
	CBaseEntity::PrecacheModel( "models/drmd/mount_joint.mdl" );
	CBaseEntity::PrecacheModel( "models/drmd/mine_hatch.mdl" );
	CBaseEntity::PrecacheScriptSound( "NPC_CScanner.Alert" );
	CBaseEntity::PrecacheScriptSound( "Weapon_AR2.Single" );
}

void CAbaddonEnemy::Precache()
{
	BaseClass::Precache();
	AbaddonPrecacheEnemies();
}

void CAbaddonEnemy::Spawn()
{
	using namespace abaddon_enemy;
	m_role = FClassnameIs( this, npcClass[ENFORCER] ) ? ENFORCER :
		FClassnameIs( this, npcClass[ARC] ) ? ARC : INTERCEPTOR;
	Precache();
	const Airframe &body = aircraft[m_role];
	SetModel( model[m_role] );
	m_pose = GetAbsAngles();
	SetAbsAngles( ModelAngles( m_pose ) );
	SetModelScale( body.modelScale );
	SetHullType( HULL_MEDIUM );
	SetHullSizeNormal();
	SetSolid( SOLID_BBOX );
	SetMoveType( MOVETYPE_NONE );
	SetCollisionGroup( COLLISION_GROUP_NPC );
	CapabilitiesAdd( bits_CAP_MOVE_FLY );
	AddFlag( FL_FLY );
	SetBloodColor( DONT_BLEED );
	m_iHealth = body.hull;
	m_iMaxHealth = body.hull;
	m_shield = body.shield;
	m_armor = body.armor;
	m_locked = 0;
	m_takedamage = DAMAGE_YES;
	NPCInit();
	// Only the authored arena has external power. Regulators destroyed
	// before Arc arrives stay destroyed and story maps never require them.
	if ( m_role == ARC && ( !Q_stricmp( STRING( gpGlobals->mapname ), "d6_reactor_escape" ) || FStrEq( STRING( gpGlobals->mapname ), "d6_geo_reactor" ) ) )
	{
		m_regulators[0] = gEntList.FindEntityByName( NULL, "d6_regulator_1" );
		m_regulators[1] = gEntList.FindEntityByName( NULL, "d6_regulator_2" );
		m_locked = -1;
		m_takedamage = DAMAGE_NO;
		m_nextPulse = gpGlobals->curtime;
	}
	const Vector hull = Vector( body.radius, body.radius, body.height ) / body.modelScale;
	UTIL_SetSize( this, -hull, hull );
	SetMoveType( MOVETYPE_NONE );
	SetAbsVelocity( vec3_origin );
	m_velocity.Init();
	m_seen = GetAbsOrigin();
	AngleVectors( m_pose, &m_forward, NULL, &m_referenceUp );
	m_bank = 0;
	m_lastStep = gpGlobals->curtime;
	m_nextSpecial = m_lastStep + 2.8f;
	m_readyAt = m_lastStep + .55f + ( entindex() % 5 ) * .09f;
	m_phase = SEARCH;
}

void CAbaddonEnemy::PostNPCInit()
{
	SetThink( &CAbaddonEnemy::Tactics );
	SetNextThink( gpGlobals->curtime + TICK_INTERVAL );
}

void CAbaddonEnemy::PulseRegulators( float now )
{
	m_nextPulse = now + .2f;
	int active = 0;
	CBroadcastRecipientFilter recipients;
	const int beam = modelinfo->GetModelIndex( abaddon_enemy::ribbon );
	for ( int i = 0; i < ARRAYSIZE( m_regulators ); ++i )
	{
		CBaseEntity *node = m_regulators[i].Get();
		if ( !node || node->IsMarkedForDeletion() || node->GetHealth() <= 0 ) continue;
		++active;
		const Vector a = WorldSpaceCenter(), b = node->WorldSpaceCenter();
		te->BeamPoints( recipients, 0, &a, &b, beam, 0, 0, 0, .23f, 4, 6, 0, 1, 60, 220, 255, 190, 0 );
	}
	if ( active != m_locked && ( active || m_locked > 0 ) )
		UTIL_CenterPrintAll( active == 2 ? "#Ab_ArcLocked" : active ? "#Ab_ArcOne" : "#Ab_ArcOpen" );
	m_locked = active;
	m_takedamage = active ? DAMAGE_NO : DAMAGE_YES;
}

int CAbaddonEnemy::OnTakeDamage_Alive( const CTakeDamageInfo &info )
{
	if ( m_locked ) return 0;
	if ( ( m_shield <= 0 && m_armor <= 0 ) || info.GetDamage() <= 0 )
		return BaseClass::OnTakeDamage_Alive( info );

	// Match d6_shield.lua. A hit can break both layers and still reach the hull.
	const float shield = MIN( info.GetDamage(), m_shield );
	m_shield -= shield;
	const float armor = MIN( info.GetDamage() - shield, m_armor );
	m_armor -= armor;
	if ( shield > 0 && m_shield <= 0 )
	{
		CEffectData flash;
		flash.m_vOrigin = WorldSpaceCenter();
		flash.m_vNormal = -m_forward;
		flash.m_flRadius = 16;
		DispatchEffect( "cball_bounce", flash );
	}
	const float damage = info.GetDamage() - shield - armor;
	if ( damage <= 0 ) return 0;
	CTakeDamageInfo remaining( info );
	remaining.SetDamage( damage );
	return BaseClass::OnTakeDamage_Alive( remaining );
}

static void AbaddonWorldKilled( CBaseEntity *actor );

void CAbaddonEnemy::Event_Killed( const CTakeDamageInfo &info )
{
	AbaddonWorldKilled( this );
	SetThink( NULL );
	CEffectData burst;
	burst.m_vOrigin = WorldSpaceCenter();
	burst.m_vStart = m_velocity;
	burst.m_fFlags = m_role != abaddon_enemy::INTERCEPTOR;
	DispatchEffect( "AbaddonBreakup", burst );
	EmitSound( AbaddonPlasmaImpactSound );
	BaseClass::Event_Killed( info );
	UTIL_Remove( this );
}

CBasePlayer *CAbaddonEnemy::Observe()
{
	using namespace abaddon_enemy;
	CBasePlayer *player = UTIL_PlayerByIndex( 1 );
	if ( !AbaddonPilotInControl( dynamic_cast<CHL2_Player *>( player ) ) ||
		( player->WorldSpaceCenter() - WorldSpaceCenter() ).LengthSqr() > Square( 1900.0f ) ||
		!Clear( this, WorldSpaceCenter(), player->WorldSpaceCenter(), player ) )
		return NULL;
	m_seen = player->WorldSpaceCenter();
	m_lastSeen = gpGlobals->curtime;
	return player;
}

bool CAbaddonEnemy::SquadAllows( CBasePlayer *target, float now )
{
	using namespace abaddon_enemy;
	if ( m_group == NULL_STRING )
		return true;
	for ( int role = 0; role < 3; ++role )
	{
		CBaseEntity *entity = NULL;
		while ( ( entity = gEntList.FindEntityByClassname( entity, npcClass[role] ) ) != NULL )
		{
			CAbaddonEnemy *peer = static_cast<CAbaddonEnemy *>( entity );
			if ( peer == this || !peer->IsAlive() || peer->m_group != m_group || peer->m_target.Get() != target )
				continue;
			if ( peer->m_phase == WINDUP || peer->m_phase == VOLLEY )
				return false;
			if ( peer->m_wantsAttack && now >= peer->m_readyAt &&
				( peer->m_readyAt < m_readyAt || ( peer->m_readyAt == m_readyAt && peer->entindex() < entindex() ) ) )
				return false;
		}
	}
	return true;
}

void CAbaddonEnemy::EvaluateEvasion( float now )
{
	using namespace abaddon_enemy;
	if ( m_role == ENFORCER || now < m_nextEvade )
		return;
	m_nextEvade = now + .11f;
	const Vector origin = GetAbsOrigin();
	const Airframe &body = aircraft[m_role];
	CBaseEntity *entity = NULL;
	Vector incoming = vec3_origin;
	float earliest = .34f;
	while ( ( entity = gEntList.FindEntityByClassname( entity, AbaddonBoltClass ) ) != NULL )
	{
		const CAbaddonFlightBolt *bolt = static_cast<CAbaddonFlightBolt *>( entity );
		CBaseEntity *owner = bolt->GetOwnerEntity();
		if ( !owner || !owner->IsPlayer() )
			continue;
		const Vector offset = bolt->GetAbsOrigin() - origin;
		const Vector velocity = bolt->FlightVelocity() - m_velocity;
		const float speedSquared = velocity.LengthSqr();
		if ( speedSquared < Square( 240.f ) || offset.LengthSqr() > Square( 1740.f ) )
			continue;
		const float eta = -DotProduct( offset, velocity ) / speedSquared;
		const Vector miss = offset + velocity * eta;
		if ( eta < .09f || eta >= earliest || fabsf( miss.z ) > body.height + 8 ||
			fabsf( miss.x ) > body.radius + 8 || fabsf( miss.y ) > body.radius + 8 ||
			!Clear( this, bolt->GetAbsOrigin(), origin ) )
			continue;
		incoming = velocity;
		earliest = eta;
	}
	if ( VectorNormalize( incoming ) <= 0 )
		return;

	const abaddon::FlightBasis evasiveAxes = AimFrame( incoming, M_PI );
	const Vector right = SourceVector( evasiveAxes.right ), up = SourceVector( evasiveAxes.up );
	const float side = entindex() % 2 ? 1.f : -1.f;
	const Vector bounds( body.radius, body.radius, body.height );
	const float speed = body.speed * 1.65f;
	const Vector choices[] = { right * side, -right * side, up, -up };
	float best = .35f;
	Vector direction = vec3_origin;
	for ( int i = 0; i < ARRAYSIZE( choices ); ++i )
	{
		trace_t path;
		TraceHull( this, NULL, origin, origin + choices[i] * speed * .31f, bounds,
			MASK_NPCSOLID, COLLISION_GROUP_NPC, path );
		if ( !path.startsolid && path.fraction > best )
		{
			best = path.fraction;
			direction = choices[i];
		}
	}
	if ( direction.IsZero() )
		return;
	m_escape = direction * ( speed * best );
	m_evadeUntil = now + .31f;
	m_nextEvade = now + 1.15f;
	if ( trace.GetBool() )
		Msg( "ABADDON_ENEMY evade actor=%d eta=%.3f time=%.3f\n", entindex(), earliest, now );
}

abaddon::FlightBasis CAbaddonEnemy::AimFrame( const Vector &direction, float turnLimit ) const
{
	using namespace abaddon_enemy;
	return abaddon_enemy_frame::Transport(
		abaddon_enemy_frame::Compose( Components( m_forward ), Components( m_referenceUp ) ),
		Components( direction ), turnLimit );
}

void CAbaddonEnemy::Move( const Vector &want, const Vector &facing, float dt )
{
	using namespace abaddon_enemy;
	// An ordinary steering response would still be accelerating at impact.
	const float response = gpGlobals->curtime < m_evadeUntil ? 19.f : 4.f;
	m_velocity += ( want - m_velocity ) * clamp( dt * response, 0.0f, 1.0f );
	const Vector start = GetAbsOrigin();
	const Airframe &body = aircraft[m_role];
	const Vector bounds( body.radius, body.radius, body.height );
	trace_t wall;
	TraceHull( this, NULL, start, start + m_velocity * dt, bounds, MASK_NPCSOLID, COLLISION_GROUP_NPC, wall );
	if ( !wall.startsolid )
		UTIL_SetOrigin( this, wall.endpos );
	if ( wall.DidHit() )
	{
		const float into = DotProduct( m_velocity, wall.plane.normal );
		m_velocity = wall.startsolid ? vec3_origin : m_velocity - wall.plane.normal * MIN( 0.0f, into );
	}
	if ( facing.LengthSqr() > .001f )
	{
		const abaddon::FlightBasis frame = AimFrame( facing, dt * ( m_role == INTERCEPTOR ? 4.1f : 2.85f ) );
		m_forward = SourceVector( frame.forward );
		m_referenceUp = SourceVector( frame.up );
		const float desiredBank = clamp( DotProduct( m_velocity, SourceVector( frame.right ) ) * -.075f, -32.f, 32.f );
		m_bank += ( desiredBank - m_bank ) * clamp( dt * 5.f, 0.f, 1.f );
		const abaddon::FlightBasis bodyFrame = abaddon_enemy_frame::Bank( frame, DEG2RAD( m_bank ) );
		VectorAngles( m_forward, SourceVector( bodyFrame.up ), m_pose );
		SetAbsAngles( ModelAngles( m_pose ) );
	}
	SetSimulationTime( gpGlobals->curtime );
}

Vector CAbaddonEnemy::Muzzle( int port, bool upper ) const
{
	using namespace abaddon_enemy;
	Vector forward, right, up;
	AngleVectors( m_pose, &forward, &right, &up );
	const float side = port ? 1.0f : -1.0f;
	Vector local;
	if ( m_role == INTERCEPTOR )
		local.Init( 16.4f, side * 12.3f, -3.1f );
	else if ( m_role == ENFORCER )
		local.Init( upper ? 14.8f : 29.2f, side * ( upper ? 14.45f : 24.2f ), upper ? 22.15f : .4f );
	else
		local.Init( 36.2f, side * 26.4f, 1.35f );
	return GetAbsOrigin() + (forward * local.x + right * local.y + up * local.z) * aircraft[m_role].modelScale;
}

Vector CAbaddonEnemy::AimPoint( const abaddon_enemy::Lane &lane ) const
{
	return m_aim + ( m_right * lane.horizontal + m_up * lane.vertical ) * m_range;
}

void CAbaddonEnemy::Warn()
{
	using namespace abaddon_enemy;
	for ( int wave = 0; wave < m_waveCount; ++wave )
	{
		Lane lanes[11];
		const int count = BuildWave( wave, lanes );
		for ( int slot = 0; slot < count; ++slot )
		{
			if ( gEntList.NumberOfEdicts() >= MAX_EDICTS - 70 )
				break;
			const Lane &lane = lanes[slot];
			const Vector source = Muzzle( lane.port, lane.payload == ROCKET );
			const Vector point = AimPoint( lane );
			const float hull = lane.payload == BOLT ? 2.f : 4.f;
			trace_t muzzle, beam;
			AbaddonTraceBolt( WorldSpaceCenter(), source, hull, this, this, &muzzle );
			if ( muzzle.DidHit() )
				continue;
			TraceHull( this, NULL, source, point, vec3_origin, MASK_SHOT, COLLISION_GROUP_NONE, beam );
			if ( beam.startsolid || ( beam.endpos - source ).LengthSqr() < Square( 40.f ) )
				continue;
			CBeam *warning = CBeam::BeamCreate( ribbon, m_role == INTERCEPTOR ? 1.f : 1.65f );
			if ( !warning )
				continue;
			// A dim lane ends on the same target plane used by the real muzzle.
			warning->PointsInit( source, beam.endpos );
			warning->SetColor( m_role == ARC ? 90 : 241, m_role == ARC ? 203 : 113 + wave * 14, m_role == ARC ? 255 : 58 );
			warning->SetBrightness( wave == 0 ? 125 : 68 );
			warning->LiveForTime( m_fireAt + wave * m_interval - gpGlobals->curtime );
		}
	}
	EmitSound( "NPC_CScanner.Alert" );
}

// Keep the same squad turn as a volley. Only the initial probe sees the
// target position. Both the warning and the moving hull use the saved end.
void CAbaddonEnemy::BeginEnforcerMove( CBasePlayer *target, float now )
{
	using namespace abaddon_enemy;
	const Vector start = GetAbsOrigin();
	m_side = m_specialCount % 4 == 2 ? -1 : 1;
	m_mode = QUAKE;
	m_aim = start;
	if ( m_specialCount % 2 == 0 )
	{
		Vector direction = target->WorldSpaceCenter() - start;
		const float distance = VectorNormalize( direction );
		const Vector goal = start + direction * clamp( distance - 270.f, 180.f, 580.f )
			+ m_up * 125.f + m_right * ( 138.f * m_side );
		const Airframe &body = aircraft[ENFORCER];
		trace_t path;
		TraceHull( this, NULL, start, goal, Vector( body.radius, body.radius, body.height ),
			MASK_NPCSOLID_BRUSHONLY, COLLISION_GROUP_NPC, path );
		if ( !path.startsolid && path.fraction >= .32f )
		{
			const Vector stop = path.DidHit() ? path.endpos + path.plane.normal * 13.f : goal;
			m_aim = start + Limit( stop - start, ramSpeed * .39f );
			m_mode = RAM;
		}
	}
	++m_specialCount;
	m_nextSpecial = now + 4.8f;
	m_velocity.Init();
	m_phase = WINDUP;
	m_wantsAttack = false;
	m_recovery = m_mode == RAM ? 1.55f : 1.60f;
	const float windup = m_mode == RAM ? .52f : .86f;
	m_fireAt = now + windup;
	CBroadcastRecipientFilter recipients;
	const int beam = modelinfo->GetModelIndex( ribbon );
	if ( m_mode == RAM )
	{
		for ( int i = -1; i <= 1; ++i )
		{
			const Vector offset = m_right * ( i * ramRadius );
			const Vector a = start + offset, b = m_aim + offset;
			te->BeamPoints( recipients, 0, &a, &b, beam, 0, 0, 0, windup, 4, 4, 0, 0, 255, 104, 49, 215, 0 );
		}
	}
	else
	{
		// BeamRingPoint uses diameter. Three slices show the vertical falloff.
		for ( int level = -1; level <= 1; ++level )
		{
			const float height = level * quakeRadius * .65f;
			const float diameter = 2.f * sqrtf( quakeRadius * quakeRadius - height * height );
			te->BeamRingPoint( recipients, 0, start + Vector( 0, 0, height ), diameter - 1, diameter,
				beam, 0, 0, 0, windup, 4, 0, 0, 255, 126, 48, 214, 0 );
		}
	}
	EmitSound( "NPC_CScanner.Alert" );
}

void CAbaddonEnemy::StepEnforcerMove( CBasePlayer *target, float now, float dt )
{
	using namespace abaddon_enemy;
	if ( now < m_fireAt ) return;
	if ( AbaddonPilotInControl( dynamic_cast<CHL2_Player *>(target) ) )
	{
		const Vector point = target->WorldSpaceCenter();
		if ( m_mode == RAM )
		{
			if ( m_phase == WINDUP ) EmitSound( "Weapon_AR2.Single" );
			m_phase = VOLLEY;
			const Vector start = GetAbsOrigin();
			Vector direction = m_aim - start;
			const float remaining = VectorNormalize( direction );
			const float step = MIN( remaining, ramSpeed * dt );
			const Airframe &body = aircraft[ENFORCER];
			trace_t path;
			TraceHull( this, NULL, start, start + direction * step, Vector( body.radius, body.radius, body.height ),
				MASK_NPCSOLID, COLLISION_GROUP_NPC, path );
			if ( !path.startsolid )
			{
				UTIL_SetOrigin( this, path.endpos );
				SetSimulationTime( now );
				if ( ( path.m_pEnt == target || CalcDistanceToLineSegment( point, start, path.endpos ) <= ramRadius )
					&& Clear( this, start, point, target ) )
				{
					CTakeDamageInfo hit( this, this, 39, DMG_CRUSH );
					hit.SetDamageForce( direction * ramSpeed * 4 );
					hit.SetDamagePosition( point );
					target->TakeDamage( hit );
				}
				else if ( !path.DidHit() && step < remaining ) return;
			}
		}
		else
		{
			EmitSound( AbaddonPlasmaImpactSound );
			UTIL_ScreenShake( m_aim, 7, 120, .5f, quakeRadius, SHAKE_START, true );
			Vector direction = point - m_aim;
			const float distance = VectorNormalize( direction );
			if ( distance < quakeRadius && Clear( this, m_aim, point, target ) )
			{
				const float strength = 1.f - distance / quakeRadius;
				CTakeDamageInfo hit( this, this, 9 + 46 * strength, DMG_BLAST );
				hit.SetDamageForce( direction * (6200 * strength) );
				hit.SetDamagePosition( point );
				target->TakeDamage( hit );
				if ( static_cast<CHL2_Player *>(target)->IsAbaddonFlightEnabled() )
					target->ApplyAbsVelocityImpulse( direction * (360 + 630 * strength) );
			}
		}
	}
	// A hit, an obstacle or reaching the end of the lane ends this turn.
	m_phase = RECOVER;
	m_readyAt = now + m_recovery;
}

void CAbaddonEnemy::Commit( CBasePlayer *target, const Vector &aim, float now )
{
	using namespace abaddon_enemy;
	m_target = target;
	m_aim = aim;
	Vector direction = m_aim - GetAbsOrigin();
	m_range = VectorNormalize( direction );
	const abaddon::FlightBasis attack = AimFrame( direction, M_PI );
	m_right = SourceVector( attack.right );
	m_up = SourceVector( attack.up );
	m_wave = 0;
	if ( m_role == ENFORCER && now >= m_nextSpecial )
	{
		BeginEnforcerMove( target, now );
		return;
	}
	if ( m_role == ARC && !m_overheat && m_iHealth <= GetMaxHealth() * .42f )
	{
		m_overheat = true;
		m_cycle = 0;
		UTIL_CenterPrintAll( "#Ab_ArcOverheat" );
	}
	m_cycle++;
	m_side = ( m_cycle + entindex() ) % 2 ? 1 : -1;
	m_mode = ( m_cycle - 1 ) % 2;
	const float windup = m_role == INTERCEPTOR ? .42f : m_role == ENFORCER ?
		( m_mode ? .86f : .64f ) : ( m_overheat ? .89f : .73f );
	m_waveCount = m_role == ENFORCER && m_mode == 0 ? 4 : 3;
	m_interval = m_role == INTERCEPTOR ? .12f : m_role == ENFORCER ? .17f : .26f;
	m_recovery = m_role == INTERCEPTOR ? 1.12f : 1.65f;
	m_fireAt = m_nextWave = now + windup;
	m_phase = WINDUP;
	m_wantsAttack = false;
	Warn();
	if ( trace.GetBool() )
		Msg( "ABADDON_ENEMY lock actor=%d role=%d mode=%d overheat=%d waves=%d fire=%.3f aim=%.1f,%.1f,%.1f\n",
			entindex(), m_role, m_mode, m_overheat, m_waveCount, m_fireAt, aim.x, aim.y, aim.z );
}

bool CAbaddonEnemy::FireLane( const abaddon_enemy::Lane &lane )
{
	using namespace abaddon_enemy;
	const Vector source = Muzzle( lane.port, lane.payload == ROCKET );
	const Vector point = AimPoint( lane );
	if ( !Clear( this, source, point, m_target ) )
		return false;
	Vector direction = point - source;
	VectorNormalize( direction );
	if ( DotProduct( direction, m_forward ) < .1f )
		return false;
	const AbaddonBoltKind kind = lane.payload == ROCKET ? ABADDON_BOLT_ROCKET :
		lane.payload == PLASMA ? ABADDON_BOLT_PLASMA : ABADDON_BOLT_KINETIC;
	AbaddonBoltSpec spec = { kind, lane.damage, 0, 0, kind == ABADDON_BOLT_KINETIC ? 2.f : 4.f, 2450.f, 2.4f };
	trace_t aperture;
	AbaddonTraceBolt( WorldSpaceCenter(), source, spec.hullRadius, this, this, &aperture );
	if ( aperture.DidHit() || !AbaddonLaunchBolt( this, source, direction * lane.speed, spec,
		unsigned( m_cycle * 16 + m_wave ) ) )
		return false;
	CEffectData effect;
	effect.m_vStart = source;
	effect.m_vOrigin = source;
	effect.m_vNormal = direction;
	effect.m_fFlags = lane.payload == BOLT ? 0 : abaddon::PlasmaShotFlag;
	DispatchEffect( "AbaddonMountShot", effect );
	return true;
}

int CAbaddonEnemy::BuildWave( int wave, abaddon_enemy::Lane *lanes ) const
{
	using namespace abaddon_enemy;
	int count = 0;
	if ( m_role == INTERCEPTOR )
		lanes[count++] = Lane{ ( wave - 1 ) * .05f * m_side, -.035f * wave, wave % 2, BOLT, 1450, 8 };
	else if ( m_role == ENFORCER )
	{
		const bool rockets = m_mode == 1;
		for ( int port = 0; port < 2; ++port )
		{
			lanes[count++] = Lane{ ( port ? .055f : -.055f ) - m_side * .032f,
				( wave - 1 ) * .09f, port, rockets ? ROCKET : BOLT, rockets ? 910.f : 1300.f, rockets ? 20.f : 11.f };
		}
	}
	else if ( m_overheat && m_mode == 0 )
	{
		const float radius = .22f + wave * .043f;
		for ( int i = 0; i < 10; ++i )
		{
			const float angle = i * 2.0f * M_PI / 10.0f;
			const float horizontal = cosf( angle ) * radius;
			if ( horizontal * m_side > radius * .59f )
				continue;
			lanes[count++] = Lane{ horizontal, sinf( angle ) * radius, wave % 2, PLASMA, 810.f + wave * 60, 10 };
		}
		if ( wave == 0 )
			lanes[count++] = Lane{ 0, 0, 0, PLASMA, 810, 12 };
	}
	else
	{
		const float height = wave * -.13f * m_side;
		const int width = m_overheat ? 3 : 1;
		for ( int column = -width; column <= width; ++column )
			lanes[count++] = Lane{ column * .093f, height, wave % 2, PLASMA, 930, 12 };
	}
	return count;
}

void CAbaddonEnemy::FireWave( int wave )
{
	using namespace abaddon_enemy;
	Lane lanes[11];
	const int count = BuildWave( wave, lanes );
	int launched = 0;
	for ( int i = 0; i < count; ++i )
		launched += FireLane( lanes[i] ) ? 1 : 0;
	if ( launched )
		EmitSound( "Weapon_AR2.Single" );
	if ( trace.GetBool() )
		Msg( "ABADDON_ENEMY wave actor=%d mode=%d wave=%d launched=%d time=%.3f\n",
			entindex(), m_mode, wave, launched, gpGlobals->curtime );
}

void CAbaddonEnemy::Tactics()
{
	using namespace abaddon_enemy;
	const float now = gpGlobals->curtime;
	const float dt = clamp( now - m_lastStep, 0.0f, .075f );
	m_lastStep = now;
	SetNextThink( now + TICK_INTERVAL );
	if ( !IsAlive() )
		return;
	if ( m_locked && now >= m_nextPulse )
		PulseRegulators( now );

	CBasePlayer *target = ToBasePlayer( m_target );
	const Airframe &body = aircraft[m_role];
	Vector desired = vec3_origin;
	Vector facing = m_forward;
	if ( m_phase == WINDUP || m_phase == VOLLEY )
	{
		if ( m_role == ENFORCER && m_mode >= RAM )
		{
			StepEnforcerMove( target, now, dt );
			return;
		}
		facing = m_aim - GetAbsOrigin();
		if ( m_role == INTERCEPTOR )
		{
			desired = m_right * ( m_side * body.sideSpeed ) + m_up * body.liftSpeed * .44f;
			if ( now >= m_fireAt ) desired += m_forward * body.speed * .63f;
		}
		if ( now >= m_nextWave )
		{
			if ( AbaddonPilotInControl( dynamic_cast<CHL2_Player *>( target ) ) )
				FireWave( m_wave++ );
			else
				m_wave = m_waveCount;
			if ( m_wave >= m_waveCount )
			{
				m_phase = RECOVER;
				m_readyAt = now + m_recovery;
			}
			else
			{
				m_phase = VOLLEY;
				m_nextWave = now + m_interval;
			}
		}
	}
	else if ( m_phase == RECOVER && now < m_readyAt )
	{
		desired = m_right * ( m_side * body.sideSpeed ) - m_up * ( m_side * body.liftSpeed ) - m_forward * body.speed * .34f;
		facing = desired + m_forward * body.speed * .8f;
	}
	else
	{
		m_phase = SEARCH;
		if ( now >= m_nextObserve )
		{
			m_nextObserve = now + .11f;
			target = Observe();
			m_target = target;
		}
		EvaluateEvasion( now );
		if ( target || ( m_lastSeen > 0 && now - m_lastSeen < 1.f ) )
		{
			Vector direction = m_seen - GetAbsOrigin();
			const float distance = VectorNormalize( direction );
			const abaddon::FlightBasis approach = AimFrame( direction, M_PI );
			const Vector right = SourceVector( approach.right ), up = SourceVector( approach.up );
			const float turn = now * ( m_role == INTERCEPTOR ? 1.5f : .9f ) + entindex();
			desired = direction * clamp( ( distance - body.standoff ) * 1.4f, -body.speed, body.speed )
				+ right * ( body.sideSpeed * cosf( turn ) ) + up * ( body.liftSpeed * sinf( turn ) );
			facing = direction;
			const bool special = m_role == ENFORCER && now >= m_nextSpecial;
			const bool inRange = special ? distance < 1650.f : distance > 180.f && distance < 1180.f;
			m_wantsAttack = now >= m_evadeUntil && target && inRange &&
				DotProduct( direction, m_forward ) > .55f && now >= m_readyAt;
			if ( m_wantsAttack && SquadAllows( target, now ) && Observe() == target )
			{
				const Vector lead = Limit( target->GetAbsVelocity() * .12f, 112.0f );
				Vector aim = m_seen;
				if ( Clear( this, WorldSpaceCenter(), aim + lead, target ) )
					aim += lead;
				Commit( target, special ? m_seen : aim, now );
				if ( special ) return;
			}
		}
		else
			m_wantsAttack = false;
	}
	Move( now < m_evadeUntil ? m_escape : Limit( desired, body.speed ), facing, dt );
}

#endif
