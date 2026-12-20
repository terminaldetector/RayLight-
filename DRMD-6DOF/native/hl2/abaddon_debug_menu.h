#ifndef ABADDON_DEBUG_MENU_H
#define ABADDON_DEBUG_MENU_H

// Included by the single-player client in c_basehlplayer.cpp.
#include "ienginevgui.h"
#include "filesystem.h"
#include "igamesystem.h"
#include <vgui/ILocalize.h>
#include <vgui/ISurface.h>
#include <vgui_controls/Button.h>
#include <vgui_controls/ComboBox.h>
#include <vgui_controls/Frame.h>
#include <vgui_controls/Label.h>
#include <vgui_controls/PHandle.h>
#include <vgui_controls/QueryBox.h>

namespace abaddon_debug_ui
{
static ConVar enabled( "abaddon_debug", "1", FCVAR_ARCHIVE, "Enable the local Abaddon campaign tools" );
static ConVar skipping( "d6_skipping_scene", "0", FCVAR_REPLICATED, "The server is advancing a campaign cutscene" );

// Scripted cameras can suppress the player's entire HUD. Draw on the client's
// tools layer instead and leave all input (including F4) with the engine.
class CSceneSkipPanel : public vgui::Label
{
public:
    CSceneSkipPanel() : vgui::Label( NULL, "AbaddonSceneSkip", L"Пропуск катсцены…    F4 · отмена" )
    {
        SetParent( enginevgui->GetPanel( PANEL_CLIENTDLL_TOOLS ) );
        SetMouseInputEnabled( false );
        SetKeyBoardInputEnabled( false );
        SetContentAlignment( vgui::Label::a_center );
        SetZPos( 100 );
    }

    virtual void ApplySchemeSettings( vgui::IScheme *scheme )
    {
        vgui::Label::ApplySchemeSettings( scheme );
        SetPaintBackgroundEnabled( true );
        SetBgColor( Color( 8, 15, 20, 255 ) );
        SetFgColor( Color( 155, 229, 244, 255 ) );
    }
};

class CSceneSkipDisplay : public CAutoGameSystemPerFrame
{
    vgui::DHANDLE<CSceneSkipPanel> m_panel;
public:
    CSceneSkipDisplay() : CAutoGameSystemPerFrame( "AbaddonSceneSkip" ) {}

    virtual void Update( float )
    {
        if ( !skipping.GetBool() || !enginevgui || !engine->IsInGame() ||
             engine->IsDrawingLoadingImage() || engine->IsLevelMainMenuBackground() )
        {
            HidePanel();
            return;
        }
        if ( !m_panel.Get() ) m_panel = new CSceneSkipPanel;
        int wide, tall;
        vgui::surface()->GetScreenSize( wide, tall );
        if ( m_panel->GetWide() != wide || m_panel->GetTall() != tall )
            m_panel->SetBounds( 0, 0, wide, tall );
    }

