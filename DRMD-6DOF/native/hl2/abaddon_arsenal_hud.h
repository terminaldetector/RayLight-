#include "hl2/abaddon_geo_trace.h"
#ifndef ABADDON_ARSENAL_HUD_H
#define ABADDON_ARSENAL_HUD_H

// Included once by the HL2 single-player client before memdbgon.h.
#include "c_basehlplayer.h"
#include "filesystem.h"
#include "hud.h"
#include "hudelement.h"
#include "hud_element_helper.h"
#include "iclientmode.h"
#include <tier1/KeyValues.h>
#include <vgui/ILocalize.h>
#include <vgui/IScheme.h>
#include <vgui/ISurface.h>
#include <vgui_controls/Panel.h>

static Vector s_expeditionGoal;
static float s_goalExpiry;
static void AbaddonObjective( const CEffectData &event )
{
    s_expeditionGoal = event.m_vOrigin;
    s_goalExpiry = gpGlobals->curtime+.6f;
}
DECLARE_CLIENT_EFFECT( "AbaddonObjective", AbaddonObjective );

namespace abaddon
{
	bool HasRearView();
	bool IsUsingPhaseGate( const C_BaseHLPlayer *pilot );
}

class CHudAbaddonArsenal : public CHudElement, public vgui::Panel
{
	DECLARE_CLASS_SIMPLE( CHudAbaddonArsenal, vgui::Panel );

public:
	CHudAbaddonArsenal( const char *elementName )
		: CHudElement( elementName ), BaseClass( g_pClientMode->GetViewport(), "HudAbaddonArsenal" ),
		  m_font( vgui::INVALID_FONT ), m_rearTexture( -1 ), m_margin( 14 ), m_padding( 7 ), m_rearWidth( 142 )
	{
		SetHiddenBits( HIDEHUD_WEAPONSELECTION | HIDEHUD_PLAYERDEAD | HIDEHUD_INVEHICLE );
		SetPaintBackgroundEnabled( false );
		SetPaintBorderEnabled( false );
		SetMouseInputEnabled( false );
		SetKeyBoardInputEnabled( false );
	}

	virtual ~CHudAbaddonArsenal()
	{
		if ( m_rearTexture != -1 )
			vgui::surface()->DeleteTextureByID( m_rearTexture );
	}

	virtual void Init()
	{
		g_pVGuiLocalize->AddFile( "resource/abaddon_native_english.txt", "MOD" );
		g_pVGuiLocalize->AddFile( "resource/abaddon_native_%language%.txt", "MOD" );

		// The engine still loads its original scripts/HudLayout.res for the viewport.
		KeyValuesAD layout( "AbaddonHudLayout" );
		if ( layout->LoadFromFile( filesystem, "scripts/abaddon_hudlayout.res", "MOD" ) )
		{
			KeyValues *settings = layout->FindKey( BaseClass::GetName() );
			if ( settings )
			{
				m_margin = clamp( settings->GetInt( "margin", m_margin ), 4, 36 );
				m_padding = clamp( settings->GetInt( "padding", m_padding ), 4, 18 );
				m_rearWidth = clamp( settings->GetInt( "rearWidth", m_rearWidth ), 100, 220 );
			}
		}
	}

	virtual bool ShouldDraw()
	{
		return GetFlightPilot() && CHudElement::ShouldDraw() && !engine->IsDrawingLoadingImage();
	}

	virtual void VidInit()
	{
		InvalidateLayout( false, true );
	}

protected:
	virtual void ApplySchemeSettings( vgui::IScheme *scheme )
	{
		BaseClass::ApplySchemeSettings( scheme );
		m_font = scheme->GetFont( "DefaultSmall", true );
		if ( m_font == vgui::INVALID_FONT )
			m_font = scheme->GetFont( "Default" );
	}

	virtual void PerformLayout()
	{
		BaseClass::PerformLayout();
		int hudWidth, hudHeight;
		GetHudSize( hudWidth, hudHeight );
		SetBounds( 0, 0, hudWidth, hudHeight );
	}

