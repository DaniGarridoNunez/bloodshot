// Writes down the words in a take. mac/words does it, a program of its own: the speech engine of macOS
// can hang for good, and only a process can be stopped for certain.
#import "capture.h"
#import <poll.h>

enum { FETCHING = 8, LISTENING = 9 };

// Seconds without a sign of life after which the helper is given up. The engine itself gives up after 30.
#ifndef GIVE_UP
#define GIVE_UP 45
#endif

// One run, from the call that asks for it until its file is in place.
@interface Hearing : NSObject {
@public
    NSString *folder, *language;
    _Atomic uint32_t phase;
    _Atomic float progress;
    _Atomic bool stop;
}
@end
@implementation Hearing
@end

static Hearing *hearing;

static NSString *const stuck = @"The speech engine of this Mac does not answer. Restarting the Mac usually helps.";

static void reach(Hearing *h, uint32_t phase, float share) {
    if (h->phase != phase) h->progress = 0;
    h->progress = fmaxf(h->progress, fminf(share, 1));
    h->phase = phase;
}

// Each of these returns why it failed, or nil when it was done or stopped.

static NSString *save(Hearing *h, NSData *words) {
    if (h->stop || [words writeToFile:[h->folder stringByAppendingPathComponent:@"words.json"] atomically:YES]) return nil;
    return [NSString stringWithFormat:@"The words could not be saved in “%@”.", h->folder.lastPathComponent];
}

// BLOODSHOT_WORDS: a file in place of the helper, at a pace that can be watched.
static NSString *stand_in(Hearing *h, const char *file) {
    for (uint32_t phase = FETCHING; phase <= LISTENING; phase++)
        for (int i = 0; i <= 10 && !h->stop; i++) {
            reach(h, phase, i / 10.f);
            usleep(50000);
        }
    NSData *words = [NSData dataWithContentsOfFile:@(file)];
    return words ? save(h, words) : stuck;
}

static NSString *run(Hearing *h) {
    NSBundle *app = NSBundle.mainBundle;
    NSString *tool = [app.bundlePath stringByAppendingPathComponent:@"Contents/Helpers/bloodshot-words"];
    if (![NSFileManager.defaultManager isExecutableFileAtPath:tool])
        tool = [app.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"bloodshot-words"];
    NSTask *task = NSTask.new;
    // The helper ends when its stdin closes, so it goes when Bloodshot goes, however that happens.
    NSPipe *leash = NSPipe.pipe, *said = NSPipe.pipe;
    task.executableURL = [NSURL fileURLWithPath:tool];
    task.arguments = @[[h->folder stringByAppendingPathComponent:@"screen.mov"], h->language];
    task.standardInput = leash;
    task.standardOutput = said;
    if (![task launchAndReturnError:NULL]) return @"A part of Bloodshot is missing. Install Bloodshot again.";

    int fd = said.fileHandleForReading.fileDescriptor;
    NSMutableData *text = NSMutableData.new;
    NSString *why = nil;
    NSData *words = nil;
    double last = host_now();
    while (!h->stop && !why && !words) {
        struct pollfd ready = {fd, POLLIN, 0};
        if (poll(&ready, 1, 50) <= 0) {
            if (host_now() - last > GIVE_UP)
                why = h->phase == FETCHING ? @"The language could not be downloaded. Check the internet connection." : stuck;
            continue;
        }
        char bytes[1 << 16];
        ssize_t n = read(fd, bytes, sizeof bytes);
        if (n <= 0) {
            why = @"The speech engine stopped before it was done. Try it again.";
            break;
        }
        last = host_now();
        [text appendBytes:bytes length:n];
        for (char *end; !why && !words && (end = memchr(text.bytes, '\n', text.length));) {
            const char *line = text.bytes;
            size_t size = end - line;
            if (!strncmp(line, "model ", 6)) reach(h, FETCHING, strtof(line + 6, NULL));
            else if (!strncmp(line, "listen ", 7)) reach(h, LISTENING, strtof(line + 7, NULL));
            else if (!strncmp(line, "words ", 6)) words = [NSData dataWithBytes:line + 6 length:size - 6];
            else if (!strncmp(line, "fail ", 5)) why = [[NSString alloc] initWithBytes:line + 5 length:size - 5 encoding:NSUTF8StringEncoding];
            [text replaceBytesInRange:NSMakeRange(0, size + 1) withBytes:NULL length:0];
        }
    }
    if (task.running) kill(task.processIdentifier, SIGKILL);
    [leash.fileHandleForWriting closeFile];
    return words ? save(h, words) : why;
}

void lens_hear(Bytes dir, size_t n, Bytes language, size_t m) {
    lens_hear_stop();
    Hearing *h = hearing = Hearing.new;
    h->folder = text(dir, n);
    h->language = text(language, m);
    h->phase = LISTENING;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const char *file = getenv("BLOODSHOT_WORDS");
        NSString *why = file ? stand_in(h, file) : run(h);
        if (h->stop) return;
        if (why) lens_fail(why.UTF8String);
        h->phase = why ? FAILED : DONE;
    });
}

void lens_hear_stop(void) {
    if (hearing) hearing->stop = true;
}

void lens_heard(Heard *out) {
    *out = (Heard){};
    if (hearing && !hearing->stop) *out = (Heard){.phase = hearing->phase, .progress = hearing->progress};
}