    virtual void LevelShutdownPreEntity() { HidePanel(); }
    virtual void Shutdown() { HidePanel(); }

private:
    void HidePanel()
    {
        if ( !m_panel.Get() ) return;
        m_panel->SetVisible( false );
        m_panel->MarkForDeletion();
        m_panel = NULL;
    }
};
static CSceneSkipDisplay skipDisplay;

// The named entries match chapter*.cfg. The other maps let F4 select the
// current chapter (including mid-chapter saves) without changing the level.
struct Map
{
    const char *name;
    const wchar_t *chapter;
    const char *titleToken;
};
static const Map route[] = {
    { "d1_trainstation_01", L"01   Прибытие" },
    { "d1_trainstation_02" }, { "d1_trainstation_03" }, { "d1_trainstation_04" },
    { "d1_trainstation_05", L"02   Великий день" }, { "d1_trainstation_06" },
    { "d1_canals_01", L"03   Через каналы" },
    { "d1_canals_01a" }, { "d1_canals_02" }, { "d1_canals_03" }, { "d1_canals_05" },
    { "d1_canals_06", L"04   Водная преграда" },
    { "d1_canals_07" }, { "d1_canals_08" }, { "d1_canals_09" }, { "d1_canals_10" },
    { "d1_canals_11" }, { "d1_canals_12" }, { "d1_canals_13" },
    { "d1_eli_01", L"05   Восточная Чёрная Меза" }, { "d1_eli_02" },
    { "d1_town_01", L"06   Рейвенхольм" },
    { "d1_town_01a" }, { "d1_town_02" }, { "d1_town_03" }, { "d1_town_02a" },
    { "d1_town_04" }, { "d1_town_05" },
    { "d2_coast_01", L"07   Шоссе 17" },
    { "d2_coast_03" }, { "d2_coast_04" }, { "d2_coast_05" }, { "d2_coast_07" }, { "d2_coast_08" },
    { "d2_coast_09", L"08   Песчаные ловушки" },
    { "d2_coast_10" }, { "d2_coast_11" }, { "d2_coast_12" },
    { "d2_prison_01", L"09   Нова Проспект" },
    { "d2_prison_02" }, { "d2_prison_03" }, { "d2_prison_04" }, { "d2_prison_05" },
    { "d2_prison_06", L"09а  Запутанность" }, { "d2_prison_07" }, { "d2_prison_08" },
    { "d3_c17_01", L"10   Нарушитель номер один" },
    { "d3_c17_02" }, { "d3_c17_03" }, { "d3_c17_04" }, { "d3_c17_05" },
    { "d3_c17_06a" }, { "d3_c17_06b" }, { "d3_c17_07" }, { "d3_c17_08" },
    { "d3_c17_09", L"11   За Фрименом!" },
    { "d3_c17_10a" }, { "d3_c17_10b" }, { "d3_c17_11" }, { "d3_c17_12" },
    { "d3_c17_12b" }, { "d3_c17_13" },
    { "d3_citadel_01", L"12   Наши благодетели" },
    { "d3_citadel_02" }, { "d3_citadel_03" }, { "d3_citadel_04" }, { "d3_citadel_05" },
    { "d3_breen_01", L"13   Тёмная энергия" },

    { "ep1_citadel_00", L"Чрезвычайная тревога", "episodic_Chapter1_Title" },
    { "ep1_citadel_01" }, { "ep1_citadel_02" }, { "ep1_citadel_02b" },
    { "ep1_citadel_03", L"Прямое вмешательство", "episodic_Chapter2_Title" },
    { "ep1_citadel_04" },
    { "ep1_c17_00", L"На дне", "episodic_Chapter3_Title" }, { "ep1_c17_00a" },
    { "ep1_c17_01", L"Побег из города", "episodic_Chapter4_Title" },
    { "ep1_c17_02" }, { "ep1_c17_02b" },
    { "ep1_c17_05", L"Исход 17", "episodic_Chapter5_Title" }, { "ep1_c17_06" },

    { "ep2_outland_01", L"В Белую Рощу", "ep2_Chapter1_Title" }, { "ep2_outland_01a" },
    { "ep2_outland_02", L"Кольцо Ворт", "ep2_Chapter2_Title" },
    { "ep2_outland_03" }, { "ep2_outland_04" },
    { "ep2_outland_05", L"Мост Фримена", "ep2_Chapter3_Title" }, { "ep2_outland_06" },
    { "ep2_outland_06a", L"На переднем сиденье", "ep2_Chapter4_Title" },
    { "ep2_outland_07" }, { "ep2_outland_08" },
    { "ep2_outland_09", L"Под радаром", "ep2_Chapter5_Title" },
    { "ep2_outland_10" }, { "ep2_outland_10a" },
    { "ep2_outland_11", L"Наш общий недруг", "ep2_Chapter6_Title" },
    { "ep2_outland_11a" }, { "ep2_outland_12" },
    { "ep2_outland_12a", L"Т минус один", "ep2_Chapter7_Title" }
};

enum Campaign { MainGame, EpisodeOne, EpisodeTwo, CampaignCount };

static Campaign CampaignFor( int index )
{
    if ( index >= 0 && index < ARRAYSIZE(route) )
    {
        if ( !V_strnicmp( route[index].name, "ep1_", 4 ) ) return EpisodeOne;
        if ( !V_strnicmp( route[index].name, "ep2_", 4 ) ) return EpisodeTwo;
    }
    return MainGame;
}

static int CurrentMap()
{
    if ( !engine->IsInGame() || engine->IsLevelMainMenuBackground() || engine->IsPlayingDemo() )
        return -1;
    char map[MAX_PATH];
    V_FileBase( engine->GetLevelName(), map, sizeof(map) );
    for ( int i = 0; i < ARRAYSIZE(route); ++i )
        if ( !V_stricmp( route[i].name, map ) ) return i;
    return -1;
}

static bool Installed( int index )
{
    if ( index < 0 || index >= ARRAYSIZE(route) || !route[index].chapter ) return false;
#ifndef HL2_EPISODIC
    if ( CampaignFor( index ) != MainGame ) return false;
#endif
    char path[80];
    V_snprintf( path, sizeof(path), "maps/%s.bsp", route[index].name );
    return filesystem->FileExists( path, "GAME" );
}

class CAbaddonDebugMenu : public vgui::Frame
{
    DECLARE_CLASS_SIMPLE( CAbaddonDebugMenu, vgui::Frame );
public:
    CAbaddonDebugMenu() : BaseClass( NULL, "AbaddonDebugMenu", false ),
        m_current( CurrentMap() ), m_pending( -1 )
    {
        SetParent( enginevgui->GetPanel( enginevgui->IsGameUIVisible() ? PANEL_GAMEUIDLL : PANEL_CLIENTDLL ) );
        SetTitle( L"Abaddon   /   Кампании", false );
        SetSize( 520, 368 );
        SetSizeable( false );
        SetDeleteSelfOnClose( true );
        SetMenuButtonVisible( false );
        SetMinimizeButtonVisible( false );
        SetMaximizeButtonVisible( false );
        SetMouseInputEnabled( true );
        SetKeyBoardInputEnabled( true );

        m_toggle = ButtonAt( "ToggleDebug", L"Режим отладки", 16, 36, 240 );
        ButtonAt( "Close", L"Закрыть", 264, 36, 240 );
        m_tabs[MainGame] = ButtonAt( "MainGame", L"Half-Life 2", 16, 74, 158 );
        m_tabs[EpisodeOne] = ButtonAt( "EpisodeOne", L"Episode One", 181, 74, 158 );
        m_tabs[EpisodeTwo] = ButtonAt( "EpisodeTwo", L"Episode Two", 346, 74, 158 );
        m_chapters = new vgui::ComboBox( this, "Chapters", 8, false );
        m_chapters->SetBounds( 16, 108, 323, 28 );
        m_chapters->AddActionSignalTarget( this );
        ButtonAt( "StartChapter", L"Начать главу", 346, 108, 158 );
        ButtonAt( "SkipScene", L"Пропустить катсцену", 16, 146, 240 );
        ButtonAt( "Status", L"Полёт в консоли", 264, 146, 240 );
        ButtonAt( "CampaignPair", L"Портальная + Abaddon", 16, 180, 240 );
        ButtonAt( "Arsenal", L"Всё оружие и боезапас", 264, 180, 240 );
        ButtonAt( "Descent", L"Скорость Descent", 16, 218, 240 );
        ButtonAt( "Velocity", L"Скорость Terminal Velocity", 264, 218, 240 );
        ButtonAt( "Stabilize", L"Стабилизация", 16, 252, 240 );
        ButtonAt( "Chase", L"Камера", 264, 252, 240 );
        m_note = new vgui::Label( this, "Hint", L"" );
        m_note->SetBounds( 18, 286, 484, 66 );
        m_note->SetWrap( true );
        SelectCampaign( CampaignFor( m_current ) );
        MoveToCenterOfScreen();
    }