	virtual void Paint()
	{
		C_BaseHLPlayer *pilot = GetFlightPilot();
		if ( !pilot || m_font == vgui::INVALID_FONT )
			return;
		vgui::surface()->DrawSetTextFont( m_font );
		QAngle aim = pilot->EyeAngles();
		abaddon::ApplyPilotView( aim );
		PaintReadings( pilot, aim );
		PaintHorizon( aim );
		if ( abaddon::HasRearView() )
			PaintRearView();
	}

private:
	static C_BaseHLPlayer *GetFlightPilot()
	{
		C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>( C_BasePlayer::GetLocalPlayer() );
		return pilot && pilot->IsAbaddonFlightEnabled() && pilot->CanAbaddonFly() ? pilot : NULL;
	}

	static const wchar_t *Label( const char *token, const wchar_t *fallback )
	{
		const wchar_t *text = g_pVGuiLocalize->Find( token );
		return text ? text : fallback;
	}

	int Scale( int value )
	{
		return MAX( 1, vgui::scheme()->GetProportionalScaledValueEx( GetScheme(), value ) );
	}

	int TextWidth( const wchar_t *text )
	{
		int width, height;
		vgui::surface()->GetTextSize( m_font, text, width, height );
		return width;
	}

	static void DrawText( int x, int y, const wchar_t *text, const Color &color )
	{
		vgui::ISurface *surface = vgui::surface();
		surface->DrawSetTextColor( color );
		surface->DrawSetTextPos( x, y );
		surface->DrawPrintText( text, V_wcslen( text ) );
	}

