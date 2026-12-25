# Diagnostic app

*[Version française](README.fr.md)*

A minimal SwiftUI app to probe the Watch Fit 4 over BLE: list devices, connect,
log services and characteristics, send a `LinkParams` request and record every
raw byte received. It has not been run against a real watch yet.

It has three tabs (Montre, Santé, Journal) and uses Liquid Glass on iOS 26 and
later, with plain materials on iOS 15 to 18. CI builds it with the iOS 26 SDK;
the look has not been checked on a device or a simulator.

## Get it on an iPhone without a Mac

1. On GitHub: **Actions → Unsigned IPA →** latest green run → download the
   `WatchDiagnostic-healthkit` artifact and unzip it.
2. Sign and install the `.ipa` over USB with
   [xtool](https://github.com/xtool-org/xtool) (1.26.0 or later, Linux or
   Windows through WSL): `xtool auth login`, then
   `xtool install WatchDiagnostic-healthkit.ipa`. A free Apple ID signature
   lasts 7 days. If the installation fails on HealthKit, install the
   `WatchDiagnostic-unsigned` artifact instead.

## Apple Health

Whether HealthKit survives sideloading depends on the tool. From reading their
source on 2026-12-22 (not tested on a device):

| Tool (commit read) | Requests HealthKit from Apple with a free Apple ID |
| --- | --- |
| iloader, through `isideload` (`aa13fec`) | No: only app groups and increased memory |
| Impactor (`2ba32ea`), archived on 2026-12-04 | Yes, if the entitlement is in the binary |
| xtool (`6aa880a`) | Yes, if the entitlement is in the binary |

Third-party reports also describe SideStore and Sideloadly dropping it.

To test, install the `WatchDiagnostic-healthkit` artifact (same app, ad-hoc
signed so the entitlement is in the binary) with xtool, then tap
**Tester l'accès** in the Santé tab. The log says whether the signing profile contains HealthKit
and whether iOS accepted the request. No health data is read or written.

## Test

1. Close Huawei Health, open the app, tap **Rechercher la montre** in the Montre
   tab, pick the watch.
2. Wait for the two subscriptions, then tap **Test automatique**. It sends
   `LinkParams` on each channel, without and then with tag 0x06, and after an
   answer asks for the device status. Neither request starts a pairing in
   Gadgetbridge's sequence; neither has been tried on a real watch. The lines
   starting with **Bilan** in the journal give the result. The manual send
   buttons are still there.
3. Tap **Copier le journal** in the Journal tab. The log can contain device identifiers: check it
   before sharing it publicly. The journal is saved on the phone, so it should
   still be there after a crash or after closing the app; **Effacer** empties it.