    void OnKeyCodeTyped( vgui::KeyCode code )
    {
        if ( code == KEY_F4 || code == KEY_ESCAPE ) Close();
        else BaseClass::OnKeyCodeTyped( code );
    }

    void OnCommand( const char *command )
    {
        if ( FStrEq( command, "Close" ) ) { Close(); return; }
        if ( FStrEq( command, "ToggleDebug" ) )
        {
            enabled.SetValue( !enabled.GetBool() );
            Refresh();
            return;
        }
        if ( !enabled.GetBool() ) return;
        if ( FStrEq( command, "MainGame" ) ) { SelectCampaign( MainGame ); return; }
        if ( FStrEq( command, "EpisodeOne" ) ) { SelectCampaign( EpisodeOne ); return; }
        if ( FStrEq( command, "EpisodeTwo" ) ) { SelectCampaign( EpisodeTwo ); return; }
        if ( FStrEq( command, "StartChapter" ) )
        {
            Confirm( SelectedChapter() );
            return;
        }
        if ( FStrEq( command, "LoadMap" ) )
        {
            if ( !Installed( m_pending ) || m_current != CurrentMap() ) { Close(); return; }
            char load[80];
            V_snprintf( load, sizeof(load), "map %s\n", route[m_pending].name );
            engine->ClientCmd_Unrestricted( load );
            Close();
            return;
        }
        if ( FStrEq( command, "SkipScene" ) && m_current >= 0 && CurrentMap() == m_current )
            engine->ClientCmd_Unrestricted( "d6_skip_scene\n" );
        else if ( FStrEq( command, "CampaignPair" ) && CurrentMap() >= 0 )
            engine->ClientCmd_Unrestricted( "d6_campaign_pair\n" );
        else if ( FStrEq( command, "Arsenal" ) && CurrentMap() >= 0 )
            engine->ClientCmd_Unrestricted( "d6_campaign_arsenal\n" );
        else if ( FStrEq( command, "Status" ) )
            engine->ClientCmd_Unrestricted( "abaddon_flight_status\nshowconsole\n" );
        else if ( FStrEq( command, "Descent" ) )
            engine->ClientCmd_Unrestricted( "abaddon_flight_profile 0\n" );
        else if ( FStrEq( command, "Velocity" ) )
            engine->ClientCmd_Unrestricted( "abaddon_flight_profile 1\n" );
        else if ( FStrEq( command, "Stabilize" ) )
            engine->ClientCmd_Unrestricted( "toggle abaddon_stabilize 0 1\n" );
        else if ( FStrEq( command, "Chase" ) )
            engine->ClientCmd_Unrestricted( "toggle abaddon_chase 0 1\n" );
        else { BaseClass::OnCommand( command ); return; }
        Close();
    }

private:
    MESSAGE_FUNC( OnChapterChanged, "TextChanged" ) { Refresh(); }

