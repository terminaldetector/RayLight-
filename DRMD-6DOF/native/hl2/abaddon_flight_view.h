#ifndef ABADDON_FLIGHT_VIEW_H
#define ABADDON_FLIGHT_VIEW_H

// Included by viewrender.cpp in the single-player HL2 client.
#include "baseclientrendertargets.h"
#include "c_basecombatweapon.h"
#include "hl2/abaddon_mounts.h"
#include "tier2/beamsegdraw.h"
#include "hl2/c_basehlplayer.h"
#include "engine/ivmodelinfo.h"
#include "igamesystem.h"
#include "materialsystem/imaterialsystemhardwareconfig.h"
#include "materialsystem/itexture.h"
#include "model_types.h"
#include "view_shared.h"

namespace abaddon
{
static ConVar abaddon_rear_view( "abaddon_rear_view", "1", FCVAR_ARCHIVE, "Render the rear camera while flying" );
static ConVar abaddon_cockpit( "abaddon_cockpit", "1", FCVAR_ARCHIVE, "Show the four equipped mounts in the flight view" );
static ConVar abaddon_cockpit_spread( "abaddon_cockpit_spread", "0.90", FCVAR_ARCHIVE,
	"Side mount offset as a fraction of half the view width", true, 0.60f, true, 1.15f );
static ConVar abaddon_cockpit_top( "abaddon_cockpit_top", "0.93", FCVAR_ARCHIVE,
	"Upper mount offset as a fraction of half the view height", true, 0.60f, true, 1.15f );
static ConVar abaddon_chase( "abaddon_chase", "1", FCVAR_ARCHIVE, "Follow the scanner in flight" );
static int s_rearFrame = -1;
static int s_chaseFrame = -1;
static Vector s_pilotEye;
static Vector s_chaseOrigin;
static const char *const scannerModel = "models/combine_scanner.mdl";
static const char *const gateGun = "models/weapons/w_physics.mdl";
static const char *const striderGun = "models/gibs/strider_weapon.mdl";

static C_BaseHLPlayer *FlightViewPilot( const CViewSetup &view )
{
	if ( view.m_eStereoEye != STEREO_EYE_MONO || view.m_bOrtho || engine->IsDrawingLoadingImage() )
		return NULL;
	C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>( C_BasePlayer::GetLocalPlayer() );
	return pilot && pilot->IsAbaddonFlightEnabled() && pilot->CanAbaddonFly() ? pilot : NULL;
}

bool IsUsingPhaseGate( const C_BaseHLPlayer *pilot )
{
	C_BaseCombatWeapon *weapon = pilot->GetActiveWeapon();
	return weapon && FStrEq( weapon->GetName(), "weapon_d6_phasegate" );
}

// SetUpViews still owns the player's unmodified eye and input angles. Only
// move the rendering origin, before Source computes visibility and matrices.
void ApplyChaseView( CViewSetup &view )
{
	s_chaseFrame = -1;
	if ( !abaddon_chase.GetBool() || C_BasePlayer::ShouldDrawLocalPlayer() )
		return;
	C_BaseHLPlayer *pilot = FlightViewPilot( view );
	if ( !pilot || modelinfo->GetModelIndex( scannerModel ) <= 0 )
		return;

	Vector forward, up;
	AngleVectors( view.angles, &forward, NULL, &up );
	const Vector pivot = pilot->WorldSpaceCenter();
	const Vector wanted = pivot - forward * 138.0f + up * 44.0f;
	// A swept box keeps the near plane away from doors and moving props. If
	// the space behind us is shorter than the hull, keep the cockpit view.
	trace_t obstruction;
	const Vector margin( 8, 8, 8 );
	UTIL_TraceHull( pivot, wanted, -margin, margin, MASK_SOLID, pilot, COLLISION_GROUP_NONE, &obstruction );
	if ( obstruction.startsolid || obstruction.allsolid || obstruction.endpos.DistToSqr( pivot ) < 58 * 58 )
		return;
	s_pilotEye = view.origin;
	view.origin = s_chaseOrigin = obstruction.endpos;
	s_chaseFrame = gpGlobals->framecount;
}

static bool ChaseActive( const CViewSetup &view )
{
	return s_chaseFrame == gpGlobals->framecount && view.origin.DistToSqr( s_chaseOrigin ) < 0.01f;
}

class CAbaddonClientRenderTargets : public CBaseClientRenderTargets
{
public:
	virtual void InitClientRenderTargets( IMaterialSystem *system, IMaterialSystemHardwareConfig *config )
	{
		CBaseClientRenderTargets::InitClientRenderTargets( system, config );
		if ( config->GetDXSupportLevel() >= 90 )
		{
			m_rearTexture.Init( system->CreateNamedRenderTargetTextureEx2( "_rt_AbaddonRearView",
				256, 144, RT_SIZE_DEFAULT, system->GetBackBufferFormat(), MATERIAL_RT_DEPTH_SEPARATE,
				TEXTUREFLAGS_CLAMPS | TEXTUREFLAGS_CLAMPT, CREATERENDERTARGETFLAGS_HDR ) );
		}
	}