	void PaintReadings( C_BaseHLPlayer *pilot, const QAngle &aim )
	{
		const Color text( 213, 225, 229, 255 );
		const Color subdued( 152, 173, 180, 255 );
		const Color plasma( 105, 221, 237, 255 );
		const Color energyColor( 246, 198, 102, 255 );
		vgui::ISurface *surface = vgui::surface();
		const int pad = Scale( m_padding );
		const int margin = Scale( m_margin );
		const int line = surface->GetFontTall( m_font ) + Scale( 2 );

		const float ttl = s_goalExpiry - gpGlobals->curtime;
		if ( ttl > 0 && ttl <= .61f )
		{
			Vector screen, right;
			AngleVectors( aim, NULL, &right, NULL );
			const bool behind = debugoverlay->ScreenPosition( s_expeditionGoal, screen ) != 0;
			const bool left = DotProduct( right, s_expeditionGoal-pilot->EyePosition() ) < 0;
			const int edge = 3*pad;
			const int gx = behind ? ( left ? edge : GetWide()-edge ) :
				clamp( (int)screen.x, edge, GetWide()-edge );
			const int gy = behind ? GetTall()/2 : clamp( (int)screen.y, edge, GetTall()-edge );
			surface->DrawSetColor( 70, 246, 218, 255 );
			surface->DrawLine(gx-pad,gy,gx,gy-pad);
			surface->DrawLine(gx,gy-pad,gx+pad,gy);
			surface->DrawLine(gx+pad,gy,gx,gy+pad);
			surface->DrawLine(gx,gy+pad,gx-pad,gy);
		}
		const int plasmaMount = pilot->GetAbaddonPlasmaMount();
		const int rounds = clamp( pilot->GetAbaddonPlasmaRounds(), 0, 6 );
		const int mines = pilot->GetAbaddonMines();
		const float charge = clamp( pilot->GetAbaddonEnergy(), 0.0f, 100.0f );
		const wchar_t *mounts[] = {
			Label( "Abaddon_HudLeft", L"L" ), Label( "Abaddon_HudRight", L"R" ),
			Label( "Abaddon_HudTop", L"T" ), Label( "Abaddon_HudBottom", L"B" )
		};
		const wchar_t *pulsar = Label( "Abaddon_HudPulsar", L"MG" );
		static ConVarRef demolition( "d6_geomod_rockets", true );
		char map[MAX_PATH];
		V_FileBase( engine->GetLevelName(), map, sizeof(map) );
		const int mode = demolition.IsValid() ? demolition.GetInt() : 0;
		const bool rockets = plasmaMount == 2 && (mode == 2 || (mode == 1 && (AbaddonGeoLive() || !V_strnicmp( map, "d6_geo", 6 ))));
		const wchar_t *plasmaName = rockets ? Label( "Abaddon_HudRockets", L"ROCKET" ) :
			Label( "Abaddon_HudPlasma", L"PLASMA" );
		const wchar_t *mine = pilot->HasAbaddonGravityMine()
			? Label( "Abaddon_HudMineGravity", L"GRAV" ) : Label( "Abaddon_HudMinePlasma", L"MINE" );

		wchar_t slot[5][24];
		int cellsWidth = 0;
		for ( int i = 0; i < ARRAYSIZE( mounts ); ++i )
		{
			V_snwprintf( slot[i], ARRAYSIZE( slot[i] ), L"%ls %ls", mounts[i], i == plasmaMount ? plasmaName : pulsar );
			cellsWidth += TextWidth( slot[i] ) + pad;
		}
		V_snwprintf( slot[4], ARRAYSIZE( slot[4] ), L"5 %ls %d", mine, mines );
		cellsWidth += TextWidth( slot[4] ) + pad;

		wchar_t speed[32];
		V_snwprintf( speed, ARRAYSIZE( speed ), L"%ls %d", Label( "Abaddon_HudSpeed", L"SPEED" ),
			static_cast<int>( pilot->GetAbsVelocity().Length() + 0.5f ) );
		wchar_t energy[32];
		V_snwprintf( energy, ARRAYSIZE( energy ), L"%ls %d%%", Label( "Abaddon_HudEnergy", L"ENERGY" ),
			static_cast<int>( charge + 0.5f ) );
		wchar_t magazine[32];
		V_snwprintf( magazine, ARRAYSIZE( magazine ), L"%ls %d/6", plasmaName, rounds );

		const bool phaseGate = abaddon::IsUsingPhaseGate( pilot );
		const wchar_t *title = phaseGate ? Label( "Abaddon_HudGate", L"PHASE GATE" )
			: Label( "Abaddon_HudFlight", L"FLIGHT" );
		const float wait = pilot->GetAbaddonDashReady() - gpGlobals->curtime;
		wchar_t dash[32];
		if ( wait > 0.0f )
			V_snwprintf( dash, ARRAYSIZE( dash ), L"%ls %.1f", Label( "Abaddon_HudDash", L"DASH" ), wait );
		else
			V_snwprintf( dash, ARRAYSIZE( dash ), L"%ls", Label( "Abaddon_HudReady", L"DASH READY" ) );
		const wchar_t *gateFire = Label( "Abaddon_HudGateFire", L"PRIMARY / SECONDARY / RELOAD" );
		if ( phaseGate ) cellsWidth = TextWidth( gateFire ) + pad;
		const int width = MAX( cellsWidth + pad, MAX( TextWidth( title ) + TextWidth( dash ) + TextWidth( speed ) + pad,
			TextWidth( energy ) + TextWidth( magazine ) ) + 3 * pad );
		const int x = MAX( 0, GetWide() - width - margin );
		const int y = margin;
		const int bottom = y + 3 * line + 2 * pad + Scale( 4 );
		surface->DrawSetColor( 10, 20, 25, 204 );
		surface->DrawFilledRect( x, y, x + width, bottom );
		surface->DrawSetColor( 107, 158, 177, 235 );
		surface->DrawFilledRect( x, y, x + width, y + Scale( 1 ) );
		DrawText( x + pad, y + pad, title, plasma );
		DrawText( x + 2 * pad + TextWidth( title ), y + pad, dash, wait > 0.0f ? subdued : text );
		DrawText( x + width - pad - TextWidth( speed ), y + pad, speed, subdued );

		if ( phaseGate )
			DrawText( x + pad, y + pad + line, gateFire, text );
		int cellX = x + pad;
		for ( int i = 0; !phaseGate && i < ARRAYSIZE( slot ); ++i )
		{
			DrawText( cellX, y + pad + line, slot[i], i == plasmaMount ? plasma : text );
			cellX += TextWidth( slot[i] ) + pad;
		}
		DrawText( x + pad, y + pad + 2 * line, energy, energyColor );
		if ( plasmaMount >= 0 && plasmaMount < ARRAYSIZE( mounts ) && ( !phaseGate || plasmaMount >= 2 ) )
			DrawText( x + width - pad - TextWidth( magazine ), y + pad + 2 * line, magazine, plasma );

		const int barY = bottom - pad;
		surface->DrawSetColor( 40, 58, 65, 238 );
		surface->DrawFilledRect( x + pad, barY, x + width - pad, barY + Scale( 2 ) );
		surface->DrawSetColor( energyColor );
		const int fill = static_cast<int>( ( width - 2 * pad ) * charge / 100.0f );
		surface->DrawFilledRect( x + pad, barY, x + pad + fill, barY + Scale( 2 ) );

		static ConVarRef debug( "abaddon_debug", true );
		static ConVarRef profile( "abaddon_flight_profile", true );
		if ( debug.GetBool() )
		{
			wchar_t state[80];
			V_snwprintf( state, ARRAYSIZE( state ), L"%ls %+.0f\x00b0   |   %ls   |   F4",
				Label( "Abaddon_HudBank", L"BANK" ), AngleNormalize( aim[ROLL] ),
				profile.GetBool() ? L"Terminal Velocity" : L"Descent" );
			const int left = GetWide() - margin - TextWidth( state ) - 2 * pad;
			surface->DrawSetColor( 10, 20, 25, 204 );
			surface->DrawFilledRect( left, bottom, GetWide() - margin, bottom + line + pad );
			DrawText( left + pad, bottom, state, plasma );
		}
	}

