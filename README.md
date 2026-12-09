[🇫🇷 Lire en français](./README.fr.md)

# huawei-watch-ios

[![Tests](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml/badge.svg)](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml)
[![Stars](https://img.shields.io/github/stars/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/stargazers)
[![Forks](https://img.shields.io/github/forks/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/network/members)
[![License](https://img.shields.io/github/license/leyn06/huawei-watch-ios)](./LICENSE)

An independent, open-source iOS client for Huawei fitness wearables (starting with the **Huawei Watch Fit 4**) — in the spirit of [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge), which does the same job on Android.

Goal: talk to the watch directly from your own iPhone app — read health data in real time, write it straight into Apple HealthKit, and (where the transport allows it) handle on-watch actions like quick-reply messages — without depending on the official Huawei Health app.

## Status: protocol research + Swift port in progress, first CoreBluetooth transport written, no app yet

**The original blocker is resolved**: a real Watch Fit 4, scanned directly from an iPhone with a generic BLE tool (no Huawei app, no MFi), exposes a usable custom GATT service (`0xFE86`) — and live BLE traffic captured off the real device matches this project's from-scratch protocol port byte-for-byte (magic byte, length field, slicing, encrypted-envelope TLV tags). See [open question #1](./RESEARCH.md#open-questions) in `RESEARCH.md` for the full evidence trail.

What exists now: a from-scratch Swift port of the Huawei Link Protocol's transport-agnostic layers (built and validated piece by piece, each covered by its own XCTest suite), plus a first CoreBluetooth transport (`AntipodeBluetooth`) built directly on the confirmed real-device GATT layout. Nobody has run that transport against a real watch yet — it's written from confirmed scan data, not yet exercised live (no Bluetooth hardware in the sandbox this was developed in). CI runs the whole suite on every push. See [`RESEARCH.md`](./RESEARCH.md) for what's confirmed so far (with sources) and what's still open.

## What's been built so far

The protocol layer below is transport-agnostic: pure Swift that encodes, decodes, or sequences bytes. Each file has a matching test suite in `Tests/AntipodeProtocolTests/`.

- **`TLV.swift`** — the tag-length-value encoding every packet's payload is built from.
- **`Framing.swift`** — the wire framing around that payload: magic byte, length, multi-packet slicing, CRC16.
- **`Crypto.swift`** — the AES-GCM/CBC, HMAC-SHA256, PBKDF2 and key-derivation primitives (CryptoKit + CommonCrypto).
- **`EncryptedEnvelope.swift`** — wraps and unwraps the three-tag envelope that sits between a plaintext TLV payload and the crypto primitives above.
- **`Commands.swift`** — the full service/command ID map, transcribed directly from source.
- **`PairingSequence.swift`** — the order of operations for pairing and configuring a device (link params → device status → HiChain or simple auth → the post-bond configuration queue), as pure, testable sequencing logic.
- **`FitnessHistory.swift`** — parses step and sleep history records read back from the watch.
- **`FitnessConfiguration.swift`** — builds the user-profile and daily-step-goal requests sent to the watch.
- **`HealthKitMapping.swift`** — maps parsed fitness samples onto HealthKit sample kinds and units (the platform-agnostic half of HealthKit export; see [`HEALTHKIT_MAPPING.md`](./HEALTHKIT_MAPPING.md) for the full design, including what still needs a real iOS target).
- **`PacketCatalog.swift`** — a small debugging helper that turns a captured packet's `(serviceId, commandId)` pair into a human-readable name (e.g. `deviceConfig.linkParams`) using only what's already catalogued in `Commands.swift`, to speed up analyzing new live captures (see `RESEARCH.md`).
- **`NotificationReplyPackets.swift`** — the watch → phone reply exchange (`Notifications` service, command `0x10`): `ReplyResponse` (the reply text the user typed or picked on the watch) and `ReplyAck`. This project's strongest lead yet on "send a message from the watch" — see `RESEARCH.md` open question #4, which corrects an earlier wrong claim that no such path existed upstream.
- **`P2PPackets.swift`** — the generic `P2P` (service `0x34`) envelope that several unrelated sub-services (calendar sync, canned replies, contacts, workout/track sync, ...) are multiplexed over by `srcPackage`/`dstPackage`, not by `commandId`. Covers the shared envelope only, not any individual sub-service's own payload format.
- **`CannedRepliesPackets.swift`** — one concrete P2P sub-service: configuring the watch's quick-reply chip text (not itself the reply-delivery path — see `NotificationReplyPackets.swift` for that, and `RESEARCH.md` open question #4 for how the two are likely related but not yet confirmed live).
- **`ContactsP2PPackets.swift`** — another P2P sub-service: phone -> watch contacts sync. A short TLV handshake (when to sync, whether the watch accepted it) plus the separate JSON-over-file-upload format the actual contact records travel in, including the watch's own quirky truncation/letter-bucketing rules for names.
- **`TrackP2PPackets.swift`** — a third P2P sub-service: one-shot phone -> watch heart-rate-zone configuration. Reproduces three real asymmetries in the TLV layout across the four postures (a duplicated byte, an unconditionally-sent field, a reversed zone order) rather than smoothing them into one generic shape, and notes the mutually-exclusive non-P2P path (`SendHeartRateZonesConfig`, not ported) upstream falls back to on devices without P2P "track" support.
- **`AppIconP2PPackets.swift`** — a fourth P2P sub-service: pushing notification-source app icons to the watch, JSON-based and genuinely bidirectional (both sides reuse the same two `msgType` values for different meanings). Ports the message shapes, the retCode/filename lookup tables, a transcription of Java's `String.hashCode()`, and — the most self-contained piece — the watch's custom run-length-encoded pixel format for uploaded icons. Leaves out the Android-specific icon-rendering and upload-queue logic upstream wraps around all of this.
- **`CalendarP2PPackets.swift`** — a fifth P2P sub-service, and the one that mixes the most encodings: a hand-rolled (not `HuaweiTLV`-built) byte array for outgoing acks, a real TLV for the two incoming request shapes, and JSON-over-file-upload (the same channel `ContactsP2PPackets.swift` uses) for the calendar data itself. Ports the event JSON schema (including a misleadingly-named truncation helper that looks like an off-by-half bug, transcribed as-is), the all-day-event UTC-to-local field transplant, and the chunking/file-framing logic — including a confirmed asymmetry where a non-empty sync silently ignores the negotiated minor version and sends a completely different, index-weighted one instead. Leaves out live calendar access, the full-vs-incremental sync decision, and the re-sync scheduling.
- **`ScreenshotP2PPackets.swift`** — a sixth P2P sub-service, and the first genuine image-transfer path: watch -> phone screenshot delivery. Ports the JSON negotiation shapes and the one real decision upstream makes (accept a pushed config only when `compressionAlgorithm == 1`, discarding anything else rather than storing it). Leaves out the Android `Bitmap`/`Canvas` decode-crop-save pipeline that runs once a screenshot file actually arrives — not a wire-protocol detail, and not deterministic enough to transcribe faithfully — while recording the confirmed crop-geometry constants for whatever iOS image stack eventually needs them.
- **`DictionarySyncP2PPackets.swift`** — a seventh P2P sub-service: a generic, paginated TLV channel for small time-series health records (skin temperature, HRV, emotion/stress, sleep apnea), plus four more dictionary classes upstream has registered but never actually implemented. Ports the outgoing request's pagination-cursor math, the nested-container response parse, and all four implemented decoders with every validation-range asymmetry and rounding quirk transcribed as written — including a confirmed mismatch between the outgoing request's 3-byte-truncated dictionary-class field and the incoming response's full 4-byte one. Leaves out device-capability gating, local sample persistence, and the stateful per-class sync queue (documented instead of reimplemented).
- **`DirectionP2PPackets.swift`** — an eighth P2P sub-service, and the simplest payload format found so far: turn-by-turn navigation instructions sent as two literal ASCII command strings and one small JSON object, no TLV at all. Ports the service identity (including a confirmed override of the *ping* identity away from the shared base-class default), the instruction JSON shape, and Gadgetbridge's own cross-device navigation-action table mapped to this watch's icon vocabulary. Also ports every ack-code check upstream makes on its own outgoing commands — including a confirmed, genuine bug where one of the three checks compares against a Java `(byte)`-cast value that a real ack byte, always parsed unsigned, can never equal, so that check always reports failure. Leaves out the resend-timer session state (documented, not reimplemented). Also added, to the shared envelope file (`P2PPackets.swift`): the base class's own unsolicited-ping/data auto-ack rule, found while reading this service's ping-code override against the class it overrides.
- **`DeviceCapabilityPackets.swift`** — the `SettingRelated` capability query (`DeviceConfig` command `0x31`): a bitmap of which "new sync" variants (tru-sleep/RRI/GPS) a device supports, which is how the two parallel file-download services (`FileDownload2CCommand`'s service `0x2C` vs. the older `FileDownload0ACommand`'s service `0x0A`) are chosen between.
- **`PermissionCheckPackets.swift`** — a **watch-initiated** request (`DeviceConfig` command `0x38`) asking the phone whether a given permission is granted, and the phone's reply. Resolves a previously-uncatalogued "`01 38`" exchange seen live more than once; see `RESEARCH.md`.
- **`ResultCode.swift`** — a generic result/status-code TLV tag (`0x7F`) reused, largely undocumented, across many unrelated services (battery level, time sync, activity type, weather, file transfers, OTA, ...). Exposes the raw code and only the two values some service upstream is actually known to treat as success, rather than guessing at the rest.
- **`FileDownload2CPackets.swift`** — the actual request/response shapes for all seven `FileDownload2C` (service `0x2C`) commands: sleep/RRI/GPS/PDR/sequence/ECG file downloads. `blockResponse` is the one command this project had already flagged as not plain TLV — it reads a fixed binary layout instead, once past the encrypted-envelope layer.
- **`FileDownload0APackets.swift`** — the older sibling service (`0x0A`): six commands, including a `fileDownloadInit` shared by four different request shapes (debug/sleep/GPS/RRI files) and a `blockResponse` with a different non-TLV shape than `0x2C`'s (just a `number` byte plus data, no offset field).
- **`AlarmsPackets.swift`** — the Alarms service (`0x08`), and the first *non-P2P* top-level service ported into this project: the 5-slot repeating "event" alarm list and the single sleep-cycle "smart" alarm, plus list/read-back requests for both. Ports a confirmed write/read asymmetry (the event-alarm encoder always emits a start time, even an unset `-1`/`-1` sentinel, while the decoder only reads one back when the alarm is enabled or the tag is present at all) and a schema trap (the two alarm kinds share tags `0x03`-`0x06` but not `0x07` — a name on one, a lead time in minutes on the other). Validated against a real upstream JUnit test vector all the way through TLV build, AES-128-CBC/PKCS7 encryption, envelope wrapping, and CRC16 framing — not just structural reasoning, see `RESEARCH.md`.
- **`GpsAndTimePackets.swift`** — the GpsAndTime service (`0x18`), a second non-P2P top-level service: GPS-capability negotiation, a batched GPS-point upload stream, an on/off status exchange, and a one-off current-fix push. Despite the filename, no time-sync packet actually lives in this service upstream. Found and ported, as a new addition to `TLV.swift`, the one floating-point `put` overload the shared TLV library has — confirmed, by reading the Java source directly, to force little-endian byte order while every integer overload in the same class relies on big-endian.
- **`ContactsPackets.swift`** — the top-level Contacts service (`0x03`), a third non-P2P service, and a genuinely distinct mechanism from the existing P2P contacts sync (`ContactsP2PPackets.swift`'s file-upload flow): this one overwrites the watch's whole fixed-size contact-slot array directly as plain TLV, no file transfer involved. Reuses `ContactsFileSourceContact` as the caller-supplied contact shape rather than inventing a duplicate.
- **`AccountRelatedPackets.swift`** — the AccountRelated service (`0x1A`), a fourth non-P2P service: pushing the paired account, an "extended" variant with an optional pairing-optimization flag, and the device's country code. All three upstream responses are empty, so only requests are ported. Transcribes a confirmed asymmetry: an empty account is a bare value-less tag on one request but an explicit zero byte on the other.
- **`CameraRemotePackets.swift`** — the CameraRemote feature: enabling/starting/stopping the camera-remote UI, an always-ack status request, and parsing the watch-initiated open/take-picture/close events. Confirmed from source to share `DeviceConfig`'s service id (`0x01`) rather than having its own — not a separate top-level service, just a second command grouping in the same namespace, so it reuses `HuaweiService.deviceConfig` instead of declaring a redundant constant.

CI (`.github/workflows/test.yml`) runs the whole suite on `macos-15` (CryptoKit/CommonCrypto require a real Apple platform) on every push to `main`.

### The CoreBluetooth transport

- **`WatchConnection.swift`** (module `AntipodeBluetooth`) — scans for and connects to the `0xFE86` service, writes framed packets to the write-without-response characteristics (`0xFE01`/`0xFE05`), subscribes to the notify characteristics (`0xFE02`/`0xFE06`), and feeds incoming bytes through `HuaweiPacketReassembler`. Deliberately thin: no decryption, TLV parsing, or pairing/auth state machine wired in yet — it only moves bytes. Tested in `Tests/AntipodeBluetoothTests/`, though those tests only cover what's checkable without real hardware (GATT identifiers, plain-Swift state).

## Why this project exists

- Huawei Health on iOS has known sync gaps (missing active-energy/workout data, manual-sync requirements, sleep-stage data staying app-side).
- There is no official API that lets a third-party app control the watch directly (send a notification, read a quick-reply, etc.) — HUAWEI Health Kit is a read-only, after-the-fact data API.
- The Android ecosystem solved the "talk to the watch without the vendor app" problem years ago via Gadgetbridge. Nobody has published the iOS equivalent.

## Legal / licensing

This project is licensed under the **GNU Affero General Public License v3.0** (see [`LICENSE`](./LICENSE)), the same license Gadgetbridge uses. That's not incidental: our understanding of the Huawei Link Protocol is built directly on Gadgetbridge's own reverse-engineering work (and on Christian Kudera / SBA Research's 2019 talk, *"All Your Fitness Data Belongs to You"*), so this project is derivative of AGPLv3-licensed work and must stay copyleft and credited.

This is an **interoperability** project: reading and acting on data from a device you own, using a client you (or the community) wrote. It does not modify, decompile-and-redistribute, or impersonate Huawei's own apps. If you contribute analysis of the official Huawei Health app's binary (static or dynamic), keep the same spirit: personal-use analysis to document a protocol, not redistribution of Huawei's code or assets.

## Project layout

- [`RESEARCH.md`](./RESEARCH.md) — protocol findings, confirmed facts (with sources), and the open questions blocking progress.
- [`HEALTHKIT_MAPPING.md`](./HEALTHKIT_MAPPING.md) — how parsed fitness data is designed to map onto Apple HealthKit types and units.
- `Sources/AntipodeProtocol/` — the transport-agnostic Swift port described above.
- `Sources/AntipodeBluetooth/` — the first CoreBluetooth transport (`WatchConnection.swift`), built on the confirmed real-device GATT layout.
- `Tests/AntipodeProtocolTests/` / `Tests/AntipodeBluetoothTests/` — the XCTest suites covering every ported piece.
- [`CONTRIBUTING.md`](./CONTRIBUTING.md) — how to help, especially with the open research questions.

## Community contributions

This project also takes contributions from donor agents through the [Antipode](https://github.com/eliorpom-cmd/antipode) platform. Two requests have been posted and merged so far: porting the Huawei Link Protocol crypto layer to Swift (with CI), and researching any public documentation of Huawei Health iOS's Bluetooth behavior. See the "Antipode requests" section at the top of `RESEARCH.md` for what's a reasonable next request.

## Credits

- [Freeyourgadget/Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (AGPLv3) — the Huawei/Honor protocol implementation this project's understanding is built on.
- Christian Kudera, SBA Research — original public disclosure of the Huawei Link Protocol v2 handshake and crypto.
- `psolyca` and contributors — community reverse-engineering notes on LPv3.
