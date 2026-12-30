# RCTTiming: `_sleepTimer` is cleared without the lock that `scheduleSleepTimer:` holds (iOS)

React Native 0.88.2. `-[RCTTiming timerDidFire]` sets `_sleepTimer` to `nil` outside `@synchronized(self)`, while
`scheduleSleepTimer:` reads and changes it inside that lock on another thread: `EXC_BAD_ACCESS`.

`race.m` drives React Native's own `RCTTiming` from the prebuilt `React.framework`. There is no JavaScript engine and no app
code. One thread does what the main thread does when an app loses the active state, a second one does what the JavaScript
thread does for `setTimeout(f, 2000)`.

```
./build-mac.sh <app>/ios/Pods <app>/node_modules/react-native   # any app on 0.88.2 with the prebuilt core
./out-mac/race stock 40 4      # the shipped code, 40 seconds, four instances side by side
./out-mac/race locked 40 4     # the same with the lock around the line in timerDidFire
./out-mac/tsan stock 5 1       # RCTTiming.mm compiled from source, under ThreadSanitizer
```

| Run (Mac Catalyst) | Result |
| --- | --- |
| shipped code, 6 runs | crashed in all 6, after 3.5 to 29.3 s, always in `scheduleSleepTimer:` |
| with the lock, 3 runs of 40 s | no crash |
| ThreadSanitizer, shipped code | data races on `_sleepTimer`: line 337 against lines 321, 322 and 330 |
| ThreadSanitizer, with the lock | none on `_sleepTimer`; two are left on the flags `_paused` and `_inBackground` |

`build.sh` builds the same program for the iOS simulator; a single instance did not crash there in 20 to 30 seconds.
