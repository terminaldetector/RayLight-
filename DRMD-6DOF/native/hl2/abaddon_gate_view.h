#ifndef ABADDON_GATE_VIEW_H
#define ABADDON_GATE_VIEW_H

#include "iviewrender_beams.h"
#include "view.h"
#include "beam_shared.h"

// Only two surface frames travel over the network. The client builds both rims,
// including their moving highlights, even when the emitter has been holstered.
class C_WeaponD6PhaseGate : public C_BaseHLCombatWeapon
{
    DECLARE_CLASS( C_WeaponD6PhaseGate, C_BaseHLCombatWeapon );
public:
    DECLARE_CLIENTCLASS();
    DECLARE_PREDICTABLE();

    void OnDataChanged( DataUpdateType_t type )
    {
        BaseClass::OnDataChanged( type );
        if ( m_nPlaced )
            SetNextClientThink( gpGlobals->curtime );
    }

    void ClientThink()
    {
        if ( !m_nPlaced || !GetOwner() )
            return;
        if ( m_nPlaced & 1 ) DrawGate( m_vecBlue, m_angBlue, false );
        if ( m_nPlaced & 2 ) DrawGate( m_vecAmber, m_angAmber, true );
        SetNextClientThink( gpGlobals->curtime + 0.06f );
    }

private:
    void DrawGate( const Vector &point, const QAngle &angle, bool amber )
    {
        Vector normal, right, up;
        AngleVectors( angle, &normal, &right, &up );
        if ( DotProduct( MainViewOrigin() - point, normal ) <= 0 )
            return;
        const Vector center = point + normal * 1.6f;
        BeamInfo_t rim;
        rim.m_nType = TE_BEAMPOINTS;
        rim.m_pszModelName = "sprites/physbeam.vmt";
        rim.m_flLife = 0.105f;
        rim.m_flWidth = rim.m_flEndWidth = 4;
        rim.m_flAmplitude = rim.m_flSpeed = rim.m_flFadeLength = rim.m_flHaloScale = 0;
        rim.m_nStartFrame = 0;
        rim.m_flFrameRate = 1;
        rim.m_nSegments = 2;
        rim.m_bRenderable = true;
        rim.m_nFlags = 0;
        rim.m_flRed = amber ? 255 : 35;
        rim.m_flGreen = amber ? 133 : 220;
        rim.m_flBlue = amber ? 26 : 255;
        rim.m_vecEnd = center + right * 48;
        for ( int i = 1; i <= 32; ++i )
        {
            const float t = i * ( 2.0f * M_PI / 32.0f );
            rim.m_vecStart = rim.m_vecEnd;
            rim.m_vecEnd = center + right * ( 48 * cosf( t ) ) + up * ( 58 * sinf( t ) );
            rim.m_flBrightness = 185 + 65 * cosf( 2 * t - gpGlobals->curtime * 4 );
            beams->CreateBeamPoints( rim );
        }
        if ( m_nPlaced != 3 )
            return;
        // A second, counter-rotating broken rim marks a traversable pair.
        rim.m_flWidth = 2;
        rim.m_flEndWidth = 0.4f;
        rim.m_flBrightness = 200;
        for ( int i = 0; i < 16; ++i )
        {
            const float t = i * ( 2.0f * M_PI / 16.0f ) - gpGlobals->curtime;
            rim.m_vecStart = center + right * ( 42 * cosf( t ) ) + up * ( 52 * sinf( t ) );
            rim.m_vecEnd = center + right * ( 38 * cosf( t + 0.27f ) ) + up * ( 48 * sinf( t + 0.27f ) );
            beams->CreateBeamPoints( rim );
        }
    }

    Vector m_vecBlue, m_vecAmber;
    QAngle m_angBlue, m_angAmber;
    int m_nPlaced;
};

STUB_WEAPON_CLASS_IMPLEMENT( weapon_d6_phasegate, C_WeaponD6PhaseGate );
IMPLEMENT_CLIENTCLASS_DT( C_WeaponD6PhaseGate, DT_WeaponD6PhaseGate, CWeaponD6PhaseGate )
    RecvPropVector( RECVINFO( m_vecBlue ) ),
    RecvPropVector( RECVINFO( m_vecAmber ) ),
    RecvPropQAngles( RECVINFO( m_angBlue ) ),
    RecvPropQAngles( RECVINFO( m_angAmber ) ),
    RecvPropInt( RECVINFO( m_nPlaced ) ),
END_RECV_TABLE()

#endif
