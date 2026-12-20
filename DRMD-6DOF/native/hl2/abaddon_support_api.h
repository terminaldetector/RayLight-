#ifndef ABADDON_SUPPORT_API_H
#define ABADDON_SUPPORT_API_H

class CBaseEntity;
class CHL2_Player;
class Vector;

enum AbaddonSupportBoltAction
{
    ABADDON_SUPPORT_BOLT_UNCHANGED,
    ABADDON_SUPPORT_BOLT_REDIRECTED,
    ABADDON_SUPPORT_BOLT_SCREENED
};

// The campaign director owns activation and reconciles this after a restore.
void AbaddonSyncCampaignSupports( CHL2_Player *pilot, bool active );
bool AbaddonSupportCanDamage( CBaseEntity *attacker, CBaseEntity *target );
bool AbaddonSupportBoltMayDamage( CBaseEntity *attacker, CBaseEntity *target );

AbaddonSupportBoltAction AbaddonInterceptSupportBolt( CBaseEntity *attacker,
    const Vector &start, const Vector &end, float hullRadius, Vector &position, Vector &velocity, float &fraction );

#endif
