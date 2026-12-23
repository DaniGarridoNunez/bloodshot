// The part of compose_test.m for the sound of clicks. The film itself is turned down.
static void clicks_heard(void) {
    Style s = bare();
    lens_style(&s);
    lay_music(@"", 1);
    // Half a second is cut out, and the end plays at twice the speed. One click is inside the cut.
    Cut cuts[] = { { 0, 2, 1 }, { 2.5, 4, 1 }, { 4, 6, 2 } };
    double at[] = { 0.5, 1, 1.05, 2.2, 3, 5 }, want[] = { 0.5, 1, 1.05, 2.5, 4 };
    lay(cuts, 3, 30, 0, NULL);
    lens_cut(cuts, 3, 0, 0);
    lens_clicks(at, 6);
    Export prores = little;
    prores.codec = PRORES;
    Job j;
    export_to(in_folder(@"clicks.mov"), prores, &j);
    NSData *all = sound_of(in_folder(@"clicks.mov"));
    const float *v = all.bytes;
    size_t n = all.length / sizeof *v;
    // Where it gets loud after 15 ms of near silence.
    NSMutableArray *found = [NSMutableArray array];
    float top = 0, between = 0;
    size_t loud = 0;
    for (size_t i = 0; i < n; i++) {
        top = fmaxf(top, fabsf(v[i]));
        // A mixer rings for a few samples on both sides of a sound.
        bool near = false;
        for (int k = 0; k < 5; k++) near |= i / 48000.0 > want[k] - 0.005 && i / 48000.0 < want[k] + 0.07;
        if (!near) between = fmaxf(between, fabsf(v[i]));
        if (fabsf(v[i]) < 0.02) continue;
        if (!loud || i - loud > 720) [found addObject:@(i / 48000.0)];
        loud = i;
    }
    double off = 0;
    for (NSUInteger k = 0; k < found.count && k < 5; k++) off = fmax(off, fabs([found[k] doubleValue] - want[k]));
    check(j.phase == DONE && found.count == 5 && off < 0.001, @"%zu clicks are heard where they are seen, at most %.2f ms off", (size_t)found.count, 1000 * off);
    // `sound_of` adds the two sides up, which is 3 dB.
    double peak = 20 * log10(top) - 3;
    check(fabs(peak + 16) < 0.5 && between < 1e-4, @"their peak is at %.1f dB, and between them nothing is, %.0f dB", peak, 20 * log10(between + 1e-9));

    lens_clicks(NULL, 0);
    export_to(in_folder(@"calm.mov"), prores, &j);
    all = sound_of(in_folder(@"calm.mov"));
    top = 0;
    for (size_t i = 0; i < all.length / sizeof *v; i++) top = fmaxf(top, fabsf(((const float *)all.bytes)[i]));
    check(top == 0, @"and none when they are off");
}
