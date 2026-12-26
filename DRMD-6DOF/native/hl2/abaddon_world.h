#ifndef ABADDON_WORLD_H
#define ABADDON_WORLD_H
#include "filesystem.h"
#include "tier1/utlbuffer.h"

// Source and Sandbox read the same template bank. Sector ports have a fixed
// clearance, so choosing and reflecting one sector cannot seal its neighbour.
static ConVar d6_world_seed( "d6_world_seed", "73", FCVAR_ARCHIVE,
    "Seed for the next GeoMod expedition", true, 1, true, 9999999 );

class CAbaddonWorld : public CBaseEntity
{
public:
    DECLARE_CLASS( CAbaddonWorld, CBaseEntity );
    DECLARE_DATADESC();
    int m_seed, m_theme, m_mask;
    bool m_built, m_defeated, m_complete;
    EHANDLE m_boss;
    Vector m_goal[3];
    float m_nextHint;

    void Spawn() OVERRIDE
    {
        BaseClass::Spawn();
        m_seed = d6_world_seed.GetInt();
        const char *map = STRING( gpGlobals->mapname );
        m_theme = AbaddonSpace() ? 2 : FStrEq(map,"d6_geo_depths") ? 1 : 0;
        AbaddonPrecacheEnemies();
    }

    void Activate() OVERRIDE
    {
        BaseClass::Activate();
        if ( m_built ) return;
        CUtlBuffer text( 0, 0, CUtlBuffer::TEXT_BUFFER );
        if ( !filesystem->ReadFile("scripts/abaddon_world.txt", "GAME", text) )
        {
            Warning("GeoMod: missing sector bank\n");
            return;
        }
        text.PutChar(0);
        char *cursor = (char*)text.Base();
        struct Block { Vector center, size; int finish, support, circuit; };
        CUtlVector<Block> blocks;
        int circuits = 0;
        while ( *cursor )
        {
            int v[12];
            for ( int i=0; i<12; ++i )
            {
                char *end;
                v[i] = (int)strtol( cursor, &end, 10 );
                if ( cursor == end ) { Warning("GeoMod: invalid sector row\n"); return; }
                cursor = end;
            }
            while ( *cursor && *cursor <= ' ' ) ++cursor;
            if ( v[0] != m_theme || v[1]<0 || v[1]>4 ) continue;
            int64 h = ((int64)m_seed*48271+(v[1]+7)*103993)%2147483647;
            h = (h*16807+37)%2147483647;
            if ( h%8 != v[2] ) continue;
            Block b;
            for ( int j=0; j<3; ++j )
            {
                b.center[j] = (v[j+3]+v[j+6])*.5f;
                b.size[j] = (float)(v[j+6]-v[j+3]);
                if ( b.size[j] <= 0 || b.size[j] > 4096 ) return;
            }
            if ( (h/8)%2 ) b.center.y *= -1;
            b.finish = v[9];
            b.support = v[10];
            b.circuit = v[11];
            if ( (b.finish == 10 || b.finish == 12) && b.circuit >= 1 && b.circuit <= 3 )
            {
                m_goal[b.circuit-1] = b.center;
                circuits |= 1 << (b.circuit-1);
            }
            blocks.AddToTail(b);
        }
        if ( circuits != 7 || blocks.Count()>512 || gEntList.NumberOfEdicts()+blocks.Count() >= MAX_EDICTS-256 )
        {
            Warning("GeoMod: sector load rejected\n");
            return;
        }
        CUtlVector<CAbaddonGeo*> created;
        for ( int i=0; i<blocks.Count(); ++i )
        {
            const Block &b = blocks[i];
            CAbaddonGeo *part = static_cast<CAbaddonGeo*>(CreateEntityByName("d6_geomod"));
            if ( part )
            {
                part->SetAbsOrigin(b.center);
                part->m_size = b.size;
                part->m_finish = b.finish;
                part->m_support = b.support;
                part->m_circuit = b.circuit;
            }
            if ( !part || DispatchSpawn(part) < 0 )
            {
                for ( int j=0; j<created.Count(); ++j ) UTIL_Remove(created[j]);
                Warning("GeoMod: cannot allocate connected world\n");
                return;
            }
            created.AddToTail(part);
        }
        m_built = true;
        Msg("ABADDON_WORLD seed=%d theme=%d blocks=%d\n",m_seed,m_theme,blocks.Count());
        SetThink(&CAbaddonWorld::Mission);
        SetNextThink(gpGlobals->curtime+.5f);
    }