    void SelectCampaign( Campaign campaign )
    {
        m_pending = -1;
        m_campaign = campaign;
        m_chapters->RemoveAll();
        int selected = -1, number = 0;
        for ( int i = 0; i < ARRAYSIZE(route); ++i )
        {
            if ( !route[i].chapter || CampaignFor( i ) != campaign ) continue;
            const wchar_t *title = route[i].chapter;
            wchar_t label[128];
            if ( route[i].titleToken )
            {
                const wchar_t *local = g_pVGuiLocalize->Find( route[i].titleToken );
                V_snwprintf( label, ARRAYSIZE(label), L"%02d   %ls", ++number, local && *local ? local : title );
                title = label;
            }
            KeyValuesAD data( "chapter" );
            data->SetInt( "index", i );
            const int item = m_chapters->AddItem( title, data );
            if ( selected < 0 || ( CampaignFor( m_current ) == campaign && i <= m_current ) ) selected = item;
        }
        if ( selected >= 0 ) m_chapters->SilentActivateItem( selected );
        Refresh();
    }

    int SelectedChapter() const
    {
        KeyValues *data = m_chapters->GetActiveItemUserData();
        return data ? data->GetInt( "index", -1 ) : -1;
    }

    vgui::Button *ButtonAt( const char *id, const wchar_t *label, int x, int y, int width )
    {
        vgui::Button *button = new vgui::Button( this, id, label, this, id );
        button->SetBounds( x, y, width, 28 );
        button->SetContentAlignment( vgui::Label::a_center );
        return button;
    }