	virtual void ShutdownClientRenderTargets()
	{
		m_rearTexture.Shutdown();
		s_rearFrame = -1;
		CBaseClientRenderTargets::ShutdownClientRenderTargets();
	}

	ITexture *GetRearTexture() { return m_rearTexture; }

private:
	CTextureReference m_rearTexture;
};

static CAbaddonClientRenderTargets s_abaddonTargets;
EXPOSE_SINGLE_INTERFACE_GLOBALVAR( CAbaddonClientRenderTargets, IClientRenderTargets,
	CLIENTRENDERTARGETS_INTERFACE_VERSION, s_abaddonTargets );

static bool RearView( const CViewSetup &main, CViewSetup &rear, ITexture *&target )
{
	if ( !abaddon_rear_view.GetBool() || !FlightViewPilot( main ) )
		return false;

	target = s_abaddonTargets.GetRearTexture();
	if ( !target || target->IsError() || target->GetActualWidth() < 1 || target->GetActualHeight() < 1 )
		return false;

	rear = main;
	if ( ChaseActive( main ) )
		rear.origin = s_pilotEye;
	rear.x = rear.m_nUnscaledX = 0;
	rear.y = rear.m_nUnscaledY = 0;
	rear.width = rear.m_nUnscaledWidth = target->GetActualWidth();
	rear.height = rear.m_nUnscaledHeight = target->GetActualHeight();
	rear.m_flAspectRatio = static_cast<float>( rear.width ) / rear.height;
	rear.m_bRenderToSubrectOfLargerScreen = false;
	rear.m_bDoBloomAndToneMapping = false;
	rear.m_bOffCenter = false;
	rear.m_bViewToProjectionOverride = false;
	rear.fov = 78.0f;

	Vector forward, top;
	AngleVectors( main.angles, &forward, NULL, &top );
	VectorAngles( -forward, top, rear.angles );
	return true;
}

static void RearViewDrawn()
{
	s_rearFrame = gpGlobals->framecount;
}

bool HasRearView()
{
	return abaddon_rear_view.GetBool() && s_rearFrame == gpGlobals->framecount;
}

class CAbaddonCockpit : public CAutoGameSystem
{
public:
	CAbaddonCockpit() : CAutoGameSystem( "Abaddon cockpit" )
	{
		ResetRecoil();
	}

	virtual void LevelShutdownPreEntity()
	{
		for ( int i = 0; i < ARRAYSIZE( m_models ); ++i )
		{
			C_BaseAnimating *model = m_models[i].Get();
			if ( model )
				model->Release();
			m_models[i] = NULL;
		}
		m_flash.Shutdown();
		ResetRecoil();
		s_rearFrame = s_chaseFrame = -1;
	}

	void Fired( int mount )
	{
		if ( mount >= 0 && mount < ARRAYSIZE( m_lastFired ) )
			m_lastFired[mount] = gpGlobals->curtime;
	}