	void PaintHorizon( const QAngle &aim )
	{
		Vector forward, right, top;
		AngleVectors( aim, &forward, &right, &top );
		const float normalX = right.z;
		const float normalY = -top.z;
		const float magnitude = sqrtf( normalX * normalX + normalY * normalY );
		if ( magnitude < 0.20f )
			return;
		const float x = GetWide() * 0.5f;
		const float y = GetTall() * 0.5f + Scale( 36 ) * forward.z;
		const float horizontalX = -normalY / magnitude;
		const float horizontalY = normalX / magnitude;
		const int inner = Scale( 19 );
		const int outer = Scale( 31 );
		vgui::ISurface *surface = vgui::surface();
		surface->DrawSetColor( 131, 203, 221, static_cast<int>( 180.0f * magnitude ) );
		for ( int side = -1; side <= 1; side += 2 )
		{
			surface->DrawLine( static_cast<int>( x + side * horizontalX * inner ),
				static_cast<int>( y + side * horizontalY * inner ),
				static_cast<int>( x + side * horizontalX * outer ),
				static_cast<int>( y + side * horizontalY * outer ) );
		}
	}

	void PaintRearView()
	{
		vgui::ISurface *surface = vgui::surface();
		if ( m_rearTexture == -1 )
		{
			m_rearTexture = surface->CreateNewTextureID();
			surface->DrawSetTextureFile( m_rearTexture, "vgui/abaddon_rear_view", 1, false );
		}
		const int x = Scale( m_margin );
		const int y = Scale( m_margin );
		const int width = Scale( m_rearWidth );
		const int height = width * 9 / 16;
		const int header = surface->GetFontTall( m_font ) + Scale( 5 );
		surface->DrawSetColor( 12, 21, 25, 235 );
		surface->DrawFilledRect( x, y, x + width, y + header + height + Scale( 2 ) );
		surface->DrawSetColor( 255, 255, 255, 255 );
		surface->DrawSetTexture( m_rearTexture );
		surface->DrawTexturedRect( x + Scale( 1 ), y + header, x + width - Scale( 1 ), y + header + height );
		DrawText( x + Scale( m_padding ), y + Scale( 2 ), Label( "Abaddon_HudRearView", L"REAR VIEW" ),
			Color( 174, 215, 228, 255 ) );
	}

	vgui::HFont m_font;
	int m_rearTexture;
	int m_margin;
	int m_padding;
	int m_rearWidth;
};

DECLARE_HUDELEMENT( CHudAbaddonArsenal );

#endif
