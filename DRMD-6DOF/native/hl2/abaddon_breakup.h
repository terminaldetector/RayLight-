#ifndef ABADDON_BREAKUP_H
#define ABADDON_BREAKUP_H

#include "c_te_legacytempents.h"
#include "engine/ivmodelinfo.h"
#include "fx.h"
#include "tempent.h"

// Use client-only, short-lived debris. The broken machine has already released
// its gameplay hull, and fragments cannot push the pilot or trip map relays.
static void AbaddonBreakup( const CEffectData &event )
{
    const bool heavy = event.m_fFlags != 0;
    const int count = heavy ? 11 : 5;
    const char *parts[] = { "models/drmd/mount_joint.mdl", "models/drmd/mine_hatch.mdl" };
    const Vector &center = event.m_vOrigin;
    const Vector drift = event.m_vStart * .35f;
    FX_Sparks( center, heavy ? 4 : 2, 2, Vector(0,0,1), 1.4f, 90.f, 320.f );
    FX_Smoke( center, QAngle(-90,0,0), heavy ? 2.4f : 1.2f, heavy ? 8 : 4 );
    for ( int i = 0; i < count; ++i )
    {
        const int index = modelinfo->GetModelIndex( parts[i % 2] );
        const model_t *model = index > 0 ? modelinfo->GetModel(index) : NULL;
        if ( !model ) continue;
        const float yaw = 360.f * i / count + random->RandomFloat(-10,10);
        const QAngle angles( random->RandomFloat(-64,16), yaw, 0 );
        Vector axis;
        AngleVectors( angles, &axis );
        const Vector velocity = drift + axis * random->RandomFloat(125, heavy ? 480 : 280);
        tempents->SpawnTempModel( model, center + axis * 8, angles, velocity, random->RandomFloat(1.0f,2.4f),
            FTENT_GRAVITY | FTENT_ROTATE | FTENT_COLLIDEWORLD | FTENT_FADEOUT );
    }
}
DECLARE_CLIENT_EFFECT( "AbaddonBreakup", AbaddonBreakup );
#endif
