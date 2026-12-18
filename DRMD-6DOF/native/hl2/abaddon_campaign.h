#ifndef ABADDON_CAMPAIGN_H
#define ABADDON_CAMPAIGN_H

#include "ammodef.h"

// Single-player only. Custom Abaddon levels keep their own progression.
static ConVar d6_campaign_enabled( "d6_campaign_enabled", "1", FCVAR_ARCHIVE,
    "Enable the starting arsenal and aerial patrols on Half-Life 2 campaign maps" );

static ConVar d6_campaign_start_armed( "d6_campaign_start_armed", "0", FCVAR_ARCHIVE,
    "Give the full kit automatically once free to equip; otherwise use normal HL2 pickups or d6_campaign_arsenal" );

bool AbaddonCampaignEnabled()
{
    if ( !d6_campaign_enabled.GetBool() || gpGlobals->maxClients != 1 )
        return false;
    const char *map = STRING( gpGlobals->mapname );
    static const char *const chapters[] = {
        "d1_trainstation_", "d1_canals_", "d1_eli_", "d1_town_", "d2_coast_",
        "d2_prison_", "d3_c17_", "d3_citadel_", "d3_breen_"
    };
    for ( int i = 0; i < ARRAYSIZE( chapters ); ++i )
    {
        const int length = Q_strlen( chapters[i] );
        if ( Q_strnicmp( map, chapters[i], length ) )
            continue;
        const char *suffix = map + length;
        if ( suffix[0] < '0' || suffix[0] > '9' || suffix[1] < '0' || suffix[1] > '9' )
            return false;
        return !suffix[2] || ( suffix[2] >= 'a' && suffix[2] <= 'z' && !suffix[3] );
    }
    return false;
}

static bool AbaddonCanEquip( CHL2_Player *pilot )
{
    return pilot && pilot->IsAlive() && !pilot->IsObserver() && !pilot->IsInAVehicle() &&
        !( pilot->GetFlags() & ( FL_FROZEN | FL_ATCONTROLS ) ) &&
        ( !pilot->GetViewEntity() || pilot->GetViewEntity() == pilot ) &&
        pilot->GetMoveType() == MOVETYPE_WALK && pilot->IsAllowedToPickupWeapons();
}

static const char *const AbaddonCampaignWeapons[] = {
    "weapon_crowbar", "weapon_physcannon", "weapon_pistol", "weapon_357", "weapon_smg1",
    "weapon_ar2", "weapon_shotgun", "weapon_crossbow", "weapon_frag", "weapon_rpg",
    "weapon_bugbait", "weapon_d6_phasegate"
};

static void AbaddonGiveCampaignArsenal( CHL2_Player *pilot )
{
    if ( !pilot->IsSuitEquipped() )
        pilot->EquipSuit( false );
    for ( int i = 0; i < ARRAYSIZE( AbaddonCampaignWeapons ); ++i )
        pilot->GiveNamedItem( AbaddonCampaignWeapons[i] ); // GiveNamedItem skips owned classes.

    static const char *const types[] = {
        "Pistol", "357", "SMG1", "SMG1_Grenade", "AR2", "AR2AltFire", "Buckshot",
        "XBowBolt", "Grenade", "RPG_Round"
    };
    for ( int i = 0; i < ARRAYSIZE( types ); ++i )
    {
        const int id = GetAmmoDef()->Index( types[i] );
        if ( id < 0 )
            continue;
        const int missing = GetAmmoDef()->MaxCarry( id ) - pilot->GetAmmoCount( id );
        if ( missing > 0 )
            pilot->GiveAmmo( missing, id, true );
    }
    ClientPrint( pilot, HUD_PRINTCONSOLE, "Abaddon: arsenal ready. d6_portal selects the phase gun. d6_campaign_spawn calls a patrol.\n" );
}

CON_COMMAND( d6_campaign_arsenal, "Equip the HL2 campaign arsenal and replenish ammunition" )
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( AbaddonCampaignEnabled() && AbaddonCanEquip( pilot ) )
        AbaddonGiveCampaignArsenal( pilot );
}

#endif