    void Circuit( int number )
    {
        if ( !m_built || m_complete || number<1 || number>3 ) return;
        if ( number == 3 )
        {
            if ( !m_defeated ) return;
            m_complete = true;
            UTIL_CenterPrintAll("#Ab_GeoComplete");
        }
        else
        {
            int bit = 1 << (number-1);
            if ( m_mask & bit ) return;
            m_mask |= bit;
            CBasePlayer *pilot = UTIL_GetLocalPlayer();
            if ( pilot ) pilot->TakeHealth(25,DMG_GENERIC);
            // A sentry enters through the cleared transfer port after each relay.
            const float z = m_theme==1 ? (number==1 ? 688.f : 304.f) :
                m_theme==2 || number==1 ? 688.f : 560.f;
            const Vector site(128.f + 1152.f*(number+1) + 96.f, 0, z);
            trace_t tr;
            UTIL_TraceHull(site,site,Vector(-36,-36,-32),Vector(36,36,32),MASK_NPCSOLID,NULL,COLLISION_GROUP_NPC,&tr);
            if ( !tr.DidHit() && gEntList.NumberOfEdicts()<MAX_EDICTS-96 )
                CBaseEntity::Create("npc_abaddon_interceptor",site,QAngle(0,180,0));
        }
        CBaseEntity *ent = NULL;
        while ( (ent=gEntList.FindEntityByClassname(ent,"d6_geomod")) != NULL )
        {
            CAbaddonGeo *part = static_cast<CAbaddonGeo*>(ent);
            if ( !part->Structural() || part->m_circuit != number ) continue;
            if ( part->m_finish == 9 ) part->Shatter();
            else { part->m_finish = 11; part->EmitSound("Buttons.snd14"); }
        }
        m_nextHint = 0;
    }

    void Mission()
    {
        if ( m_complete ) return;
        SetNextThink(gpGlobals->curtime+.25f);
        CBasePlayer *pilot = UTIL_GetLocalPlayer();
        if ( !pilot || !pilot->IsAlive() ) return;
        if ( m_mask==3 && !m_defeated && !m_boss && pilot->GetAbsOrigin().x >= 4700 )
        {
            const Vector site(5680,0,690);
            const Vector hull(95,95,80);
            trace_t hit;
            UTIL_TraceHull(site,site,-hull,hull,MASK_NPCSOLID,NULL,COLLISION_GROUP_NPC,&hit);
            if ( !hit.DidHit() && gEntList.NumberOfEdicts()<MAX_EDICTS-96 )
            {
                const int role = m_theme == 2 || (m_seed%2 == 0) ? abaddon_enemy::ARC : abaddon_enemy::ENFORCER;
                CBaseEntity *boss = CreateEntityByName(abaddon_enemy::npcClass[role]);
                if ( boss )
                {
                    boss->SetAbsOrigin(site);
                    boss->SetAbsAngles(QAngle(0,180,0));
                    if ( DispatchSpawn(boss)==0 ) { m_boss = boss; boss->Activate(); m_nextHint = 0; }
                }
            }
        }
        const int stage = !(m_mask&1) ? 0 : !(m_mask&2) ? 1 : m_defeated ? 4 : m_boss ? 3 : 2;
        const char *messages[] = {"#Ab_GeoFirst","#Ab_GeoSecond","#Ab_GeoArena","#Ab_GeoBoss","#Ab_GeoExit"};
        Vector goal = stage < 2 ? m_goal[stage] : stage == 4 ? m_goal[2] :
            stage == 3 ? m_boss->WorldSpaceCenter() : Vector(5100,0,400);
        CEffectData marker;
        marker.m_vOrigin = goal;
        CSingleUserRecipientFilter recipient(pilot);
        DispatchEffect("AbaddonObjective",marker,recipient);
        if ( gpGlobals->curtime < m_nextHint ) return;
        Vector delta = goal-pilot->EyePosition();
        char distance[16], height[16];
        Q_snprintf(distance,sizeof(distance),"%d",(int)delta.Length());
        Q_snprintf(height,sizeof(height),"%+d",(int)delta.z);
        ClientPrint(pilot,HUD_PRINTCENTER,messages[stage],distance,height);
        m_nextHint = gpGlobals->curtime+5;
    }
};

LINK_ENTITY_TO_CLASS(d6_world,CAbaddonWorld);
BEGIN_DATADESC(CAbaddonWorld)
    DEFINE_FIELD(m_seed,FIELD_INTEGER),
    DEFINE_FIELD(m_theme,FIELD_INTEGER),
    DEFINE_FIELD(m_mask,FIELD_INTEGER),
    DEFINE_FIELD(m_built,FIELD_BOOLEAN),
    DEFINE_FIELD(m_defeated,FIELD_BOOLEAN),
    DEFINE_FIELD(m_complete,FIELD_BOOLEAN),
    DEFINE_FIELD(m_boss,FIELD_EHANDLE),
    DEFINE_ARRAY(m_goal,FIELD_POSITION_VECTOR,3),
    DEFINE_FIELD(m_nextHint,FIELD_TIME),
    DEFINE_THINKFUNC(Mission),
END_DATADESC()

static CAbaddonWorld *AbaddonExpedition()
{
    return static_cast<CAbaddonWorld*>(gEntList.FindEntityByClassname(NULL,"d6_world"));
}
static void AbaddonUseCircuit( int number )
{
    CAbaddonWorld *world = AbaddonExpedition();
    if ( world ) world->Circuit(number);
}
static void AbaddonWorldKilled( CBaseEntity *actor )
{
    CAbaddonWorld *world = AbaddonExpedition();
    if ( world && world->m_boss.Get()==actor )
    {
        world->m_defeated = true;
        world->m_nextHint = 0;
    }
}
#endif
