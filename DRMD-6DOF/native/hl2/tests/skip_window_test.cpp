#include "../abaddon_skip_window.h"
#include <cassert>
#include <cstdio>

int main()
{
    abaddon::SkipWindow watch;
    watch.Begin(true, 10, 100, 100);
    assert(watch.Continue(true, false, 20, 101, 100));
    assert(!watch.Continue(false, true, 21, 101.1, 100)); // camera gave control back
    watch.Begin(false, 10, 100, 100);
    assert(watch.Continue(false, false, 10.3f, 100.1, 100));
    assert(watch.Continue(false, true, 10.4f, 100.2, 100));
    assert(!watch.Continue(false, false, 11, 100.3, 100));
    watch.Begin(false, 10, 100, 100);
    assert(watch.Continue(true, false, 11, 101, 100));
    assert(!watch.Continue(false, true, 12, 102, 100));
    watch.Begin(true, 10, 100, 100);
    assert(!watch.Continue(true, true, 12, 101, 99));
    assert(!watch.Continue(true, true, 9, 101, 100));
    assert(!watch.Continue(true, true, 250, 122, 100));
    assert(!watch.Continue(true, true, 70, 130, 100));
    std::puts("PASS | cinematic handoff, chained scenes, damage, restore and time limits");
}