	void Draw( const CViewSetup &view, C_BaseHLPlayer *pilot, bool chase )
	{
		Vector forward, right, top;
		AngleVectors( view.angles, &forward, &right, &top );
		const Vector center = pilot->WorldSpaceCenter();
		if ( chase )
		{
			C_BaseAnimating *body = GetPart( ScannerSlot, scannerModel, 1.6f );
			if ( !body ) return;
			// Scanner eye faces model -Y. Rotate around the rolled local up axis.
			QAngle hullAngles;
			VectorAngles( -right, top, hullAngles );
			body->FrameAdvance( gpGlobals->frametime );
			DrawPart( body, center, hullAngles );
		}

		const float aspect = view.m_flAspectRatio > 0.1f ? view.m_flAspectRatio
			: static_cast<float>( view.width ) / MAX( view.height, 1 );
		const float halfWidth = 26.0f * tanf( DEG2RAD( clamp( view.fov, 30.0f, 115.0f ) * 0.5f ) );
		const float halfHeight = halfWidth / aspect;
		const float spread = abaddon_cockpit_spread.GetFloat();
		const float sideways[] = { -spread, spread, 0.0f, 0.0f };
		const float heights[] = { -0.39f, -0.39f, abaddon_cockpit_top.GetFloat(), -0.91f };
		// Abaddon mount models face +Y. The lower Strider barrel faces +X.
		QAngle modelAngles;
		VectorAngles( right, top, modelAngles );
		const bool paired = IsUsingPhaseGate( pilot );
		const int emitters = paired ? MountCount + 1 : MountCount;
		for ( int i = 0; i < emitters; ++i )
		{
			const bool gate = i == GateEmitter;
			const bool plasma = gate || i == pilot->GetAbaddonPlasmaMount();
			const bool lower = i == LowerMount && modelinfo->GetModelIndex( striderGun ) > 0;
			const char *path = plasma ? "models/drmd/mount_arc.mdl" : "models/drmd/mount_pulse.mdl";
			if ( gate ) path = gateGun;
			if ( lower ) path = striderGun;
			const float scale = gate ? 0.82f : ( lower ? 0.55f : ( chase ? 1.0f : 0.66f ) );
			C_BaseAnimating *part = GetPart( i, path, scale );
			if ( !part ) continue;
			const float age = gpGlobals->curtime - m_lastFired[i];
			const float recoil = age >= 0.0f && age < 0.14f
				? ( plasma ? 1.8f : 1.05f ) * (1.0f - age / 0.14f) : 0.0f;

			Vector socket;
			if ( chase )
			{
				const Vec3 offset = MountOffset( i, paired );
				socket = center + forward * offset.x + right * offset.y + top * offset.z;
			}
			else if ( gate || i == LowerMount )
			{
				// Symmetric around the reticle, below the line of sight.
				const float side = paired ? (gate ? -0.29f : 0.29f) : 0.0f;
				socket = view.origin + forward * (gate ? 22.0f : 27.0f)
					+ right * (halfWidth * side) - top * (halfHeight * (gate ? 0.78f : 0.96f));
			}
			else
			{
				socket = view.origin + forward * 26.0f
					+ right * (halfWidth * sideways[i]) + top * (halfHeight * heights[i]);
			}
			socket -= forward * recoil;
			DrawPart( part, socket, ( lower || gate ) ? view.angles : modelAngles );
			if ( ( lower || gate ) && age >= 0.0f && age < 0.055f )
			{
				Vector mins, maxs;
				modelinfo->GetModelBounds( part->GetModel(), mins, maxs );
				DrawFlash( socket + forward * (maxs.x * scale + 1.0f), plasma, age );
			}
		}
	}

private:
	static void DrawPart( C_BaseAnimating *model, const Vector &position, const QAngle &angles )
	{
		model->SetAbsOrigin( position );
		model->SetAbsAngles( angles );
		model->InvalidateBoneCache();
		model->DrawModel( STUDIO_RENDER );
	}

	void DrawFlash( const Vector &origin, bool plasma, float age )
	{
		if ( !m_flash.IsValid() )
			m_flash.Init( "sprites/light_glow02_add", TEXTURE_GROUP_CLIENT_EFFECTS );
		if ( !m_flash.IsValid() || m_flash->IsErrorMaterial() ) return;
		CMatRenderContextPtr context( materials );
		context->Bind( m_flash );
		const color32 blue = { 96, 220, 255, 215 };
		const color32 amber = { 255, 180, 90, 215 };
		const float size = ( plasma ? 11.0f : 8.0f ) * ( 1.0f - age / 0.055f );
		DrawSprite( origin, size, size, plasma ? blue : amber );
	}

	C_BaseAnimating *GetPart( int slot, const char *path, float scale )
	{
		const int index = modelinfo->GetModelIndex( path );
		if ( index <= 0 ) return NULL;
		C_BaseAnimating *model = m_models[slot].Get();
		if ( !model )
		{
			model = new C_BaseAnimating;
			if ( !model->InitializeAsClientEntity( path, RENDER_GROUP_OTHER ) )
			{
				model->Release();
				return NULL;
			}
			model->AddEffects( EF_NODRAW | EF_NOSHADOW );
			if ( slot == ScannerSlot )
			{
				const int idle = model->LookupSequence( "idle" );
				model->ResetSequence( idle >= 0 ? idle : 0 );
				model->SetPlaybackRate( 1.0f );
			}
			m_models[slot] = model;
		}
		else if ( model->GetModelIndex() != index )
		{
			model->SetModel( path );
		}
		if ( model->GetModelScale() != scale ) model->SetModelScale( scale );
		return model;
	}

	void ResetRecoil()
	{
		for ( int i = 0; i < ARRAYSIZE( m_lastFired ); ++i )
			m_lastFired[i] = -1.0f;
	}

	enum { ScannerSlot = GateEmitter + 1 };
	CHandle<C_BaseAnimating> m_models[ScannerSlot + 1];
	float m_lastFired[GateEmitter + 1];
	CMaterialReference m_flash;
};

static CAbaddonCockpit s_abaddonCockpit;

void MountViewFired( int mount )
{
	s_abaddonCockpit.Fired( mount );
}

static void DrawChaseScanner( const CViewSetup &view )
{
	if ( !ChaseActive( view ) ) return;
	C_BaseHLPlayer *pilot = FlightViewPilot( view );
	if ( pilot )
		s_abaddonCockpit.Draw( view, pilot, true );
}

static bool DrawFlightCockpit( const CViewSetup &view )
{
	C_BaseHLPlayer *pilot = FlightViewPilot( view );
	if ( !pilot )
		return false;
	if ( abaddon_cockpit.GetBool() && !ChaseActive( view ) )
		s_abaddonCockpit.Draw( view, pilot, false );
	return true;
}
} // namespace abaddon

#endif
