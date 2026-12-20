#import "Log.h"
#import <fcntl.h>
#import <signal.h>
#import <unistd.h>

/* ~/Library/Logs/Mkeys.log: startup steps and crashes. Tells a crash apart from a launch Gatekeeper blocked. */
static int gLogFd = -1;

void logLine(NSString *t) {
    if (gLogFd < 0) return;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSData *d = [[NSString stringWithFormat:@"%@  %@\n", [f stringFromDate:NSDate.date], t]
        dataUsingEncoding:NSUTF8StringEncoding];
    write(gLogFd, d.bytes, d.length);
}

static void onSignal(int sig) {
    // async-signal-safe: write() only
    static const char m[] = "CRASHED with signal ";
    if (gLogFd >= 0) {
        write(gLogFd, m, sizeof m - 1);
        char n[4] = { (char)('0' + sig / 10), (char)('0' + sig % 10), '\n', 0 };
        write(gLogFd, n, 3);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

void onException(NSException *e) {
    logLine([NSString stringWithFormat:@"EXCEPTION %@: %@\n%@", e.name, e.reason,
        [e.callStackSymbols componentsJoinedByString:@"\n"]]);
}

void logStart(void) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *p = [dir stringByAppendingPathComponent:@"Mkeys.log"];
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
    if (a.fileSize > 200000) [NSFileManager.defaultManager removeItemAtPath:p error:nil];
    gLogFd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    NSSetUncaughtExceptionHandler(onException);
    int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP };
    for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], onSignal);
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    logLine([NSString stringWithFormat:@"started  version %@  macOS %ld.%ld.%ld  from %@",
        [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"], (long)v.majorVersion,
        (long)v.minorVersion, (long)v.patchVersion, NSBundle.mainBundle.bundlePath]);
}
