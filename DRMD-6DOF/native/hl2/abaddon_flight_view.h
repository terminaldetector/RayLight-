#ifndef ABADDON_FLIGHT_VIEW_H
#define ABADDON_FLIGHT_VIEW_H

// Included by viewrender.cpp in the single-player HL2 client.
#include "baseclientrendertargets.h"
#include "c_basecombatweapon.h"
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
static int s_rearFrame = -1;

static C_BaseHLPlayer *FlightViewPilot( const CViewSetup &view )
{
	if ( view.m_eStereoEye != STEREO_EYE_MONO || view.m_bOrtho || engine->IsDrawingLoadingImage() )
		return NULL;
	C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>( C_BasePlayer::GetLocalPlayer() );
	return pilot && pilot->IsAbaddonFlightEnabled() && pilot->CanAbaddonFly() ? pilot : NULL;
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
		for ( int i = 0; i < ARRAYSIZE( m_mounts ); ++i )
		{
			C_BaseAnimating *model = m_mounts[i].Get();
			if ( model )
				model->Release();
			m_mounts[i] = NULL;
		}
		ResetRecoil();
		s_rearFrame = -1;
	}

	void Fired( int mount )
	{
		if ( mount >= 0 && mount < ARRAYSIZE( m_lastFired ) )
			m_lastFired[mount] = gpGlobals->curtime;
	}

	void Draw( const CViewSetup &view, int plasmaMount )
	{
		const float aspect = view.m_flAspectRatio > 0.1f ? view.m_flAspectRatio
			: static_cast<float>( view.width ) / MAX( view.height, 1 );
		const float depth = 26.0f;
		const float halfWidth = depth * tanf( DEG2RAD( clamp( view.fov, 30.0f, 115.0f ) * 0.5f ) );
		const float halfHeight = halfWidth / aspect;
		const float spread = abaddon_cockpit_spread.GetFloat();
		const float sideways[] = { -spread, spread, 0.0f, 0.17f };
		const float heights[] = { -0.39f, -0.39f, abaddon_cockpit_top.GetFloat(), -0.91f };
		Vector forward, right, top;
		AngleVectors( view.angles, &forward, &right, &top );

		// Static mount MDLs were compiled with their nose along local +Y.
		QAngle modelAngles;
		VectorAngles( right, top, modelAngles );
		for ( int i = 0; i < ARRAYSIZE( m_mounts ); ++i )
		{
			const bool plasma = i == plasmaMount;
			C_BaseAnimating *model = GetMount( i, plasma );
			if ( !model )
				continue;
			const float age = gpGlobals->curtime - m_lastFired[i];
			const float recoil = age >= 0.0f && age < 0.14f
				? ( plasma ? 1.8f : 1.05f ) * (1.0f - age / 0.14f) : 0.0f;
			model->SetAbsOrigin( view.origin + forward*(depth-recoil)
				+ right*(halfWidth*sideways[i]) + top*(halfHeight*heights[i]) );
			model->SetAbsAngles( modelAngles );
			model->InvalidateBoneCache();
			model->DrawModel( STUDIO_RENDER );
		}
	}

private:
	C_BaseAnimating *GetMount( int slot, bool plasma )
	{
		const char *path = plasma ? "models/drmd/mount_arc.mdl" : "models/drmd/mount_pulse.mdl";
		const int index = modelinfo->GetModelIndex( path );
		if ( index < 0 )
			return NULL;

		C_BaseAnimating *model = m_mounts[slot].Get();
		if ( !model )
		{
			model = new C_BaseAnimating;
			if ( !model->InitializeAsClientEntity( path, RENDER_GROUP_OTHER ) )
			{
				model->Release();
				return NULL;
			}
			model->AddEffects( EF_NODRAW | EF_NOSHADOW );
			model->SetModelScale( 0.66f );
			m_mounts[slot] = model;
		}
		else if ( model->GetModelIndex() != index )
		{
			model->SetModel( path );
		}
		return model;
	}

	void ResetRecoil()
	{
		for ( int i = 0; i < ARRAYSIZE( m_lastFired ); ++i )
			m_lastFired[i] = -1.0f;
	}

	CHandle<C_BaseAnimating> m_mounts[4];
	float m_lastFired[4];
};

static CAbaddonCockpit s_abaddonCockpit;

void MountViewFired( int mount )
{
	s_abaddonCockpit.Fired( mount );
}

bool IsUsingPhaseGate( const C_BaseHLPlayer *pilot )
{
	C_BaseCombatWeapon *weapon = pilot->GetActiveWeapon();
	return weapon && FStrEq( weapon->GetName(), "weapon_d6_phasegate" );
}

static bool DrawFlightCockpit( const CViewSetup &view )
{
	C_BaseHLPlayer *pilot = FlightViewPilot( view );
	if ( !pilot || IsUsingPhaseGate( pilot ) )
		return false;
	if ( abaddon_cockpit.GetBool() )
		s_abaddonCockpit.Draw( view, pilot->GetAbaddonPlasmaMount() );
	return true;
}
} // namespace abaddon

#endif
