# Gate 1 Local Playback Smoke Report

**Date:** 2026-12-12 (Asia/Bangkok)  
**Device:** vsmart Active 3, Android 10 / API 29  
**Candidate installed on device:** `1.8.5+17`

## Executed physical checks

Created a 30-second PCM WAV file containing silence in the isolated `/sdcard/Music/PawsGate1/` directory and opened it through Pawse's Local files UI. Android MediaSession reported `state=3` (playing) with the 30-second item active. A separate 4-second 440 Hz WAV was also indexed. No metadata for the device owner's existing music is reproduced here.

| Check | Result | Evidence |
|---|---|---|
| Local WAV opens and enters playing state | PASS | App player showed the test item; MediaSession reported playing with 30,000 ms buffered. |
| Pause and resume | PASS | MediaSession changed to paused (`state=2`) and back to playing (`state=3`); position was retained around 25.5 seconds. |
| Seek | PASS | Seek moved reported position to about 18.8 seconds. |
| Next / previous | PASS | Active item advanced from queue item `0` to `1`, then returned to `0`. |
| Return to library / UI responsiveness | PASS | Library view remained responsive during the scan and playback sequence. |
| Rapid repeated switching | NOT EXECUTED | Only a single next/previous pair was exercised. |
| Cold relaunch and recovered library/player shell | PARTIAL PASS | After permission re-grant, force-stop + `am start -W` returned `LaunchState: COLD`, `TotalTime: 418 ms`, and `MainActivity` resumed. Library rendered after launch; persisted queue/position behavior was not asserted. |
| Human audible-output confirmation | NOT ESTABLISHED | The generated WAV was silent PCM; the test establishes decoder/player and MediaSession state, not that sound was audible from the device speaker/headphones. |

## Result

Core playback controls were exercised on physical Android hardware, but the smoke test is partial. Repeat with a known audible local file and verify actual output, rapid switching, and cold relaunch after reconnect. The separate automated player tests use mocks and do not replace these remaining device checks.
