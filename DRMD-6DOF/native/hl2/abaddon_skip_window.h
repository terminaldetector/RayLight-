#ifndef ABADDON_SKIP_WINDOW_H
#define ABADDON_SKIP_WINDOW_H

namespace abaddon
{
// Map I/O can start the next VCD several ticks after the previous one ends.
// A camera release, by contrast, must give the player normal time immediately.
struct SkipWindow
{
    bool captured;
    float lastEvent, began;
    double deadline;
    int health;

    void Begin(bool locked, float simulation, double real, int hp)
    {
        captured = locked;
        lastEvent = began = simulation;
        deadline = real + 30.0;
        health = hp;
    }

    bool Continue(bool locked, bool acting, float simulation, double real, int hp)
    {
        if (hp < health || hp <= 0 || real >= deadline || simulation < began ||
            simulation - began >= 240.0f || (captured && !locked))
            return false;
        health = hp;
        if (locked) captured = true;
        if (locked || acting) lastEvent = simulation;
        return simulation - lastEvent < .45f;
    }
};
}
#endif
