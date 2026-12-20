#ifndef ABADDON_DEBUG_MENU_H
#define ABADDON_DEBUG_MENU_H

// Included by the single-player client in c_basehlplayer.cpp.
#include "ienginevgui.h"
#include "filesystem.h"
#include <vgui_controls/Button.h>
#include <vgui_controls/ComboBox.h>
#include <vgui_controls/Frame.h>
#include <vgui_controls/Label.h>
#include <vgui_controls/PHandle.h>
#include <vgui_controls/QueryBox.h>

namespace abaddon_debug_ui
{
static ConVar enabled( "abaddon_debug", "1", FCVAR_ARCHIVE, "Enable the local Abaddon campaign tools" );

// Only the named rows are chapter starts. The intervening maps allow a scene
// to be skipped without silently jumping an entire chapter or altering map I/O.
struct Map
{
    const char *name;
    const wchar_t *chapter;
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
    { "d3_breen_01", L"13   Тёмная энергия" }
};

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
    if ( index < 0 || index >= ARRAYSIZE(route) ) return false;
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
        SetTitle( L"Abaddon   /   Кампания Half-Life 2", false );
        SetSize( 472, 340 );
        SetSizeable( false );
        SetDeleteSelfOnClose( true );
        SetMenuButtonVisible( false );
        SetMinimizeButtonVisible( false );
        SetMaximizeButtonVisible( false );
        SetMouseInputEnabled( true );
        SetKeyBoardInputEnabled( true );

        m_toggle = ButtonAt( "ToggleDebug", L"Режим отладки", 16, 36, 216 );
        ButtonAt( "Close", L"Закрыть", 240, 36, 216 );
        m_chapters = new vgui::ComboBox( this, "Chapters", 8, false );
        m_chapters->SetBounds( 16, 80, 260, 28 );
        int selected = -1;
        for ( int i = 0; i < ARRAYSIZE(route); ++i )
        {
            if ( !route[i].chapter ) continue;
            KeyValuesAD data( "chapter" );
            data->SetInt( "index", i );
            const int item = m_chapters->AddItem( route[i].chapter, data );
            if ( selected < 0 || i <= m_current ) selected = item;
        }
        m_chapters->SilentActivateItem( selected );
        ButtonAt( "StartChapter", L"Начать главу", 284, 80, 172 );
        ButtonAt( "SkipDialogue", L"Пропустить диалог", 16, 114, 216 );
        ButtonAt( "NextMap", L"Следующая карта", 240, 114, 216 );
        ButtonAt( "Arsenal", L"Всё оружие и боезапас", 16, 148, 216 );
        ButtonAt( "Status", L"Полёт в консоли", 240, 148, 216 );
        ButtonAt( "Descent", L"Скорость Descent", 16, 192, 216 );
        ButtonAt( "Velocity", L"Скорость Terminal Velocity", 240, 192, 216 );
        ButtonAt( "Stabilize", L"Стабилизация", 16, 226, 216 );
        ButtonAt( "Chase", L"Камера", 240, 226, 216 );
        m_note = new vgui::Label( this, "Hint", L"" );
        m_note->SetBounds( 18, 262, 436, 60 );
        m_note->SetWrap( true );
        Refresh();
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
        if ( FStrEq( command, "StartChapter" ) )
        {
            KeyValues *data = m_chapters->GetActiveItemUserData();
            if ( data ) Confirm( data->GetInt( "index", -1 ) );
            return;
        }
        if ( FStrEq( command, "NextMap" ) )
        {
            if ( m_current >= 0 && CurrentMap() == m_current ) Confirm( m_current + 1 );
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
        if ( FStrEq( command, "SkipDialogue" ) && CurrentMap() >= 0 )
            engine->ClientCmd_Unrestricted( "d6_skip_scene\n" );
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
        m_chapters->SetEnabled( active );
        SetControlEnabled( "StartChapter", active );
        SetControlEnabled( "NextMap", active && m_current >= 0 && Installed( m_current + 1 ) );
        C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>( C_BasePlayer::GetLocalPlayer() );
        const bool inGame = pilot && engine->IsInGame() && !engine->IsLevelMainMenuBackground();
        const bool canEquip = inGame && m_current >= 0 && pilot->CanAbaddonFly();
        SetControlEnabled( "SkipDialogue", active && inGame && m_current >= 0 );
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
        else if ( !canEquip ) m_note->SetText( L"Оружие доступно в кампании HL2, когда вы управляете игроком." );
        else m_note->SetText( L"Переход на другую карту запускает её заново. Сохраните игру перед переходом." );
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
    vgui::Button *m_toggle;
    vgui::ComboBox *m_chapters;
    vgui::Label *m_note;
};
}

CON_COMMAND_F( abaddon_debug_menu, "Toggle the local Abaddon campaign panel", FCVAR_CLIENTCMD_CAN_EXECUTE )
{
    static vgui::DHANDLE<abaddon_debug_ui::CAbaddonDebugMenu> menu;
    if ( !enginevgui || engine->IsDrawingLoadingImage() ) return;
    if ( menu.Get() && menu->IsVisible() ) { menu->Close(); return; }
    menu = new abaddon_debug_ui::CAbaddonDebugMenu;
    menu->Activate();
}
#endif
