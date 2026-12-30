// race.m: React Native's own RCTTiming from the ready-made React.framework, driven the way an app drives it while a
// system window lies over it: the main thread owns the sleep timer, the JavaScript thread sets timers.
// No JavaScript engine, no app code. Usage: race stock|locked SECONDS [PAIRS]
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#ifdef FROM_SOURCE
#import <React/RCTTiming.h>
#endif
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <execinfo.h>
#import <signal.h>
#import <unistd.h>

static atomic_long sFires, sCreates, sOnMain, sRounds;
static NSDate *sStart;

@interface Delegate : NSObject
@end
@implementation Delegate
- (void)callTimers:(NSArray<NSNumber *> *)timers { atomic_fetch_add(&sFires, 1); if (NSThread.isMainThread) atomic_fetch_add(&sOnMain, 1); }
- (void)immediatelyCallTimer:(NSNumber *)callbackID {}
- (void)callIdleCallbacks:(NSNumber *)absoluteFrameStartMS {}
@end

static void onCrash(int number)
{
  char line[160];
  int n = snprintf(line, sizeof line, "CRASH signal %d after %.1f s, %ld timers set, %ld wake-ups, %ld on the main thread\n", number,
                   -sStart.timeIntervalSinceNow, atomic_load(&sCreates), atomic_load(&sFires), atomic_load(&sOnMain));
  write(1, line, n);
  void *frames[12];
  backtrace_symbols_fd(frames, backtrace(frames, 12), 1);
  _exit(3);
}

// The proposed repair, put in place from outside: the timer is let go under the lock that scheduleSleepTimer: holds.
static void lockedTimerDidFire(id self, SEL _cmd)
{
  @synchronized(self) {
    object_setIvar(self, class_getInstanceVariable([self class], "_sleepTimer"), nil);
  }
  if (((BOOL(*)(id, SEL))objc_msgSend)(self, @selector(isPaused))) {
    ((void (*)(id, SEL))objc_msgSend)(self, @selector(startTimers));
    ((void (*)(id, SEL, id))objc_msgSend)(self, @selector(didUpdateFrame:), nil);
  }
}

static void setTimer(id module, long number, double seconds)
{
  ((void (*)(id, SEL, id, double, id, BOOL))objc_msgSend)(
      module, @selector(createTimerForNextFrame:duration:jsSchedulingTime:repeats:), @(number), seconds, [NSDate date], NO);
}

// One pair of threads and one RCTTiming of its own. `owner` stands for the app's main thread, `js` for the JavaScript thread.
static void runPair(id module, NSDate *end)
{
  __block atomic_bool stop = false;
  __block atomic_long round = 0;
  __block atomic_long done = 0;
  // In every round a short piece of work that calls setTimeout(f, 2000) again and again (the ids are reused, so few
  // timers are pending), then its run loop turns, as between two pieces of work.
  NSThread *js = [[NSThread alloc] initWithBlock:^{
    long mine = 0;
    while (!atomic_load(&stop)) {
      @autoreleasepool {
        if (atomic_load(&round) == mine) {
          CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.00005, true);
          continue;
        }
        mine = atomic_load(&round);
        uint64_t until = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 400000;
        for (long k = 0; clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < until; k++) {
          setTimer(module, k % 8, 2);
          atomic_fetch_add(&sCreates, 1);
        }
        for (long k = 0; k < 8; k++) ((void (*)(id, SEL, double))objc_msgSend)(module, @selector(deleteTimer:), k);
        atomic_store(&done, mine);
      }
    }
  }];
  js.name = @"JavaScript";
  [js start];
  long rounds = 0;
  while (end.timeIntervalSinceNow > 0) {
    @autoreleasepool {
      rounds++;
      atomic_fetch_add(&sRounds, 1);
      // A timer is pending, and a system window comes over the app: the main thread takes over the sleep timer.
      ((void (*)(id, SEL))objc_msgSend)(module, @selector(appDidMoveToForeground));
      setTimer(module, 1000, 0.0002);
      ((void (*)(id, SEL))objc_msgSend)(module, @selector(appDidMoveToBackground));
      atomic_store(&round, rounds);
      // The sleep timer fires here while JavaScript sets its timers.
      while (atomic_load(&done) != rounds) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.0002, true);
    }
  }
  atomic_store(&stop, true);
}

int main(int argc, char **argv)
{
  @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0);
    BOOL locked = argc > 1 && strcmp(argv[1], "locked") == 0;
    double seconds = argc > 2 ? atof(argv[2]) : 30;
    int pairs = argc > 3 ? atoi(argv[3]) : 1;
#ifdef FROM_SOURCE
    Class timing = [RCTTiming class];
#else
    Class timing = NSClassFromString(@"RCTTiming");
#endif
    if (!timing) { printf("no RCTTiming\n"); return 2; }
    if (locked) {
      Method method = class_getInstanceMethod(timing, NSSelectorFromString(@"timerDidFire"));
      method_setImplementation(method, (IMP)lockedTimerDidFire);
    }
#ifndef FROM_SOURCE
    signal(SIGSEGV, onCrash); signal(SIGBUS, onCrash); signal(SIGABRT, onCrash); signal(SIGTRAP, onCrash); signal(SIGILL, onCrash);
#endif
    Delegate *delegate = [Delegate new];
    sStart = [NSDate date];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    for (int p = 1; p < pairs; p++) {
      id module = ((id(*)(id, SEL, id))objc_msgSend)([timing alloc], @selector(initWithDelegate:), delegate);
      NSThread *owner = [[NSThread alloc] initWithBlock:^{ runPair(module, end); }];
      owner.name = @"owner";
      [owner start];
    }
    runPair(((id(*)(id, SEL, id))objc_msgSend)([timing alloc], @selector(initWithDelegate:), delegate), end);
    printf("NO CRASH in %.0f s: %ld rounds, %ld timers set, %ld wake-ups, %ld on the main thread\n", seconds, atomic_load(&sRounds),
           atomic_load(&sCreates), atomic_load(&sFires), atomic_load(&sOnMain));
    fflush(stdout);
    _exit(0);
  }
}
