#ifndef ABADDON_FLIGHT_INPUT_H
#define ABADDON_FLIGHT_INPUT_H

#include "c_basehlplayer.h"
#include "abaddon_pilot.h"

// Defined once in in_main.cpp. The client input, camera and user command all
// read the same orientation. The server receives standard CUserCmd angles.
namespace abaddon
{
class FlightInput
{
    CHandle<C_BaseHLPlayer> owner;
    PilotAttitude body;
    QAngle lastView;
    int tick;
    bool active;
public:
    FlightInput() : tick(0), active(false) { lastView.Init(); }

    bool Begin(const QAngle &view, bool usingEntity)
    {
        C_BaseHLPlayer *pilot = dynamic_cast<C_BaseHLPlayer *>(C_BasePlayer::GetLocalPlayer());
        if (!pilot || usingEntity || !pilot->IsAbaddonFlightEnabled() || !pilot->CanAbaddonFly())
        {
            active = false;
            return false;
        }
        // Portals and restore can set the engine view between commands. Compare
        // against the engine's readback, not against our own unquantized angles.
        if (!active || owner.Get() != pilot || gpGlobals->tickcount < tick ||
            fabsf(AngleDiff(view.x, lastView.x)) > .01f ||
            fabsf(AngleDiff(view.y, lastView.y)) > .01f ||
            fabsf(AngleDiff(view.z, lastView.z)) > .01f)
            body.Reset(view.x, view.y, view.z);
        owner = pilot;
        tick = gpGlobals->tickcount;
        active = true;
        lastView = view;
        return true;
    }

    bool Active() const { return active && owner && owner->IsAbaddonFlightEnabled() && owner->CanAbaddonFly(); }
    void Stop() { active = false; }
    void Level() { if (Active()) body.Level(); }
    void Bank(float input, float seconds) { body.Bank(input, seconds); }
    void Look(float pitch, float yaw) { body.Look(pitch, yaw); }
    void Read(QAngle &result) const
    {
        const Vec3 a = body.Angles();
        result.Init(a.x, a.y, a.z);
    }
    void Publish(QAngle &result)
    {
        Read(result);
        engine->SetViewAngles(result);
        engine->GetViewAngles(lastView);
    }
};

extern FlightInput pilotInput;

inline void ApplyPilotView(QAngle &angles)
{
    if (pilotInput.Active()) pilotInput.Read(angles);
}
}
#endif
