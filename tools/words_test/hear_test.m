// Checks lens/mac/words.m against helpers that behave, fail, hang, die and never stop talking. They are
// shell scripts, written beside this program where a bare Vial looks for `vial-words`.
//   hear_test done | fails | stops | stand_in   runs those checks
//   hear_test run <take>                        runs the helper that is there until it is over
#import "capture.h"
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>

enum { FETCHING = 8, LISTENING = 9 };

static NSString *why;
void lens_fail(const char *text) { @synchronized(NSApp) { why = @(text); } }
double host_now(void) { return CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())); }

static NSString *const stuck = @"The speech engine of this Mac does not answer. Restarting the Mac usually helps.";
static NSString *here, *take;
static int bad;

static void check(bool ok, NSString *what) {
    printf("%s  %s\n", ok ? "ok" : "BAD", what.UTF8String);
    bad += !ok;
}

static void helper(NSString *body) {
    NSString *tool = [here stringByAppendingPathComponent:@"vial-words"];
    [NSFileManager.defaultManager removeItemAtPath:tool error:NULL];
    if (!body) return;
    [[@"#!/bin/sh\n" stringByAppendingString:body] writeToFile:tool atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    chmod(tool.fileSystemRepresentation, 0755);
}

static NSString *file(void) { return [take stringByAppendingPathComponent:@"words.json"]; }
static NSString *words(void) { return [NSString stringWithContentsOfFile:file() encoding:NSUTF8StringEncoding error:NULL]; }
static void hear(NSString *dir) { lens_hear((Bytes)dir.UTF8String, strlen(dir.UTF8String), (Bytes)"en-US", 5); }
static Heard now(void) { Heard h; lens_heard(&h); return h; }

// Waits until it is over. Returns the phases on the way, like "9 8 9 5".
static NSString *watch(double most) {
    NSMutableString *way = NSMutableString.new;
    uint32_t last = 0;
    float share = 0;
    for (double end = host_now() + most; host_now() < end; usleep(2000)) {
        Heard h = now();
        if (h.phase != last) [way appendFormat:way.length ? @" %u" : @"%u", h.phase], share = 0;
        if (h.progress < share || h.progress > 1) [way appendString:@" (progress ran backwards)"];
        last = h.phase, share = h.progress;
        if (last == IDLE || last == DONE || last == FAILED) return way;
    }
    return [way stringByAppendingString:@" and never ended"];
}

// True once no child is left, neither running nor dead and not yet buried.
static bool alone(double most) {
    for (double end = host_now() + most; host_now() < end; usleep(5000)) {
        siginfo_t s;
        if (waitid(P_ALL, 0, &s, WEXITED | WNOHANG | WNOWAIT) == -1 && errno == ECHILD) return true;
    }
    return false;
}

static void fails(NSString *what, NSString *body, NSString *reason, double least, double most) {
    helper(body);
    [@"old" writeToFile:file() atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    why = nil;
    double from = host_now();
    hear(take);
    NSString *way = watch(most);
    double took = host_now() - from;
    bool ok = [way hasSuffix:[NSString stringWithFormat:@"%u", FAILED]] && [why isEqual:reason] && took >= least && [words() isEqual:@"old"] && alone(1);
    check(ok, ok ? [NSString stringWithFormat:@"%@: \"%@\" after %.2f s", what, why, took]
                 : [NSString stringWithFormat:@"%@: way %@, reason %@, %.2f s, file %@, alone %d", what, way, why, took, words(), alone(0.1)]);
}

static void done(void) {
    helper(@"echo model 0; sleep .1; echo model 0.7; sleep .1; echo listen 0; sleep .1; echo listen 0.5; sleep .05; echo listen 0.4; sleep .1\n"
            "echo \"words {\\\"language\\\":\\\"$2\\\",\\\"words\\\":[]}\"; [ \"$1\" = \"$(dirname \"$0\")/Größe \\\"1\\\".vial/screen.mov\" ] || rm \"$0\"");
    hear(take);
    check(now().phase == LISTENING, @"it has begun as soon as it is asked for");
    NSString *way = watch(5);
    check([way hasSuffix:@"8 9 5"] && [words() isEqual:@"{\"language\":\"en-US\",\"words\":[]}"], [@"gets the model, listens, is done: " stringByAppendingString:way]);
    check(alone(1), @"and leaves no process behind");
    check([NSFileManager.defaultManager fileExistsAtPath:[here stringByAppendingPathComponent:@"vial-words"]], @"the helper got the movie of the take");

    helper(@"printf 'words '; head -c 3000000 /dev/zero | tr '\\0' x; echo");
    hear(take);
    way = watch(10);
    check([way hasSuffix:@"5"] && words().length == 3000000, [NSString stringWithFormat:@"three megabytes of words arrive whole (%lu)", words().length]);

    helper(@"for i in 1 2 3 4 5 6; do sleep .4; echo listen 0.$i; done; echo 'words {}'");
    hear(take);
    check([watch(5) hasSuffix:@"5"], [NSString stringWithFormat:@"a slow one is waited for as long as it says something, %d s between two signs", PATIENCE]);
}

static void fail(void) {
    fails(@"it says why it fails", @"echo model 0; echo 'fail This recording has no sound.'", @"This recording has no sound.", 0, 1);
    fails(@"it hangs", @"echo listen 0.2; exec sleep 60", stuck, PATIENCE, PATIENCE + 1);
    fails(@"it hangs and will not be told to end", @"trap '' TERM INT HUP; while :; do sleep 1; done", stuck, PATIENCE, PATIENCE + 1);
    fails(@"the download hangs", @"echo model 0.2; exec sleep 60", @"The language could not be downloaded. Check the internet connection.", PATIENCE, PATIENCE + 1);
    fails(@"it dies", @"echo listen 0.5; kill -SEGV $$", @"The speech engine stopped before it was done. Try it again.", 0, 1);
    fails(@"it dies within the words", @"printf 'words {\"language\"'", @"The speech engine stopped before it was done. Try it again.", 0, 1);
    fails(@"it is not there", nil, @"A part of Vial is missing. Install Vial again.", 0, 1);

    helper(@"echo 'words {}'");
    hear([here stringByAppendingPathComponent:@"gone.vial"]);
    NSString *way = watch(2);
    check([way hasSuffix:@"6"] && [why isEqual:@"The words could not be saved in “gone.vial”."], [@"a folder that is gone: " stringByAppendingString:why ?: way]);
}

static void stops(void) {
    // Stopped at every moment of its short life.
    helper(@"echo model 0.5; echo listen 0.5; sleep .02; echo 'words new'; exec sleep 60");
    int idle = 0, old = 0, new = 0;
    for (int i = 0; i < 60; i++) {
        [@"old" writeToFile:file() atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        hear(take);
        usleep(i * 1500);
        lens_hear_stop();
        idle += now().phase == IDLE;
        old += [words() isEqual:@"old"], new += [words() isEqual:@"new"];
    }
    check(idle == 60 && old && new && old + new == 60, [NSString stringWithFormat:@"stopped at 60 moments, it is idle at once and the file is the old one (%d) or the new one (%d)", old, new]);
    check(alone(1), @"and every one of the 60 processes is gone");

    helper(@"echo listen 0.5; exec sleep 60");
    hear(take);
    usleep(100000);
    helper(@"echo 'words second'");
    hear(take);
    NSString *way = watch(2);
    usleep(200000);
    check([way hasSuffix:@"5"] && now().phase == DONE && [words() isEqual:@"second"] && alone(1), @"a second run takes the place of the first");
}

static void stand_in(void) {
    NSString *json = [here stringByAppendingPathComponent:@"stand_in.json"];
    [@"{\"words\":[]}" writeToFile:json atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    setenv("VIAL_WORDS", json.fileSystemRepresentation, 1);
    hear(take);
    NSString *way = watch(5);
    check([way hasSuffix:@"8 9 5"] && [words() isEqual:@"{\"words\":[]}"], [@"VIAL_WORDS goes the same way: " stringByAppendingString:way]);
    setenv("VIAL_WORDS", "/nowhere", 1);
    hear(take);
    way = watch(5);
    check([way hasSuffix:@"8 9 6"] && [why isEqual:stuck], @"and fails like a stuck engine without its file");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        here = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
        if (argc == 3) {
            hear(@(argv[2]));
            NSString *way = watch(60);
            printf("%s %s\n", way.UTF8String, why.UTF8String ?: "");
            return 0;
        }
        take = [here stringByAppendingPathComponent:@"Größe \"1\".vial"];
        [NSFileManager.defaultManager createDirectoryAtPath:take withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *group = @(argv[1]);
        if ([group isEqual:@"done"]) done();
        else if ([group isEqual:@"fails"]) fail();
        else if ([group isEqual:@"stops"]) stops();
        else stand_in();
    }
    return bad != 0;
}
