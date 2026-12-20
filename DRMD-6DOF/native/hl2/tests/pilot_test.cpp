#include "../abaddon_pilot.h"
#include <cstdio>
#include <cmath>

using namespace abaddon;
namespace
{
int failures;
void Test(bool pass, const char *description)
{
    std::printf("%s | %s\n", pass ? "PASS" : "FAIL", description);
    if (!pass) ++failures;
}

// Reconstruct Source AngleVectors at the command boundary, independently
// of the quaternion used to integrate the client's input.
FlightBasis Axes(const Vec3& a)
{
    const double r = .017453292519943295;
    const double sp = std::sin(a.x*r), sy = std::sin(a.y*r), sr = std::sin(a.z*r);
    const double cp = std::cos(a.x*r), cy = std::cos(a.y*r), cr = std::cos(a.z*r);
    return FlightBasis{
        Vec3(cp*cy, cp*sy, -sp),
        Vec3(-sr*sp*cy+cr*sy, -sr*sp*sy-cr*cy, -sr*cp),
        Vec3(cr*sp*cy+sr*sy, cr*sp*sy-sr*cy, cr*cp)
    };
}
bool Same(const Vec3& a,const Vec3& b) { return (a-b).LengthSquared() < 1e-8f; }
bool Match(const FlightBasis& a, const FlightBasis& b)
{
    return Same(a.forward,b.forward) && Same(a.right,b.right) && Same(a.up,b.up);
}

float Dot(const Vec3& a, const Vec3& b) { return a.x*b.x + a.y*b.y + a.z*b.z; }

// Measure roll in the body's frame, including when world Euler roll wraps
// at +/-180 or is represented by yaw at an exact pole.
bool FullBanks(bool left, float pitch)
{
    PilotAttitude pilot;
    pilot.Reset(pitch, 31, 123);
    FlightBasis last = Axes(pilot.Angles());
    const Vec3 nose = last.forward;
    double swept = 0;
    for (int i = 0; i < 300; ++i)
    {
        pilot.Bank(BankInput(left, !left, 0, 0), 1.f/60);
        const FlightBasis next = Axes(pilot.Angles());
        if (!Same(next.forward, nose)) return false;
        const double step = std::atan2(Dot(next.up, last.right), Dot(next.up, last.up));
        if ((left ? -step : step) <= 0) return false;
        swept += step;
        last = next;
    }
    return std::fabs(swept) > 4 * 3.141592653589793;
}
}

int main()
{
    PilotAttitude pilot;
    Test(FullBanks(true, 36) && FullBanks(true, 90), "held Shift rolls left past two revolutions around the nose");
    Test(FullBanks(false, -36) && FullBanks(false, -90), "held F rolls right past two revolutions around the nose");
    Test(BankInput(true,true,0,0) == 0 && BankInput(true,false,1,0) == -1 &&
         BankInput(false,false,0,.5f) == .5f && BankInput(false,true,1,0) == 0,
         "opposing banks cancel and brackets keep their timing without stacking torque");
    for (int sign = -1; sign <= 1; sign += 2)
    {
        pilot.Reset(sign*89.f, 31, 0);
        bool crossed = true;
        for (int i = 1; i <= 150; ++i)
        {
            pilot.Look(sign*.022f, 0);
            crossed &= Match(Axes(pilot.Angles()), Axes(Vec3(sign*(89.f + i*.022f),31,0)));
        }
        Test(crossed, "150 slow mouse samples from 89 degrees cross the pole without reversing");
        pilot.Reset(0, 0, 0);
        bool loops = true;
        for (int i = 1; i <= 48000; ++i)
        {
            pilot.Look(sign*.015f, 0);
            if (i % 25 == 0) loops &= Match(Axes(pilot.Angles()), Axes(Vec3(i*sign*.015f,0,0)));
        }
        Test(loops, "two full loops keep forward, strafe and lift continuous");
        pilot.Reset(sign*90, 71, -38);
        Test(Match(Axes(pilot.Angles()),Axes(Vec3(sign*90,71,-38))), "exact vertical reset keeps local axes");
    }

    pilot.Reset(0, 0, 90);
    pilot.Look(0, 90);
    Test(Same(Axes(pilot.Angles()).forward,Vec3(0,0,1)), "yaw in a right bank steers upward");
    pilot.Reset(0,0,180);
    pilot.Look(90,0);
    Test(Same(Axes(pilot.Angles()).forward,Vec3(0,0,1)), "inverted pitch follows the pilot's local up");

    PilotAttitude low, high;
    for (int i=0; i<120; ++i) low.Bank(i<90 ? 1.f : 0.f, 1.f/30);
    for (int i=0; i<576; ++i) high.Bank(i<432 ? 1.f : 0.f, 1.f/144);
    Test(Match(Axes(low.Angles()),Axes(high.Angles())) && low.Angles().z>164 && low.Angles().z<165,
         "a bank through 360 and inertial release agree at 30 and 144 Hz");
    pilot.Reset(12,65,123);
    for (int i=0;i<120;++i) pilot.Bank(0,1.f/60);
    Test(Match(Axes(pilot.Angles()),Axes(Vec3(12,65,123))), "hands off preserves inverted attitude");
    pilot.Level();
    for (int i=0;i<120;++i) pilot.Bank(0,1.f/60);
    Test(Match(Axes(pilot.Angles()),Axes(Vec3(12,65,0))), "level command rights wings without changing aim");
    pilot.Reset(0, 0, 0);
    pilot.Bank(-1,.1f);
    pilot.Reset(0, 31, 74);
    pilot.Bank(0,.1f);
    Test(Match(Axes(pilot.Angles()),Axes(Vec3(0,31,74))), "portal or restore cancels residual bank velocity");
    return failures ? 1 : 0;
}
