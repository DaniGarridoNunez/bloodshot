// The share sheet of the system.
#import "capture.h"

void lens_share(Bytes path, size_t n) {
    // Nobody is there to close it.
    if (getenv("BLOODSHOT_DRIVE")) return;
    // The sheet closes when nobody holds its picker.
    static NSSharingServicePicker *picker;
    NSWindow *window = NSApp.orderedWindows.firstObject;
    NSView *view = window.contentView;
    NSPoint at = [view convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil];
    // Asked for with a key, the pointer can be anywhere.
    if (!NSPointInRect(at, view.bounds)) at = (NSPoint){NSMidX(view.bounds), NSMidY(view.bounds)};
    picker = [[NSSharingServicePicker alloc] initWithItems:@[[NSURL fileURLWithPath:text(path, n)]]];
    [picker showRelativeToRect:(NSRect){at, {1, 1}} ofView:view preferredEdge:NSRectEdgeMinY];
}