    void Refresh()
    {
        const bool active = enabled.GetBool();
        m_toggle->SetText( active ? L"Отладка включена" : L"Отладка отключена" );
        for ( int i = 0; i < CampaignCount; ++i )
        {
            m_tabs[i]->SetEnabled( active );
            m_tabs[i]->ForceDepressed( m_campaign == i );
        }
        m_chapters->SetEnabled( active );
        const bool available = Installed( SelectedChapter() );
        SetControlEnabled( "StartChapter", active && available );
        C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>( C_BasePlayer::GetLocalPlayer() );
        const bool inGame = pilot && engine->IsInGame() && !engine->IsLevelMainMenuBackground();
        const bool canEquip = inGame && m_current >= 0 && pilot->CanAbaddonFly();
        SetControlEnabled( "SkipScene", active && inGame && m_current >= 0 );
        SetControlEnabled( "CampaignPair", active && canEquip );
        SetControlEnabled( "Arsenal", active && canEquip );
        SetControlEnabled( "Status", active && inGame );
        SetControlEnabled( "Descent", active );
        SetControlEnabled( "Velocity", active );
        SetControlEnabled( "Stabilize", active );
        SetControlEnabled( "Chase", active );
        ConVarRef profile( "abaddon_flight_profile", true );
        SetControlString( "Descent", profile.GetInt() == 0 ? L"Descent  (выбран)" : L"Descent" );
        SetControlString( "Velocity", profile.GetInt() == 1 ? L"Terminal Velocity  (выбран)" : L"Terminal Velocity" );
        ConVarRef stabilizer( "abaddon_stabilize", true ), chase( "abaddon_chase", true );
        SetControlString( "Stabilize", stabilizer.GetBool() ? L"Стабилизация включена" : L"Стабилизация отключена" );
        SetControlString( "Chase", chase.GetBool() ? L"Камера за корпусом" : L"Камера из кабины" );
        if ( !active ) m_note->SetText( L"Нажмите «Отладка отключена», чтобы вернуть инструменты." );
#ifndef HL2_EPISODIC
        else if ( m_campaign != MainGame ) m_note->SetText( L"Для эпизодов нужна сборка Abaddon с поддержкой Episode One и Episode Two." );
#endif
        else if ( !available ) m_note->SetText( m_campaign == EpisodeOne
            ? L"Карта недоступна. Проверьте установку Episode One в папке episodic."
            : m_campaign == EpisodeTwo ? L"Карта недоступна. Проверьте установку Episode Two в папке ep2."
            : L"Карта недоступна. Проверьте установку Half-Life 2 в папке hl2." );
        else if ( !canEquip ) m_note->SetText( L"Оружие доступно, когда игра вернёт управление. Для пропуска сцены нажмите «Пропустить катсцену»." );
        else m_note->SetText( L"Пропуск катсцены оставляет вас на текущей карте. Перед началом другой главы сохраните игру." );
    }

    void Confirm( int index )
    {
        if ( !Installed( index ) )
        {
            m_note->SetText( L"Файл карты отсутствует. Проверьте папку установленной Half-Life 2." );
            return;
        }
        m_pending = index;
        wchar_t name[64], message[300];
        V_UTF8ToUnicode( route[index].name, name, sizeof(name) );
        V_snwprintf( message, ARRAYSIZE(message),
            L"Открыть %ls с начала?\nТекущий инвентарь и несохранённый прогресс\nне переносятся на новую карту.", name );
        vgui::QueryBox *query = new vgui::QueryBox( L"Переход на карту", message, this );
        query->SetOKButtonText( L"Перейти" );
        query->SetCancelButtonText( L"Отмена" );
        query->SetOKCommand( new KeyValues( "Command", "command", "LoadMap" ) );
        query->AddActionSignalTarget( this );
        query->DoModal( this );
    }

    int m_current, m_pending;
    Campaign m_campaign;
    vgui::Button *m_tabs[CampaignCount];
    vgui::Button *m_toggle;
    vgui::ComboBox *m_chapters;
    vgui::Label *m_note;
};
}

CON_COMMAND_F( abaddon_debug_menu, "Toggle the local Abaddon campaign panel", FCVAR_CLIENTCMD_CAN_EXECUTE )
{
    static vgui::DHANDLE<abaddon_debug_ui::CAbaddonDebugMenu> menu;
    if ( !enginevgui || engine->IsDrawingLoadingImage() ) return;
    if ( abaddon_debug_ui::skipping.GetBool() )
    {
        engine->ClientCmd_Unrestricted( "d6_skip_scene\n" );
        return;
    }
    if ( menu.Get() && menu->IsVisible() ) { menu->Close(); return; }
    menu = new abaddon_debug_ui::CAbaddonDebugMenu;
    menu->Activate();
}
#endif
