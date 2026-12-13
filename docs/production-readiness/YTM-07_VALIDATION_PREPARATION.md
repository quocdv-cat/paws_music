# YTM-07 Validation Preparation

**Date:** 2026-12-12 (Asia/Bangkok)  
**Finding:** `YTM-07`, P0, `FIXED_PENDING_TEST`  
**Gate:** Gate 2 live signed-in YouTube Music validation

## Source review

Inspected the current `YouTubeMusicService`, `YouTubeAuthService`, `YouTubeInnerTubeService`, `YouTubeBackend`, and `test/wave1_ytm_reliability_test.dart`.

Source paths include authenticated session headers and locale-aware player requests, authentication-context stream-cache separation, playability-status classification, timeout/retry/backoff handling, and removal of authentication headers from resolved stream headers. The test suite covers the authenticated request and cookie/SAPISIDHASH forwarding, locale, anonymous fallback after HTTP 401, secret stripping, playability failures, retry/backoff, timeout, and fallback behavior.

## Automated test

`flutter test --no-pub test/wave1_ytm_reliability_test.dart --reporter expanded` passed **9/9** tests on commit `2333db588afea931f3d6588bde873e3b0d0ea5ca` using mocked HTTP and player dependencies.

## Boundary and remaining prerequisites

No YouTube account was accessed and no live signed-in stream was requested. A mocked test cannot prove authenticated live playback. The plan treats the physical signed-in check as Gate 2 and requires an authorized test account. Keep `YTM-07` at `FIXED_PENDING_TEST` until that physical check is performed with an owner-authorized account, and sanitize cookies, tokens, signed URLs, and account identifiers from evidence.
