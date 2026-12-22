# Diagnostic app

*[Version française](README.fr.md)*

A minimal SwiftUI app to probe the Watch Fit 4 over BLE: list devices, connect,
log services and characteristics, send a `LinkParams` request and record every
raw byte received. It has not been run against a real watch yet.

## Get it on an iPhone without a Mac

1. On GitHub: **Actions → Unsigned IPA →** latest green run → download the
   `WatchDiagnostic-unsigned` artifact and unzip it.
2. Sign and install the `.ipa` with Sideloadly or SideStore (both need a
   computer for first-time setup). A free Apple ID signature lasts 7 days.

## Apple Health

Whether HealthKit survives sideloading depends on the tool. From reading their
source on 2026-12-22 (not tested on a device):

| Tool (commit read) | Requests HealthKit from Apple with a free Apple ID |
| --- | --- |
| iloader, through `isideload` (`aa13fec`) | No: only app groups and increased memory |
| Impactor (`2ba32ea`) | Yes, if the entitlement is in the binary |
| xtool (`6aa880a`) | Yes, if the entitlement is in the binary |

Third-party reports also describe SideStore and Sideloadly dropping it.

To test, install the `WatchDiagnostic-healthkit` artifact (same app, ad-hoc
signed so the entitlement is in the binary) with Impactor, then tap
**Tester l'accès**. The log says whether the signing profile contains HealthKit
and whether iOS accepted the request. No health data is read or written.

## Test

1. Close Huawei Health, open the app, tap **Rechercher la montre**, pick the watch.
2. Wait for the two subscriptions, then send `LinkParams` on FE01, then on FE05.
   If nothing answers, retry with the tag 0x06 switch on.
3. Tap **Copier le journal**. The log can contain device identifiers: check it
   before sharing it publicly.
