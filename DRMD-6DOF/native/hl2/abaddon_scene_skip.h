#ifndef ABADDON_SCENE_SKIP_H
#define ABADDON_SCENE_SKIP_H

// Included at the end of sceneentity.cpp, with the native scene classes visible.
// Skip the presentation, not the simulation. A map can depend on intermediate
// animation events, a moving actor, delayed outputs or a sequence of cameras.
static ConVar d6_skipping_scene( "d6_skipping_scene", "0", FCVAR_REPLICATED,
    "The server is advancing a campaign cutscene" );

static bool AbaddonScriptHasControl( CBasePlayer *pilot )
{
    CBaseEntity *view = pilot->GetViewEntity();
    return ( g_hIntroScript.Get() && g_hIntroScript->IsIntroActive() ) ||
        ( view && view != pilot ) || pilot->IsPlayerLockedInPlace() || ( pilot->GetFlags() & FL_FROZEN );
}

bool CSceneEntity::AbaddonActingNear( CBasePlayer *pilot )
{
    if ( !m_pScene || !IsPlayingBack() || IsPaused() || IsBackground() || IsMultiplayer() ||
         m_bWaitingForActor || m_bWaitingForInterrupt || m_bInterrupted || m_bWaitingForResumeScene ||
         m_bAutomated || m_bRestoring || m_bPausedViaInput || m_bCancelAtNextInterrupt || m_bCompletedEarly )
        return false;
    for ( int i = 0; i < m_pScene->GetNumActors(); ++i )
    {
        CBaseEntity *actor = FindNamedActor( i );
        if ( actor && actor->WorldSpaceCenter().DistToSqr( pilot->EyePosition() ) < 768 * 768 )
            return true;
    }
    return false;
}

static bool AbaddonScriptNearby( CBasePlayer *pilot )
{
    CBaseEntity *ent = NULL;
    while ( ( ent = gEntList.FindEntityByClassname( ent, "logic_choreographed_scene" ) ) != NULL )
    {
        CSceneEntity *scene = dynamic_cast<CSceneEntity *>( ent );
        if ( scene && !scene->IsMarkedForDeletion() && !dynamic_cast<CInstancedSceneEntity *>( scene ) &&
             scene->AbaddonActingNear( pilot ) ) return true;
    }
    while ( ( ent = gEntList.FindEntityByClassname( ent, "scripted_sequence" ) ) != NULL )
    {
        CAI_ScriptedSequence *sequence = dynamic_cast<CAI_ScriptedSequence *>( ent );
        if ( !sequence || sequence->IsMarkedForDeletion() || sequence->IsWaitingForBegin() ||
             sequence->ShouldLoopActionSequence() || !( sequence->IsPlayingEntry() || sequence->IsPlayingAction() ) ) continue;
        CBaseEntity *actor = sequence->GetTarget();
        if ( actor && actor->WorldSpaceCenter().DistToSqr( pilot->EyePosition() ) < 768 * 768 ) return true;
    }
    return false;
}

class CAbaddonSceneSkip : public CAutoGameSystemPerFrame
{
    CHandle<CBasePlayer> m_player;
    ConVar *m_clock;
    float m_previous;
    abaddon::SkipWindow m_window;
    enum { Rate = 16 };
public:
    CAbaddonSceneSkip() : CAutoGameSystemPerFrame( "AbaddonSceneSkip" ), m_clock( NULL ), m_previous( 1 ) {}
    bool Active() const { return m_clock != NULL; }
    void Stop()
    {
        if ( !Active() ) return;
        // Do not overwrite another system's subsequent change to the clock.
        if ( m_clock->GetFloat() == Rate ) m_clock->SetValue( m_previous );
        m_clock = NULL;
        m_player = NULL;
        d6_skipping_scene.SetValue( 0 );
    }
    void Start( CBasePlayer *pilot )
    {
        const bool locked = AbaddonScriptHasControl( pilot );
        if ( !locked && !AbaddonScriptNearby( pilot ) )
        {
            ClientPrint( pilot, HUD_PRINTCENTER, "No active cinematic nearby." );
            return;
        }
        // Direct completion is reserved for stationary, speech-only scenes.
        // A locked intro or camera may have an independent end-of-scene timer.
        if ( !locked && CSceneEntity::SkipAbaddonDialogue( pilot ) ) return;
        ConVar *clock = cvar->FindVar( "host_timescale" );
        if ( !clock || clock->GetFloat() <= 0 || clock->GetFloat() >= Rate ) return;
        m_previous = clock->GetFloat();
        clock->SetValue( float( Rate ) );
        if ( clock->GetFloat() != Rate )
        {
            clock->SetValue( m_previous );
            ClientPrint( pilot, HUD_PRINTCENTER, "Unable to advance this scene." );
            return;
        }
        m_clock = clock;
        m_window.Begin( locked, gpGlobals->curtime, Plat_FloatTime(), pilot->GetHealth() );
        m_player = pilot;
        d6_skipping_scene.SetValue( 1 );
    }
    virtual void FrameUpdatePostEntityThink()
    {
        if ( !Active() ) return;
        CBasePlayer *pilot = m_player.Get();
        if ( !pilot || !pilot->IsAlive() || pilot->IsObserver() || !AbaddonCampaignEnabled() ||
             m_clock->GetFloat() != Rate || !d6_skipping_scene.GetBool() )
        {
            Stop();
            return;
        }
        const bool locked = AbaddonScriptHasControl( pilot );
        if ( !m_window.Continue( locked, !locked && !m_window.captured && AbaddonScriptNearby( pilot ),
                               gpGlobals->curtime, Plat_FloatTime(), pilot->GetHealth() ) ) Stop();
    }
    virtual void OnRestore() { Stop(); }
    virtual void LevelShutdownPreEntity() { Stop(); }
    virtual void Shutdown() { Stop(); }
};
static CAbaddonSceneSkip s_abaddonSkip;

bool AbaddonSkippingScene() { return s_abaddonSkip.Active(); }

CON_COMMAND( d6_skip_scene, "Skip the active campaign cinematic in place. Repeat to cancel." )
{
    CBasePlayer *pilot = UTIL_GetCommandClient();
    if ( gpGlobals->maxClients != 1 || !pilot || pilot != UTIL_GetLocalPlayer() ) return;
    if ( s_abaddonSkip.Active() ) { s_abaddonSkip.Stop(); return; }
    if ( AbaddonCampaignEnabled() && pilot->IsAlive() && !pilot->IsObserver() ) s_abaddonSkip.Start( pilot );
}
#endif
