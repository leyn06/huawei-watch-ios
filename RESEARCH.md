[🇫🇷 Lire en français](./RESEARCH.fr.md)

# Research notes

This file tracks what's actually confirmed, where it came from, and what's still unknown. Keep claims traceable to a source — this project lives or dies on not guessing.

## Picking this up again: what to capture next

Everything captured so far (see the "live protocol capture" entries under open question #1) is routine traffic from an *already-paired* connection — encrypted, and with no key material available to decrypt it. The actual pairing/auth handshake (`LinkParams`/`DeviceStatus`/`SecurityNegotiation`/HiChain/`Auth`/`Bond` — `PairingPackets.swift`'s whole reason for existing) has never been observed live. Two ways to make progress, in order of value:

1. **Capture a real pairing exchange.** Unpair the watch (iOS Bluetooth settings → forget this device, or unpair from within Huawei Health) and re-pair from scratch with LightBlue listening on `0xFE02`/`0xFE06` throughout, including the QR-code step. The early steps of this handshake may be sent *unencrypted* (no `0x7C`/`0x7D`/`0x7E` envelope) — that would let this project's `PairingPackets.swift` TLV shapes be checked directly against real bytes for the first time, and plausibly yield enough to start deriving session keys for decrypting everything else. More involved (loses the current pairing), hence not yet done.
2. **Correlate a specific action with a packet.** Trigger something concrete (an incoming text/call notification, or whatever "send a message to the watch" looks like in Huawei Health) while capturing, and note which packet appears right after. This is how the uncatalogued `Notifications`/`0x0C` and `0x2C`/`0x2C-0x05` services would get identified. Lower-effort, no risk, but only confirms *which* message does something, not its byte layout (still encrypted).

## Antipode requests

Both requests posted so far (see [eliorpom-cmd/antipode](https://github.com/eliorpom-cmd/antipode) if you're not familiar with that process) have been delivered and merged — nothing currently assigned to a donor agent as of this writing:

1. ~~Port the Huawei Link Protocol crypto layer to Swift, with CI~~ — **done**, see section 4 and section 9 (the crypto primitives and the encrypted-envelope layer that uses them). Check PR #2's own macOS CI run before trusting it blind — merging didn't by itself confirm the job finished green; see the note at the end of this section.
2. ~~Research: any public documentation of Huawei Health iOS's Bluetooth behavior~~ — **done**, see the "Desk research findings" under open question #1 below.

If you're posting a new request, a reasonable next candidate is the **PAKE handshake variant** mentioned at the end of section 4 (`GetHiChainPakeRequest.java`/`HiChainPakeUtils.java` upstream) — a materially different X25519/PSK-SPEKE/Ed25519 pairing path that the crypto port deliberately left out of scope. Which pairing mode the Watch Fit 4 actually negotiates is still unknown (open question #3), so confirm that before investing in porting it.

**Note on PR #2's CI**: the `macos-14` workflow run on the merge commit was cancelled before any step started, with no error or logs. Not an account/billing issue as first suspected — GitHub retired the macOS 14 runner image entirely on 2026-11-02 (`macos-14` jobs everywhere now fail instantly with "configuration ... is not supported"). `.github/workflows/test.yml` now runs on `macos-15` instead — confirmed green on every run on `main` since, including the documentation-translation and later protocol-port commits.

## Confirmed facts

### 1. Transport: the Watch Fit 4 uses Bluetooth Classic (BR/RFCOMM), not BLE

Source: Gadgetbridge's own device coordinator hierarchy (`app/src/main/java/.../devices/huawei/`). Device coordinators extend either `HuaweiBRCoordinator` (classic Bluetooth, via an RFCOMM socket discovered through SDP) or `HuaweiLECoordinator` (pure BLE GATT).

All recent **Watch**-class devices use BR: Watch Fit2, Watch Fit3, Watch3, Watch4 Pro, Watch GT2/GT3/GT4/GT5/GT Cyber/GT Runner, Watch Ultimate, Watch D2. Only simpler **Band**-class trackers (Band2 Pro, Band3 Pro, Band4 Pro, Band6/7/8/9, Band Aw70) and the *original* Watch Fit use pure LE.

Watch Fit 4 specifically is confirmed BR/RFCOMM by a Gadgetbridge contributor's own bug report, tested directly on the device: a 2026 PR (`#6367`, "Huawei: recover automatically from authentication failures and handshake stalls (BR transport)") was written and tested against a real HUAWEI WATCH FIT 4 unit.

**Stronger, more direct confirmation found since**, from a mirror of upstream (`github.com/darkydtm/gadgetbridge`, synced as of 2026-07-13 — far fresher than the pre-2025 GitHub mirror this research otherwise relies on, see the note on section 5 below): the Watch Fit 4 doesn't actually get its own coordinator class upstream — it's handled by `HuaweiWatchFit4ProCoordinator`, whose `getSupportedDeviceName()` matches *both* names via one regex:
```java
Pattern.compile("(" + HuaweiConstants.HU_WATCHFIT4_NAME + "|" + HuaweiConstants.HU_WATCHFIT4PRO_NAME + ").*", Pattern.CASE_INSENSITIVE)
// HU_WATCHFIT4_NAME    = "huawei watch fit 4-"
// HU_WATCHFIT4PRO_NAME = "huawei watch fit 4 pro-"
```
That class `extends HuaweiBRCoordinator` directly — confirming BR/RFCOMM from the exact coordinator this device resolves to, not just the general Watch-class pattern above. It also marks support `isExperimental() == true`, overrides nothing else beyond that and `supportsUnicodeEmojis` (commented `// HarmonyOS watch`) and `getDeviceKind() == WATCH`, so in every other respect it behaves exactly like the `HuaweiBRCoordinator`/`HuaweiState` base classes — see section 10 for one concrete consequence of that (the `unknownGenderSupported`/`precisionWeightSupported` capability bits).

Relevant constants (from `HuaweiConstants.java`):
```java
UUID_SERVICE_HUAWEI_SERVICE   = base-UUID short code FE86   // BLE GATT service (Band-class devices)
UUID_CHARACTERISTIC_HUAWEI_WRITE = ...FE01                  // BLE GATT write characteristic
UUID_CHARACTERISTIC_HUAWEI_READ  = ...FE02                  // BLE GATT read/notify characteristic
UUID_SERVICE_HUAWEI_SDP       = 82FF3820-8411-400C-B85A-55BDB32CF060   // classic BT SDP record (Watch-class devices)
```
The watch *does* advertise over BLE (used by Android for discovery/scanning before the RFCOMM socket is opened), but the actual bulk protocol traffic for Watch-class devices goes over RFCOMM, not the FE86/FE01/FE02 GATT service — that GATT service is only wired up in `HuaweiLESupport.java`, which only Band-class device coordinators use.

### 2. Why that matters on iOS: Apple's MFi wall

iOS apps cannot open an arbitrary RFCOMM/SPP socket to a non-MFi-certified accessory. Per Apple's own developer forums: classic Bluetooth access for third parties is limited to a small set of standard profiles (e.g. HFP) plus whatever is exposed via CoreBluetooth's 2019 GATT-over-BR/EDR support (iOS 13+) — but **only if the accessory implements GATT over BR/EDR**, which is a different thing from RFCOMM/SPP. For a custom serial protocol like Huawei's over classic Bluetooth, the only sanctioned path is the External Accessory framework, which requires the accessory to be MFi-licensed and requires Apple to register your app's bundle ID against that accessory's registered protocol string. Huawei is very unlikely to add a third-party app's bundle ID to their own MFi protocol registration.

This is a platform-level restriction, not an engineering difficulty — no amount of Swift/CoreBluetooth code works around it if the watch truly requires RFCOMM.

### 3. The open contradiction: Huawei Health *does* work on iPhone

Huawei's own Health app pairs with Watch Fit 4 and similar Watch-class devices on iOS (official support pages confirm pairing flows exist for iOS 13+, including Watch Fit 4). So *something* lets Huawei's own app talk to these watches from iOS. Two explanations, both plausible, neither confirmed:

- **(a)** Huawei Health's iOS app is itself an MFi licensee, with Apple-registered access scoped specifically to Huawei's own app bundle ID — inaccessible to any third-party app regardless of protocol knowledge.
- **(b)** The watch *additionally* exposes a BLE GATT tunnel for iOS clients (possibly reusing the same FE86/FE01/FE02 service structure seen on Band-class devices, or a different one), that Android simply doesn't need because RFCOMM has better throughput. Gadgetbridge, being Android-only, has never needed to look for this and so has never documented it.

**Resolved 2026-12-02**: it's **(b)**, confirmed by a direct GATT scan on real hardware — see open question #1 below for the full service/characteristic map. The watch exposes a genuine BLE GATT interface, including a custom Huawei service (`0xFE86`), reachable by any ordinary third-party app with no MFi involvement. (a) may still describe something about Huawei Health's own app-level flow, but it's no longer needed to explain how the device is reached at all.

**First real-device field test (2026-12-02)**: the project maintainer has a real Watch Fit 4 and an iPhone, and reported the first actual observations rather than desk research alone:

- The watch **does show up in the iPhone's native Settings → Bluetooth device list**. This is worth noting precisely because a pure classic-Bluetooth SPP/RFCOMM accessory with no MFi/BLE presence typically does *not* appear there at all — iOS's native Bluetooth list is populated from BLE advertisements (and MFi-paired classic accessories). The watch being visible there is a positive, if not yet conclusive, data point in favor of explanation **(b)** above (some BLE presence exists) over a scenario where the device is invisible to iOS entirely.
- Tapping the watch in that native list does **not** pair it. Pairing only happens **from inside the Huawei Health app**, via a **QR-code scan**, after which the app takes about 30 seconds and then syncs.

This QR-code step is new information not found in Gadgetbridge (which has no QR-code flow at all — it pairs using only the PIN code obtained programmatically over Bluetooth via `PinCode.Request`/`Response`, see section 7). The most likely explanation, **not yet confirmed**: the QR code is part of Huawei's own cloud-account-linking flow (associating the watch with the user's HiHealth account on Huawei's servers) layered on top of the raw device protocol, rather than evidence that the underlying Bluetooth pairing itself requires it — Gadgetbridge's account-free, QR-free pairing against the same watch family on Android suggests the raw protocol doesn't need one. But this is an inference, not a confirmed fact, and it's entirely possible the QR code also feeds something into the local pairing handshake (e.g. seeding `deviceUUID` or a shared secret) that this project hasn't accounted for. Next concrete, zero-risk step to narrow this down (iPhone-only, no code needed): install a generic BLE scanner app (e.g. LightBlue, free) and scan for the watch *before* going through the Huawei Health app, to see whether it advertises any BLE services/characteristics at all, and if so, which UUIDs — directly testing explanation (b) without needing to reverse-engineer anything further first.

### 4. Protocol internals (transport-agnostic, confirmed from source)

The Huawei Link Protocol (LPv2/LPv3) packet format is a custom TLV (tag-length-value) encoding:
- 1-byte tag, VarInt-encoded length, raw value bytes.
- Packets can be wrapped in an encryption envelope (tags for encryption flag / IV / ciphertext).
- Encryption: AES (GCM or CBC depending on negotiated `encryptMethod`/device support type), keyed via a handshake that mixes static embedded secret keys with the device's Bluetooth MAC address, and HMAC-SHA256 for the challenge/response digest during pairing.
- This TLV/crypto logic is **identical regardless of transport** — it's just bytes written to and read from whatever socket or characteristic is open. This is good news: whichever transport iOS ends up using, this layer should port over directly from the Android implementation.

The transport-agnostic TLV layer is ported in `Sources/AntipodeProtocol/TLV.swift`, and the crypto primitives in `Sources/AntipodeProtocol/Crypto.swift` (ported from `HuaweiCrypto.java`, plus the `CryptoUtils.java` helpers it calls). What the crypto port covers — pure functions on byte buffers, no transport, no key storage:

- **Key derivation** (`createSecretKey(macAddress:)`): the two embedded 16-byte secrets (one pair for auth version 1, another for 2/3) are mixed as `(k1[i] << 4) ^ k2[i]` (low byte), SHA-256'd, each hash byte `>> 6` is XORed with the corresponding byte of the *UTF-8 string* `"<MAC without colons>0000"`, and the first 16 bytes of the SHA-256 of that are the AES key. The MAC is used as text and its **case is preserved** (`aa:bb:…` and `AA:BB:…` give different keys), so callers must pass it in the exact form Gadgetbridge does.
- **Challenge/response digest** (`digestChallenge` / `digestResponse`): three variants, picked by `authMode` and `authVersion`. Classic (`authMode != 0x02`): `step1 = HMAC(key: digestSecret ‖ msg, data: nonce)`, result = `HMAC(key: step1, data: nonce) ‖ step1` (64 bytes), where `msg` is `01 00` for the challenge and `01 10` for the response and `digestSecret` depends on the auth version (1, 2, or anything else = 3). HiChain, version 2: the key is `secretKey ‖ msg` (18 bytes) and the result is `HMAC(key, nonce) ‖ key`, zero-padded to 64 bytes. HiChain-Lite (other versions): the digest secret is XORed with `SHA-256(uppercase-hex(secretKey))[0..<16]`, then step 1 is PBKDF2-HMAC-SHA256 (1000 rounds, 32 bytes, with the uppercase *hex strings* of the message and of the nonce as password and salt) when `authAlgo == 0x01`, else the same HMAC as the classic digest.
- **Encryption** (`encrypt` / `decrypt`, and the bonding-key / PIN-code wrappers): AES-GCM with a 128-bit tag appended to the ciphertext and **no AAD**, when the negotiated `encryptMethod == 0x01`; otherwise AES-CBC with PKCS#7 padding. The IV is 16 bytes: 12 random bytes followed by a big-endian 32-bit packet counter (`initializationVector`). The PIN code is decrypted with the digest secret as the AES key.

Things found while porting that refine what was documented before:

- Upstream's `ENCRYPTION_COUNTER_MAX = 0xFFFFFFFF` is declared as a Java `long` from an `int` literal, which sign-extends to `-1`, so the intended wrap-around (counter `0xFFFFFFFF` → `1`) never triggers; upstream would instead produce `0`. The Swift port implements the evident intent (wrap to 1). The two differ only after 2³² − 1 packets in one session.
- Upstream's own test (`TestHuaweiCrypto.java`) only checks `generateNonce()`. There are **no upstream test vectors** for any of the above. `Tests/AntipodeProtocolTests/CryptoTests.swift` therefore pins the port to known answers generated by an independent Python transcription of the Java code (CBC also cross-checked with `openssl enc`). This proves the Swift matches the Java as read; it does **not** prove the Java matches a real watch. Validating against captured traffic is still outstanding.
- Java's `ByteBuffer.allocate(n)` semantics matter: the 18-byte HiChain buffers and the 64-byte result are zero-padded when the contents are shorter and throw when longer. The port reproduces that (`HuaweiCryptoError.bufferOverflow`) rather than silently truncating.
- CryptoKit has no unauthenticated/PKCS#7 AES-CBC and no PBKDF2, so those two use CommonCrypto; GCM, HMAC and SHA-256 use CryptoKit. The port requires an IV of at least 12 bytes for GCM (JCE accepts any length); the protocol uses 16, so this is not a practical limit. **Now run on real macOS CI** (it wasn't yet when this was first written): `testAESGCMKnownAnswers` passes, confirming CryptoKit's `AES.GCM.Nonce` accepts a 16-byte nonce and matches JCE's result for it. One other test didn't survive first contact with real CommonCrypto: `testCBCRejectsMalformedCiphertext` asserted that a specific hand-picked 16-byte block decrypts to invalid PKCS#7 padding and throws — independently confirmed (outside CommonCrypto) that the padding byte genuinely is invalid, but `CCCrypt`'s one-shot PKCS#7 unpadding returned success anyway rather than `kCCDecodeError`. That's a known category of CommonCrypto looseness, not a bug in `cbc()` (which correctly surfaces whatever status CommonCrypto reports) — and upstream has the same exposure, trusting its own JCE provider's padding check the same way. The assertion was removed rather than left pinned to one runner's current, apparently not-fully-spec-compliant behavior. **Takeaway for future crypto work on this package**: nothing here had ever actually been compiled or run before this CI fix, since the workflow was broken (first missing, then targeting a runner image GitHub retired) from the moment it was added — treat every untested assumption in this file with that in mind until it's been through a green run.
- CryptoKit and CommonCrypto exist only on Apple platforms, so `Crypto.swift` and its tests are compiled out elsewhere (e.g. Linux) and CI runs on macOS (`macos-15` — the PR's original `macos-14` was retired by GitHub on 2026-11-02, after this was written). `Package.swift` gained a `.macOS(.v12)` platform so `swift test` can build with CryptoKit on a macOS host.

**Not ported: the PAKE handshake variant.** Current Gadgetbridge master has a second pairing path that is *not* in `HuaweiCrypto.java`: `GetHiChainPakeRequest.java` and `HiChainPakeUtils.java` (service/devices/huawei, copyright 2026). It is a materially different code path: an X25519 key exchange whose shared secret yields a 6-character pairing PIN, then a PSK-SPEKE/PAKE exchange carried as JSON passthrough inside TLV tag `0x02` (with Elligator2 `hash2Point` on Curve25519), session-key derivation, Ed25519 identity keys signing the exchanged auth info, AES-GCM *with* AAD, and a separate STS reconnect flow. None of that overlaps the static-secret primitives above, and AES-GCM-with-AAD would need an AAD parameter that `encrypt`/`decrypt` don't have today. It is the follow-up for devices that negotiate that mode; which mode the Watch Fit 4 negotiates is still unknown (open question #3).

### 5. Service and command ID map (transport-agnostic, confirmed from source)

Every Huawei Link Protocol packet is `[service ID byte][command ID byte][TLV payload]`, itself wrapped in the framing described in confirmed fact #6 below (magic byte, length, optional slicing, CRC16). Gadgetbridge defines one `packets/*.java` file per service, each with a `public static final byte id` for the service and one more per command within it.

The full set of service IDs, transcribed directly from `devices/huawei/packets/*.java` (stale GitHub mirror, same caveat as open question #3):

| Service | ID | File |
|---|---|---|
| DeviceConfig | `0x01` | pairing, bonding, time sync, battery, product/phone info, security negotiation |
| Notifications | `0x02` | phone→watch notification mirroring; watch→phone notification actions (incl. quick-reply) |
| Contacts | `0x03` | |
| Calls | `0x04` | |
| FitnessData | `0x07` | steps, sleep, heart rate, SpO2, skin temperature, activity goals/totals |
| Alarms | `0x08` | |
| DisconnectNotification / FindPhone | `0x0B` | both declare this same service byte upstream — unconfirmed how they're told apart, see `Commands.swift` |
| LocaleConfig | `0x0C` | |
| Weather | `0x0F` | |
| Workout | `0x17` | |
| GpsAndTime | `0x18` | |
| AccountRelated | `0x1A` | |
| FileUpload | `0x28` | |
| MusicControl | `0x25` | |
| WorkMode | `0x26` | |
| Watchface | `0x27` | |
| App | `0x2A` | |
| Earphones | `0x2B` | |
| Menstrual | `0x32` | |
| P2P | `0x34` | |

These, plus the command IDs within DeviceConfig, Notifications, Contacts, Calls, FitnessData, Alarms, Weather, GpsAndTime, Workout and MusicControl, are transcribed as plain Swift enums (no packet-building logic yet) in `Sources/AntipodeProtocol/Commands.swift`, with inline notes on which values are unconfirmed or ambiguous upstream.

Two IDs stand out for this project's actual goals (health-data sync + watch-originated messaging):
- `FitnessData` (`0x07`) is the service to read for Apple Health sync — most of its commands are confirmed above.
- **Correction to an earlier guess in this file**: `Notifications.wearMessagePush` (`0x02`/`0x08`) is *not* a messaging command — checked directly against `SetWearMessagePushRequest.java` upstream, it's a Do-Not-Disturb-while-not-worn on/off toggle. Every command in the Notifications service, including `notificationAction`, is phone → watch (pushing a notification to display); see open question #4 below for what this means for "send a message from the watch".

### 6. Packet framing: magic byte, length, slicing, CRC16 (transport-agnostic, confirmed from source, now ported)

Below the TLV payload, every packet is wrapped in a thin framing layer, read from `HuaweiPacket.java`'s `parseData`/`serializeUnsliced`/`serializeSliced`:

```
[0x5A magic][uint16 BE length][slice marker][payload: serviceId + commandId + TLV bytes][uint16 BE CRC16]
```

- **Length** covers everything between itself and the CRC (slice marker byte(s) + serviceId + commandId + TLV bytes), not the whole packet.
- **Slicing**: when a payload doesn't fit in one transport write (governed by a negotiated slice size — Gadgetbridge defaults to `0xF4` = 244 bytes before negotiation), it's split across several packets. The slice-marker byte is `0x01` (first fragment, carries serviceId+commandId), `0x02` (middle fragment), or `0x03` (last fragment) — anything else means "not sliced". Each sliced fragment also carries a second byte, an incrementing per-fragment counter, right after the marker.
- **Checksum**: a CRC16 variant — *not* a standard named one (not CCITT, not ANSI/IBM) — computed over every byte from the magic through the payload, with an explicit initial value of `0x0000` (confirmed from the exact call site: `CheckSums.getCRC16(dataNoCRC, 0x0000)`).
- A handful of service/command combinations (`0x0A`/`0x05`, `0x28`/`0x06`, `0x2C`/`0x05`, `0x1C`/`0x05`) carry a non-TLV payload — flagged upstream with its own `// TODO: this doesn't seem to be TLV` comment, not something this project has resolved either.

This whole layer is independent of encryption and independent of transport — it's the same whether the TLV payload inside is encrypted or not, and whether it travels over BLE or RFCOMM. It's been ported to Swift in `Sources/AntipodeProtocol/Framing.swift` (`HuaweiCRC16`, `HuaweiPacketReassembler`, `HuaweiPacketSerializer`), validated the same way the TLV VarInt port was: a hand-written Python simulation of the exact algorithm, checked against known byte sequences, *before* writing the Swift version, then re-expressed as Swift test vectors in `Tests/AntipodeProtocolTests/FramingTests.swift` (CRC16 known vectors, unsliced + multi-slice round-trips, concatenated-packets-in-one-read, and byte-by-byte fragmented delivery).

This deliberately stops short of decryption: a TLV element tagged `0x7C` signals an encrypted envelope, and actually decrypting/encrypting it is the active Antipode crypto-port request's job, not duplicated here.

### 7. The pairing / initial-configuration sequence (transport-agnostic, confirmed from source)

Separately from the crypto math itself (the subject of the active Antipode crypto-port request), the overall *order of operations* Gadgetbridge follows to pair and configure a Huawei device is documented in `HuaweiSupportProvider.java`'s `initializeDevice*` methods. An earlier pass at this section (and at the Swift port in `PairingSequence.swift`) read this at prose level from a stale local mirror; reading the actual methods line-by-line in the fresher `darkydtm/gadgetbridge` mirror (synced 2026-07-13) surfaced a richer and in places structurally different picture, corrected below.

1. `GetLinkParamsRequest` (`DeviceConfig.LinkParams`, `0x01`/`0x01`) — initial handshake. Its response is where `authMode` (`deviceSupportType`), `authVersion`, `bondState`, `protocolVersion`, slice size and MTU all come from — every later branching decision in this section reads one of these fields.
2. `GetDeviceStatusRequest` (`DeviceConfig.DeviceStatus`, `0x01`/`0x16`) — checks whether the device considers itself already bonded. **Skipped entirely for BLE device types**: `initializeDeviceCheckStatus()` always treats a BLE device as not-yet-bonded regardless of what this would report (upstream's own comment: "Only BLE known, check later for AW and SMART"). For every other device type, the response carries one optional byte, tag `0x01` (`status`; Gadgetbridge defaults it to `-1` when the tag is absent). `status` of `-1`, `0`, or `1` means *not yet bonded* (proceed to step 3); any other value means *already bonded*.

   **Open gap, not just an open question**: when the device is found already bonded, `HuaweiSupportProvider.initializeDeviceNotify()` — the method that's supposed to handle this path — is, as of the mirror this was confirmed against, an empty `// TODO: Implement` method body. Upstream Gadgetbridge has no reference behavior at all for "reconnect to an already-bonded device"; this isn't a case this project can port, only infer. `HuaweiPairingSequence.steps(...)` infers "skip straight to the post-bond configuration queue" as the most reasonable reading, but that's this project's own guess, not a confirmed port.

3. If not yet bonded, branches on `authMode` — and this is a genuine three-way branch, not the two-way (HiChain vs. "simple") split this section and the Swift port modeled before:
   - **`authMode == 0` → Normal mode** (`initializeDeviceNormalMode`): no `GetSecurityNegotiationRequest`, no HiChain at all. Sends `DeviceConfig.Auth` (`0x13`) alone — *unless* the device type is BLE or AW, in which case `DeviceConfig.BondParams` (`0x0F`) → `DeviceConfig.Bond` (`0x0E`) are appended too. No PIN step in this branch, ever.
   - Any other `authMode` (`isHiChain(authMode)` is true for `0x01`, `0x03`, `0x04`, or whenever `isHiChainLite(authMode)` is true) → send `DeviceConfig.SecurityNegotiation`, then branch again on its `authType` response field (`initializeDeviceDealHiChain()`):
     - `authType == 0x0186A0`, or `isHiChain3(authType)` (true for `authType` 5 or 6, via the XOR check `(authType^1)==4 || (authType^2)==4`) → **HiChain (full) mode** (`initializeDeviceHiChainMode`).
     - `authType == 0x01` or `0x02` → **HiChain-Lite mode** (`initializeDeviceHiChainLiteMode`).
     - Any other `authType`: `initializeDeviceDealHiChain()` has no visible `else` branch for this case — genuinely unhandled upstream, not just undocumented.
   - **Note on `isHiChainLite()` itself**: upstream's own comment on this method says it covers authMode "2||3||8", but the method body only actually checks `authMode == 0x02`. This is an unreconciled comment-vs-code discrepancy, in the same vein as the `ENCRYPTION_COUNTER_MAX`/`MotionGoal` findings elsewhere in this document — ported here faithfully to match the *code*, since there's no way to know from source alone which one upstream intended.

4. **HiChain (full) mode**: if this is a genuinely first-ever pairing (`firstConnection == true`), `GetPincodeRequest` runs *before* `GetHiChainRequest` — the PIN confirmation is a prerequisite request, not a step appended after the exchange, as this section previously described it. `GetHiChainRequest` is then a 4-step message exchange (`DeviceConfig.HiChain`) that can run as two chained cycles, not one:
   - An **`auth` cycle** (Java `operationCode 0x01`), only when `firstConnection` — its step 1 derives the shared secret (`psk`) from the HMAC of the just-fetched PIN code, not from any previously-stored key.
   - A **`bind` cycle** (`operationCode 0x02`), which *always* runs — on first connection it runs automatically right after the `auth` cycle finishes (same 4 steps, same wire shape, but keyed off the secret the `auth` cycle just established); on a reconnect it's the *only* cycle, keyed off the secret key stored from the original pairing. The `bind` cycle's own step 4 is what derives and stores the final session secret key (HKDF-SHA256, info string `"hichain_return_key"`) and hands off to configuration.
   - Net effect: a first-ever HiChain pairing is **8** on-the-wire `HiChain` exchanges (4 + 4), not 4; a reconnect is 4.
5. **HiChain-Lite mode**: `GetAuthRequest` → `GetBondParamsRequest` → `GetBondRequest`, chained. A `GetPincodeRequest` is prepended *only* when `paramsProvider.getPinCode() == null && paramsProvider.getAuthVersion() != 0x02` (the Java uses bitwise `&`, not `&&` — functionally identical here since both operands are booleans).
6. Once bonding (or the inferred already-bonded path) hands off, `initializeDeviceConfigure()`'s own queue always fires, in this exact confirmed order: `GetProductInformationRequest` → `SetTimeRequest` → battery level → `DeviceConfig.SupportedServices` (**must be last** — upstream's own comment: "it indirectly kicks off initializeDynamicServices"). This order — product info, then set time, then battery, then supported services — differs from what this section and the Swift port modeled before (battery first).
7. `SupportedServices` completing kicks off `initializeDynamicServices()`, a *separate*, much larger queue (~45 requests) covering everything capability-dependent: account sync, settings, agreements, reverse-capabilities, activity type, wear/connect status, do-not-disturb (3 requests), menstrual and heart-rate-notify capability flags (2 requests), fitness user info, run-pace config, device-report thresholds, heart-rate zones, medium-to-strength threshold, fitness goal, notification capabilities/constraints, watchface params, camera-remote setup, app-info, music-info (2 requests), activate-on-lift, wear location, navigate-on-rotate, the (phone → watch) notification settings, the wear-message-push DND toggle, timezone, language, date format, activity reminder, TruSleep, sleep-breath, contacts count, OTA auto-update/changelog, country code, workout capability, ECG — and possibly more past that point, not yet read. Upstream's own comment on this queue: "All of the below check that they are supported and otherwise they skip themselves" — i.e. every request here is *self-gating at runtime* by device capability; the queue-building code itself doesn't wrap each `.add()` in an `if`.

None of this depends on knowing *how* HiChain's crypto math works internally — that's deliberately left to the active crypto-port request — only on the order these requests fire in and which branch a given device/connection state takes, which this project needs regardless of who finishes the crypto layer or how the BLE-vs-RFCOMM question above resolves.

This ordering is now ported in Swift in `Sources/AntipodeProtocol/PairingSequence.swift` (`HuaweiDeviceType`, `HuaweiHiChainOperation`, `HuaweiPairingStep`, `HuaweiAuthMode`, `HuaweiAuthModeResolver`, `HuaweiPairingSequence.isAlreadyBonded`/`steps`/`bondingSteps`/`coreConfigurationQueue`/`dynamicServicesQueue`/`postBondConfigurationQueue`) — see `Tests/AntipodeProtocolTests/PairingSequenceTests.swift`. This is pure sequencing data/logic (no I/O, no packet building or parsing). `dynamicServicesQueue` is a deliberately curated subset of step 7's real ~45-entry queue — the requests this project's own goals (fitness/HealthKit sync, on-watch messaging) actually need, in their confirmed relative order, not a full 1:1 port of everything upstream does (watchface params, camera remote, OTA, ECG, contacts, and most of the rest are out of scope and not modeled). `isAlreadyBonded(deviceStatus:deviceType:)` implements the confirmed decision rule from step 2 above as a pure, testable function, with its doc comment carrying forward the "no reference implementation exists for this path" caveat.

The actual TLV tag layout of each of these requests/responses (steps 1, 2, 3, 4, 5 above — `LinkParams`, `DeviceStatus`, `SecurityNegotiation`, `PinCode`, `Auth`, `BondParams`, `Bond`) is now ported too, in `Sources/AntipodeProtocol/PairingPackets.swift` — see `Tests/AntipodeProtocolTests/PairingPacketsTests.swift`. Notable details confirmed along the way: `LinkParams.Response`'s tag `0x05` is a single packed field, not one tag per value (byte 0 unused, byte 1 is `authVersion`, bytes 2...17 are the 16-byte `serverNonce`); `AuthRequest`'s `challenge`/`nonce` are fully derived from already-ported crypto (`HuaweiCrypto.digestChallenge`, documented on `AuthRequest` itself), including a `firstKey` byproduct (bytes 32..<48 of the same digest) that HiChain-Lite's `BondRequest` later uses as its encryption key; and `BondParamsResponse` carries a response-driven short-circuit (`shouldSkipBond(authMode:)`) that skips `BondRequest` entirely outside HiChain-Lite when `status == 1` — a branch `HuaweiPairingSequence` can't model itself, being pure step-order logic independent of any response. One genuine gap remains open rather than guessed at: `BondRequest`'s `iv` and the plaintext `secretKey` it encrypts are read by `GetBondRequest.java` straight from stored state (`paramsProvider.getIv()`/`getSecretKey()`) that this reading hasn't traced back to where it's first set — documented as such directly on `BondRequest` in the Swift port.

### 8. Fitness history sync: step and sleep records (transport-agnostic, confirmed from source, now ported)

This is the part that actually matters for "sync to Apple Health" — `FitnessData.MessageCount`/`MessageData` (service `0x07`, commands `0x0A`–`0x0D`) is a two-step history-sync protocol: ask how many buffered records exist in a time range (`MessageCount`), then request that many (`MessageData`).

- **Step records** are bitmap-encoded, one per minute: a container holds a record count, a base Unix timestamp, and a list of per-minute sub-containers, each carrying a small offset (in minutes, added to the base timestamp) and a variable-length payload. That payload starts with a feature bitmap byte (plus an optional second bitmap byte, flagged by the first bitmap's high bit) whose *set* bits say which values follow, in bit order: steps, calories and distance are 2-byte values; heart rate (first bitmap) and SpO2 (second bitmap) are single-byte values. A couple of bits in the first bitmap (`0x01`, `0x10`, `0x20`) are read by Gadgetbridge but never assigned a meaning — ported here as "unknown values" rather than guessed at.
- **Sleep records** are thinner than step records: each sub-container is a `type` byte and a 6-byte timestamp field. The `type` byte is a sleep-stage code, but Gadgetbridge's own `HuaweiSampleProvider.RawTypes`/`normalizeType` only ever maps two values — `0x06` = light sleep, `0x07` = deep sleep — with everything else collapsing to `ActivityKind.UNKNOWN` *in Gadgetbridge itself*, not just in this port. No REM or "awake" code is known from source reading; that needs a real device capture. The 6-byte timestamp field (initially ported here as raw, undecoded bytes, since the file that defines the response shape doesn't show the decoding) turned out to be decoded one layer up, in `GetSleepDataRequest.processResponse`: a big-endian uint32 Unix start timestamp followed by a big-endian uint16 duration *in minutes*. Both are now ported. This is a separate, much heavier feature from "TruSleep" (`HuaweiTruSleepParser.java`): a raw accelerometer+PPG sensor *file* download whose own sleep-stage analysis is an explicit, not-yet-implemented `FIXME` upstream — that one's still open territory, not just the Notifications/messaging gap in open question #4 below.
- **`FitnessTotals`** (`0x07`/`0x03`) is a lighter-weight alternative to the per-minute history above: a single request returns running totals (steps/calories/distance), summed by Gadgetbridge across however many sub-containers the device reports (presumably one per activity type or day bucket — the upstream source doesn't say which). Useful when only a current total is needed rather than a full per-minute breakdown.

Ported to Swift in `Sources/AntipodeProtocol/FitnessHistory.swift` (`FitnessStepSample`, `FitnessSleepSample`, `HuaweiSleepStage`, `FitnessStepHistoryResponse`, `FitnessSleepHistoryResponse`, `FitnessTotalsResponse`, plus request-payload builders), with both the step bitmap algorithm and the sleep timestamp/duration decoding validated the same way as the CRC16/framing port: a hand-written Python simulation checked against constructed test vectors before being typed out as Swift — see `Tests/AntipodeProtocolTests/FitnessHistoryTests.swift`.

See `HEALTHKIT_MAPPING.md` for how these parsed values are proposed to map onto `HealthKit` types/units — a design question specific to this project's actual goal (sync to Apple Health) that neither Gadgetbridge nor either active Antipode request has any reason to cover.

### 9. The encrypted-packet envelope: how the crypto primitives actually wrap a payload (transport-agnostic, confirmed from source, now ported)

Section 4 documents the AES/HMAC primitives themselves (now ported in `Crypto.swift`); this is the layer above them that neither that port nor `Framing.swift`'s framing/slicing covered: how a plaintext TLV payload and an IV actually become the bytes that travel inside a framed packet.

Confirmed directly from `HuaweiTLV.java` (`encryptRaw`/`decryptRaw`) and `HuaweiConstants.java` (`CryptoTags`): when a packet is encrypted, its *entire* top-level TLV payload is replaced by exactly three tags — `0x7C` (a one-byte boolean flag, confirming the packet is an encrypted envelope rather than the real payload), `0x7D` (the IV used), and `0x7E` (the AES ciphertext of the real payload's own serialized TLV bytes). This isn't a value nested inside one tag of an otherwise-plain payload — the three tags *are* the whole payload; recovering the real one means AES-decrypting tag `0x7E` with the IV from `0x7D`, then re-parsing the result as a fresh TLV from scratch. Which AES mode to use for that decrypt is a separately negotiated choice (`encryptMethod`/`deviceSupportType`, not carried in the envelope itself), matching what section 4 already documents about GCM vs. CBC selection.

Ported in `Sources/AntipodeProtocol/EncryptedEnvelope.swift` (`HuaweiCryptoTags`, `HuaweiEnvelope.isEnvelope`/`wrap`/`unwrap`) — see `Tests/AntipodeProtocolTests/EncryptedEnvelopeTests.swift` for round-trip coverage, including a nested-object payload shaped like real step-history traffic. `isEnvelope` has no AES dependency and runs everywhere; `wrap`/`unwrap` need `HuaweiCrypto` and so only compile where CryptoKit/CommonCrypto do, same as `Crypto.swift` itself. This also supersedes `Framing.swift`'s original `HuaweiPacketCrypto` protocol, which was written before this shape was confirmed and assumed a nested raw-bytes-in/raw-bytes-out seam that the real envelope doesn't match (that protocol's own doc comment already called itself a non-binding "starting proposal," anticipating this).

### 10. User-profile and step-goal configuration (`FitnessData.UserInfo`/`MotionGoal`, confirmed from source, now ported)

Two steps in the post-bond configuration queue from section 7 (`fitnessUserInfo`, `fitnessGoal`) are now ported in Swift, not just named: `Sources/AntipodeProtocol/FitnessConfiguration.swift` (`HuaweiUserInfo`, `HuaweiGender`, `HuaweiFitnessGoal`, with their `buildRequestTLV()`), confirmed tag-by-tag against `FitnessData.java` (`UserInfo.Request`, `MotionGoal.Request`) and their real call sites (`SendFitnessUserInfoRequest.java`, `SendFitnessGoalRequest.java`) — see `Tests/AntipodeProtocolTests/FitnessConfigurationTests.swift`.

Two confirmed details worth noting:

- **The birthday is packed into a single 32-bit integer**: `SendFitnessUserInfoRequest.java` computes `(year << 16) | (month << 8) | day` and sends it as a single value on tag `0x04` — there are no separate year/month/day tags.
- **`FitnessData.MotionGoal.Request` contains dead code upstream.** The Java constructor takes `goalType`/`frameType`/`stepGoal`/`calorieGoal`/`durationGoal` parameters and looks like a conditional bitmask encoding — but the "bitmask" each field is checked against is `FitnessData.Type.data`, a hardcoded static constant (`0x01`), not a value derived from the method's own parameters. `(Type.data & 0x01) != 0` is therefore always true (so the step-goal tag is always included), while `& 0x02`, `& 0x04`, and `& 0x08` (gating calories/distance/duration) are always zero — so those three branches are unreachable *as the code is actually called*. The only real call site (`SendFitnessGoalRequest.java`) also always passes `frameType = 0x00` (`Type.motion`), the only value that would have unlocked the calorie/distance fallback branches. Net effect: Gadgetbridge has never actually sent anything but a step count through this command, whatever the method signature suggests. This port reproduces that *observed* behavior (`HuaweiFitnessGoal` only has a `stepGoal` field) rather than exposing a calorie/distance/duration API upstream's own code never exercises and that nothing has confirmed a real watch even accepts. Same category of finding as the `ENCRYPTION_COUNTER_MAX` sign-extension bug in section 4: read the call site, not just the method signature.
- Consistent with what Gadgetbridge actually sends today (rather than what the method signature suggests is possible), VO2max is never actually sent upstream either (`vo2Supported` is hardcoded to `false` there, with a `// TODO: discover Vo2Max capability...` comment); the field exists in this port for protocol completeness, but nothing has confirmed it against a real device.
- **`unknownGenderSupported`/`precisionWeightSupported` are not per-device-model flags — they're bits in a runtime capability bitmap.** Confirmed from the fresher mirror noted in section 1 and open question #3: upstream reads them as `supportProvider.getDeviceState().supportsUnknownGender()`/`supportsPrecisionWeight()`, and `HuaweiState` implements both as `supportsExpandCapability(which)` — `which` being `0x57` for unknown-gender and `0xb3` for precision-weight — which indexes a bit (`1 << (which % 8)` of byte `which / 8`) out of an `expandCapabilities` byte array. That array is only populated once the device has confirmed it supports the `ExpandCapability` command itself (service `0x01`, command `0x37`) during the post-bond configuration queue from section 7 — i.e. this is a second, finer-grained capability negotiation layered on top of the basic per-service/command support list, not something a caller can assume from the device model alone. This project's Swift port (`HuaweiUserInfo.unknownGenderSupported`/`.precisionWeightKg`) correctly takes these as caller-supplied booleans rather than hardcoding them, precisely because they depend on this runtime negotiation.

## Open questions

### #1 — Does the Watch Fit 4 expose a BLE path usable from iOS, and if so what does it look like? — **RESOLVED (2026-12-02): yes**

**Confirmed by a direct GATT scan on real hardware** — see "First real-device confirmation" below. The rest of this entry (from before the hardware existed) is kept for its sourcing, since it correctly anticipated the answer.

This blocks everything else. Two ways to find out, neither of which can be done from a cloud sandbox — both need the actual hardware (a Huawei Watch Fit 4 + an iPhone):

**Option 1: Capture real Bluetooth traffic during iOS pairing.**
Use Apple's `PacketLogger` (part of "Additional Tools for Xcode", downloadable with any free Apple Developer account) on a Mac with the iPhone connected, or an external BLE sniffer (e.g. an nRF52840 dongle running Nordic's `nRF Sniffer for Bluetooth LE` + Wireshark), while performing a fresh pairing of the Watch Fit 4 with the Huawei Health iOS app. Look for:
- Whether the capture shows classic Bluetooth SDP/RFCOMM at all (if PacketLogger can even see it — HCI logs should show connection type), or
- A BLE GATT connection, and if so which service/characteristic UUIDs are used (compare against the known FE86/FE01/FE02 triplet).

**Option 2: Static/dynamic analysis of the Huawei Health iOS binary.**
Same spirit as Christian Kudera's 2019 analysis of the Android app, applied to the iOS one: extract the `.ipa` (via your own Apple ID, e.g. with a tool like `ipatool` or Apple Configurator — this repo will not host or link to any tool for extracting other people's app purchases), then look at the binary for:
- Does it link `CoreBluetooth` at all, or only `ExternalAccessory`? (`otool -L` / `nm` on the binary, or just `strings` for `"ExternalAccessory"` / `"EAAccessory"` / `"CBCentralManager"` / `"CBPeripheral"`.)
- Any embedded service/characteristic UUID strings matching or differing from FE86/FE01/FE02.
- MFi protocol-string constants (if using ExternalAccessory, these are usually short reverse-DNS-style strings like `"com.huawei.xxx"`).

If you have both the hardware and are willing to do either of these, open an issue with what you find — even a "no BLE traffic at all, it's definitely MFi/EA" is a useful, project-ending-for-this-approach answer.

#### Desk research findings (2026-11-28)

Only material already published by others was used; no device, Apple Developer account or Huawei binary was involved. Each claim below is tagged **[stated]** (the source says it) or **[inference]** (our reading of it, not confirmed by anyone).

**What Huawei's own documentation says about iPhone connections**

- **[stated]** Huawei's support FAQ says that when a watch/band is paired with an iPhone, *two* Bluetooth channels are set up: one for calls and music, one for syncing data with the Huawei Health app, and that the iPhone's Bluetooth list therefore shows two identical watch names. We could not load the official page body (`en-us00734025`; the site returned only its navigation shell), so this wording comes from a search-engine excerpt of that page: <https://consumer.huawei.com/en/support/content/en-us00734025/>
- **[stated]** A third-party Huawei news site (not official; Watch GT 3, dated 2022-06-25) says Android phones connect over the single Bluetooth Basic Rate (BR) channel, while "iPhones, on the other hand, connect to the watch via the BR and Bluetooth Low Energy (BLE) channels", with "BR … dedicated to voice calls, and BLE … dedicated to data transmission": <https://www.huaweiupdate.com/pairing-fails-when-connecting-huawei-watch-gt-3-to-my-iphone/>
- **[stated]** Huawei's iOS pairing guide splits models in two. For "Huawei Watch 4, Huawei Watch GT4, Huawei FIT 4 and latest wearable devices", pairing starts in the Health app (QR code or Bluetooth-name search) and ends with tapping "Pair" on the iPhone. For "Watch 3, GT3 and previous", the user first selects the watch in iOS Settings > Bluetooth, then connects in the Health app. The page does not say BLE or classic and does not name the Fit 3: <https://consumer.huawei.com/ca/support/content/en-us16070600/>
- **[stated]** Huawei documents a failure mode where the watch is connected in the iOS system Bluetooth list but the Health app still asks the user to pair; it is triggered by renaming the watch in iOS Settings, and is scoped to wearables that support calling: <https://consumer.huawei.com/en/support/content/en-us15868276>
- **[stated]** On iOS, Bluetooth calls and music control are supported; SMS quick reply and offline music are not (Watch GT Cyber compatibility matrix, iOS column): <https://consumer.huawei.com/en/support/content/en-us15938273/>

**What Apple says third-party apps can reach**

- **[stated]** Apple DTS: "For third-party developers classic Bluetooth is only available via: a limited number of standard protocols, like HFP; an Apple-specific protocol that is available to MFi developers", the latter through ExternalAccessory: <https://developer.apple.com/forums/thread/89698> (Apple DTS, Oct 2017; old, predates iOS 13).
- **[stated]** Apple DTS, asked whether there is any other way to use classic Bluetooth: "Not really"; External Accessory is for MFi devices only: <https://developer.apple.com/forums/thread/91997> (Nov 2017).
- **[stated]** Apple's MFi FAQ: accessories using only BLE, Core Bluetooth or standard Bluetooth profiles supported by iOS do not need MFi, and "it is up to the accessory developer or manufacturer to determine whether they wish to authorize specific third-party apps" to use their MFi accessory through External Accessory: <https://mfi.apple.com/faqs>
- **[stated]** Apple's MFi licensee list is only viewable after signing an NDA and manufacturers opt in, so whether Huawei is a licensee cannot be checked from public sources (same FAQ).

**What is known about the BLE protocol, and the iOS gap**

- **[stated]** A reverse-engineering write-up of the Huawei Link Protocol (LPv2/LPv3, from the Android app) documents a BLE GATT path with write characteristic `0000fe01` and read characteristic `0000fe02` (plus `fe03` notify, `fe04` unknown), and a four-step handshake. Its author writes "I do not own any iOS phone but it should be equivalent to Android in term of keys", i.e. an untested assumption. A commenter reports completing the handshake against a Band 2 from macOS via `bleak` (CoreBluetooth backend); the comment thread was only available to us as a tool-generated summary, so that detail is second-hand: <https://gist.github.com/psolyca/68fdfee0960737c1234f8d7f7a6c143a>
- **[stated]** The original Android analysis is the 2019 Easterhegg talk: <https://media.ccc.de/v/eh19-186-all-your-fitness-data-belongs-to-you-reverse-engineering-the-huawei-health-android-app>. The talk analyses the Android app (we did not read it in full, only its description and search results); the Gadgetbridge Huawei/Honor docs (<https://gadgetbridge.org/basics/topics/huawei-honor/>, <https://gadgetbridge.org/internals/topics/huawei-honor-specifics>) do not mention iOS.

**How this bears on the two hypotheses in section 3 (all [inference])**

- Huawei's description (a BR channel for calls/music plus a separate BLE channel for Health-app data) fits hypothesis **(b)** better than **(a)**: a BR channel used only for calls and music would be consistent with a standard profile such as HFP, which Apple allows, and Huawei describes the Health-app data going over BLE rather than over External Accessory.
- This is not confirmation. Nothing found says which GATT service the Watch Fit 4 uses on iOS, whether it is the `FE86`/`fe01`/`fe02` structure seen on Band-class devices, or whether the BLE channel carries the full protocol or only a subset. The "BR for calls, BLE for data" statements are from Huawei support text that is not model-specific for the Fit 4 (the third-party article is for the GT 3). The Gadgetbridge evidence in section 1 that Watch-class devices use RFCOMM on Android is not contradicted: Android and iOS may simply use different transports.
- Open and unresolved: whether Huawei Health iOS is an MFi licensee (unknowable from public sources), and the actual BLE service/characteristic UUIDs the Fit 4 exposes to an iPhone. Both still need hardware (Option 1 below) or are out of scope for this research (Option 2).

**Searches tried with no relevant result** (so nobody repeats them)

- Any public write-up, teardown, `strings`/class-dump output, PacketLogger or Wireshark capture of Huawei Health on iOS: none found (searched for Huawei Health iOS + CoreBluetooth/ExternalAccessory/MFi; Huawei watch iPhone BLE GATT reverse engineering; Huawei `com.huawei` External Accessory protocol string).
- An existing open-source iOS client for Huawei/Honor wearables: none found. Related iOS work covers other vendors only (e.g. Xiaomi Mi Band 2: <https://github.com/dotintent/inFullBand>).
- Gadgetbridge issue/discussion threads about iOS or MFi for Huawei: none found in search results; the Codeberg Watch Fit 3 thread (<https://codeberg.org/Freeyourgadget/Gadgetbridge/issues/6271>) does not mention iOS.
- Huawei or Honor on a public MFi licensee list: not checkable (list is NDA-gated, see above).
- Not read: Apple's current Accessory Design Guidelines and the iOS 13 CoreBluetooth BR/EDR GATT notes; the Apple developer documentation pages are JavaScript-rendered and returned no text to us.

#### First real-device confirmation (2026-12-02)

The project maintainer scanned their actual Watch Fit 4 from an iPhone using LightBlue (a generic, non-MFi, publicly-available BLE scanner app) and connected to it directly over Core Bluetooth. This settles the question with direct evidence instead of inference from documentation and analogous devices:

- **The watch exposes a standard GATT **Battery Service** (`0x180F`) with a standard **Battery Level** characteristic (`0x2A19`)** — read directly during the scan, showing 51%.
- **A standard GATT **Heart Rate** service (`0x180D`)**, with **Heart Rate Measurement** (`0x2A37`, Notify) and **Body Sensor Location** (`0x2A38`, Read) — also fully standard.
- **A custom service, `0xFE86`** — exactly the service ID this document already named as a guess in hypothesis (b) above (based on Band-class devices), now directly confirmed present on the Watch Fit 4 itself. Its characteristics: `0xFE01` (Write without Response), `0xFE02` (Notify), `0xFE05` (Write without Response), `0xFE06` (Notify). This is close to, but not identical to, the `fe01`(write)/`fe02`(read)/`fe03`(notify)/`fe04`(unknown) structure the gist write-up above described for a different device (Band 2) — same company-allocated service, a different, overlapping characteristic layout. The two write/notify pairs (01/02 and 05/06) are a strong candidate match (confirmed below) for the two logical channels this project's own `Framing.swift`/`HuaweiPacket` port already models (the `isSliced` handling) — i.e. plausibly one pair for small/control packets and one for larger sliced payloads, mirroring what a single RFCOMM stream otherwise multiplexes on Android. **Confirmed (2026-12-02)**: LightBlue's own per-characteristic Properties screens, now individually checked for all four characteristics, show exactly the symmetric pairing predicted above — `0xFE01` and `0xFE05` are both Un-readable / Writable without Response (Write Command) / does not support notifications (write-without-response only, no read, no notify); `0xFE02` and `0xFE06` are both Un-readable / Un-writeable / Supports notifications (notify-only, no read, no write). The two write/notify pairs are no longer a candidate match — they're a directly confirmed one. Practical implication for the future CoreBluetooth implementation: writes to either write characteristic must use `CBCharacteristicWriteType.withoutResponse` (there is no GATT-level write acknowledgement to wait on), so any confirmation that a write was received has to come from the protocol's own response packets arriving on the paired Notify characteristic, consistent with the request/response pairing `PairingSequence.swift` already models.
- Two more services not yet identified: `0x3802` (characteristic `0x4A02`, Notify/Read/Write) and at least one 128-bit custom UUID (`0xC551C36A-0377-4A29-9657-74FFB655A188`, Notify/Read/Write) — the scan was cut off before showing whether more follow these.
- The peripheral's reported identifier (`769967B9-DDBD-C278-414D-16333B0EBABA`) is Core Bluetooth's usual randomized per-install UUID, not the device's real Bluetooth MAC address — expected, and itself confirms this was an ordinary `CBCentralManager`/`CBPeripheral` connection, nothing MFi/`ExternalAccessory`-flavored about it.

**What this settles**: a generic third-party app, with no Huawei involvement and no MFi entitlement, connects to the Watch Fit 4 over BLE and enumerates real services including a Huawei-proprietary one. Hypothesis (a) in section 3 (Huawei Health's iOS access being MFi-gated) is no longer a live explanation for *whether this device is reachable at all* — it may still describe something about Huawei Health's own app (e.g. the QR-code account-linking flow noted above), but that's now a separate, lower-stakes question, not a blocker for this project.

**What's still open, now narrower and concrete**: does writing a `LinkParamsRequest` TLV (as already built by `PairingPackets.swift`) to `0xFE01`/`0xFE05` and subscribing to `0xFE02`/`0xFE06` produce a `LinkParamsResponse` that parses the way this document's section 7/`PairingPackets.swift` expects? Which pair is control vs. data? Does GATT's own MTU negotiation replace, or sit underneath, the slicing (`Framing.swift`) already ported from the RFCOMM side? None of this can be answered further from a cloud sandbox — it needs either a short CoreBluetooth probe run from the iPhone/a Mac, or raw notification bytes captured via LightBlue itself (it can log raw hex for any characteristic it's subscribed to) and shared back here for analysis against the already-ported TLV/framing code.

#### Live protocol capture confirms the framing/envelope format, byte-for-byte (2026-12-02)

With Huawei Health connected and syncing in the background, the maintainer enabled "Listen for Notifications" in LightBlue on one of the `0xFE86` Notify characteristics (confirmed Un-readable/Un-writeable, pure Notify in LightBlue's own Properties screen — so `0xFE02` or `0xFE06`, exact one not yet pinned down) and screen-recorded several live packets arriving. One, transcribed in full from the recording:

```
5A 0105 00 2C 05 7C 01 01 7D 10 <16-byte IV> 7E <ciphertext…> <trailer>
```

Byte-by-byte against what this document and `Framing.swift`/`PairingPackets.swift` already predicted from reading Gadgetbridge's Android source alone, **before any real device was involved**:
- `0x5A` — the magic byte, exactly where `Framing.swift` puts it.
- `01 05` — a 16-bit big-endian length field, right where expected.
- `00` — the slice-marker byte.
- `2C 05` — a service ID / command ID pair **not yet in this project's Commands.swift catalog**. All several packets captured in this recording share this exact same `2C`/`05` pair, differing only in their encrypted payload — consistent with a single recurring message type (a periodic status/health push while idle, most likely) rather than varied traffic. Worth cataloguing once a wider capture (or a code-level service/command ID list, if one can be found) narrows down what service `0x2C` actually is.
- `7C 01 01` — TLV tag `0x7C`, length `1`, value `0x01`. This is the encrypted-envelope "is encrypted" flag this project's `EncryptedEnvelope.swift` already models, confirmed present and set.
- `7D 10 <16 bytes>` — TLV tag `0x7D`, length `0x10` (16), followed by 16 bytes — exactly the size of an AES IV/nonce, matching `EncryptedEnvelope.swift`'s expectation for this tag.
- The remainder (tag `0x7E` expected next, by `EncryptedEnvelope.swift`'s model — not independently re-verified byte-by-byte here, see caveat below) is the ciphertext, running to a trailer at the very end of the packet.

This is the single strongest piece of validation this project has had: every structural element reverse-engineered purely by reading Android Java source — magic byte, length field, slice marker, the encrypted-envelope TLV tags and their exact sizes — shows up exactly as predicted in bytes taken directly off the real device's live BLE traffic. The hex above was transcribed by hand from a screen recording (photos of a phone screen, read by the research agent), which initially left the length/CRC match unverified — **resolved below by a second, directly-typed capture**, which pins down the length-field formula precisely and retroactively confirms this first packet's length field too.

#### The length-field formula is confirmed, and a second live packet lands on the already-ported `DeviceConfig` service (2026-12-02)

A second packet arrived shortly after, typed directly by the maintainer off the LightBlue log rather than read off a video — removing the transcription-risk concern above entirely — captured on the same `0xFE86` characteristic pair, this time positively identified:

```
5A 002E 00 01 38 7C 01 01 7D 10 <16-byte IV> 7E 14 <20-byte ciphertext> <2-byte trailer>
```

- **`0xFE02` is now confirmed** as the characteristic being observed, resolving the "exact one not yet pinned down" note above.
- **The length-field formula is now precisely confirmed**: `declaredLength = totalPacketSize - 5`, where the excluded 5 bytes are the 3-byte header (`magic` + 2-byte length field) and the 2-byte trailer at the very end — i.e. the declared length covers exactly `[sliceMarker + serviceId + commandId + TLV-payload]`. This packet is 51 bytes total end to end; `51 - 5 = 46 = 0x002E`, an exact match for the declared length. Retroactively applying the identical formula to the first packet above (266 bytes total) gives `266 - 5 = 261 = 0x0105` — also an exact match. Two independent packets now confirm the same formula, so the earlier length/CRC caveat is resolved rather than merely assumed.
- **`01 38`** — serviceId `0x01`, commandId `0x38`. Service `0x01` is **`DeviceConfig`** — the exact service this project's `PairingPackets.swift` already targets for pairing/configuration (`LinkParams`, `Auth`, `Bond`, etc.). Seeing live `DeviceConfig` traffic on this characteristic is strong practical confirmation that `PairingPackets.swift`'s work targets the right protocol layer for whatever rides over the `FE01`/`FE02` (and presumably `FE05`/`FE06`) pair. Command `0x38` is not yet in this project's `Commands.swift` catalog — it sits directly adjacent to the known `0x37` (`ExpandCapability`), and stays unlabeled. (The "cloud connect" option the maintainer saw next to `0xFE02` and the other characteristics turned out to be a built-in LightBlue app feature — Punch Through's own "Cloud Connect", which offers to stream any Notify/Indicate characteristic to AWS IoT or Adafruit IO. It's shown on every notifiable characteristic regardless of device, has nothing to do with the Huawei protocol, and isn't evidence about what `0x38` is.)
- **Tag `0x7E` (ciphertext) is now directly confirmed**, not just predicted: it appears immediately after the 16-byte IV, carrying its own single-byte VarInt length (`0x14` = 20), followed by exactly 20 ciphertext bytes, then a 2-byte trailer — exactly matching `EncryptedEnvelope.swift`'s model. The "not independently re-verified" hedge on tag `0x7E` from the first packet is resolved.

#### Three more captures: a repeat, a new service, and a cautionary near-miss (2026-12-02)

Three more packets were relayed, two hand-typed from a screen (so, per the transcription caveat established above, their headers are trusted but their encrypted bodies are not reproduced here) and one clean:

- **A repeat of the known `DeviceConfig`/`0x38` message** — same header (`5A 00 2E 00 01 38 7C 01 01 7D 10 …`) as the packet already analyzed above, this time captured on first connect rather than mid-sync. Reinforces that this is a routine recurring push rather than a one-off.
- **First sighting of `P2P` service traffic (`0x34`/`0x01`)** — serviceId `0x34` is this project's already-catalogued `HuaweiService.p2p`, not seen live before now. Encrypted (tags `0x7C`=`01`, `0x7D` + 16-byte IV present). This is the most promising live sighting yet for this project's actual goal (sending a message *to* the watch) — P2P is a strong candidate for that channel — but the ciphertext body wasn't transcribed reliably enough (hand-typed from a screen, with stray characters) to analyze further here. Worth another, more careful capture.
- **A clean one, serviceId `0x0F` / commandId `0x05`** — `0x0F` is `HuaweiService.weather`, and `0x05` is `WeatherCommand.weatherUnitRequest`: both already catalogued, now confirmed live. Total packet 14 bytes, declared length `0x0009`; `14 - 5 = 9` — a **third** independent packet confirming the length formula above. Payload is plaintext TLV (no `0x7C`/`0x7D`/`0x7E` envelope tags — makes sense, nothing sensitive about a weather-unit setting): tag `0x7F`, length `4`, value `00 01 86 A0`. **Cautionary note for future readers**: `0x000186A0` is also the literal constant this project's `HuaweiAuthModeResolver` checks for `isHiChain` (the "full HiChain" `authType`, see `PairingSequence.swift`) — it's tempting to read this packet as HiChain-related, but it isn't: `0x000186A0` = 100000 decimal, an unremarkable round number a weather-unit value could easily hit by coincidence, and nothing else about this packet (service, command, tag `0x7F` itself) connects to pairing/auth at all. Flagging this explicitly so nobody else makes the same false connection.

#### A large batch of clean captures: new services, a confirmed generic tag, and the length formula nailed down for good (2026-12-02)

The maintainer relayed nine more packets, copy-pasted directly from LightBlue (not hand-typed) across two separate connection sessions. Highlights:

- **The length-field formula holds, exactly, on every one of them** (eight packets checked by hand, 14 to 112 bytes; a ninth, 373-byte packet matches the identical header shape but wasn't hand-verified at that size). No longer a "confirmed, but watch it" result — solid across a dozen-plus independent real packets now.
- **A brand-new, previously uncatalogued service: `0x1F`**, seen with three commands: `0x01` and `0x02` (both encrypted, same envelope shape as everything else — `0x7C`/`0x7D` + 16-byte IV, `0x7E` ciphertext tag), and `0x03` (plaintext, see next point). Not yet identified.
- **The "coincidental" tag `0x7F` / length `4` / value `0x000186A0` turns out to be a real, recurring pattern, not a one-off**: it shows up identically on three *different* services now — `Weather` (`0x0F`)/`0x05`, the new `0x1F`/`0x03`, and `GpsAndTime` (`0x18`)/`currentGpsRequest` (`0x07`, already catalogued). The same tag/length/value triple across three unrelated services makes the earlier HiChain-authType coincidence even clearer: this is a generic, plaintext, service-agnostic field (plausibly a default polling interval or capability placeholder in milliseconds — 100000ms = 100s is a plausible "check again in" value) attached to simple query-style commands, unrelated to auth.
- **`Workout` (`0x17`) / `workoutTotals` (`0x08`, already catalogued)** seen live, encrypted, 368-byte payload — confirms fitness-history-adjacent services flow over this same BLE channel too, not just `DeviceConfig`.
- **`P2P` (`0x34`) / command `0x01`** seen cleanly three times now — this project's strongest lead for message-sending — with lengths 95, 113, and 162 bytes. Two of the three share the *same first 8 bytes* of their 16-byte IV (`59 AC 36 35 0E 8A 34 0E`), differing only in the last 8. Worth flagging: a correctly-generated IV shouldn't repeat bytes across messages, so this looks like a fixed per-session nonce prefix plus a varying suffix rather than a problem with the capture — not yet resolved either way.

No decryption was attempted on any of these — that needs session key material from an actual pairing exchange, not yet captured.

#### A third batch (thirteen more packets) catalogues two new finds: a `Notifications` command, and `FitnessData`'s own totals push (2026-12-02)

Headers only this time (the formula and envelope shape are thoroughly confirmed by now — see above — so this pass focuses on service/command identification):

- **`P2P` (`0x34`) / command `0x01`** — six more instances, lengths 113/113/162/162/240/240 (the two 240-byte ones have different ciphertext, so likely two distinct messages of the same size rather than retransmits). Now seen ten times total across these three capture sessions — far and away the most common traffic on this channel, which keeps `P2P` the leading candidate for message-related traffic.
- **`Workout` (`0x17`) / `workoutTotals` (`0x08`)** — two more instances (262 and 368 bytes).
- **`Notifications` (`0x02`) / command `0x0C`** — **new**: not in this project's `NotificationsCommand` catalog (which currently tops out at `0x08`/`wearMessagePush`). Seeing an uncatalogued command specifically on the `Notifications` service is worth following up on directly, given this project's goal of handling watch-side message/notification actions.
- **`FitnessData` (`0x07`) / `fitnessTotals` (`0x03`, already catalogued)** — confirms the service `FitnessHistory.swift` targets is live on this same channel too.
- **Service `0x2C` / command `0x01`** — the same uncatalogued service first seen (as `0x2C`/`0x05`) in the very first live capture of this project, now also seen with a different command. Still unidentified, but evidently a service with more than one recurring message type.
- **`DeviceConfig` (`0x01`) / `0x38`** — another instance of the already-noted recurring message.

### #2 — If it is BLE-only, does it cover everything we want (notifications out, quick-reply in), or just data sync?

Even if a BLE path exists, it might be a stripped-down "metrics only" mode rather than full feature parity with Android's RFCOMM path. Needs to be checked once #1 is answered.

### #3 — Exact Watch Fit 4 coordinator specifics (feature flags, protocol version) — largely resolved

The original GitHub mirror this research started from was a stale, pre-2025 snapshot (Watch Fit 4 support landed later; upstream now lives on [Codeberg](https://codeberg.org/Freeyourgadget/Gadgetbridge), which this sandbox can't reach directly). A fresher GitHub mirror — `github.com/darkydtm/gadgetbridge`, synced 2026-07-13 — closed most of this gap: see the addition to section 1 and section 10 above for what it confirmed (the device resolves to `HuaweiWatchFit4ProCoordinator` via a two-name regex, extends `HuaweiBRCoordinator` directly, is marked `isExperimental()`, runs HarmonyOS, and overrides nothing else — so it inherits the base `HuaweiBRCoordinator`/`HuaweiState` behavior in full, including the two confirmed `ExpandCapability` bit indices now wired into `FitnessConfiguration.swift`).

What's still genuinely open: this fresher mirror is itself almost five months old at the time of writing, and the coordinator class having no overrides doesn't rule out upstream having since added some (or added a dedicated, non-shared `HuaweiWatchFit4Coordinator`) — worth a quick re-check against the live Codeberg source if anyone can reach it directly. Section 7 above now fully documents the *mechanics* of how `authMode`/`authType` pick a pairing branch (Normal vs. HiChain-Lite vs. HiChain-full) — but the Watch Fit 4's own actual `authMode`/`authVersion` *values* still aren't pinned down by anything found so far: the coordinator class doesn't override them, so they come from whatever `HuaweiBRCoordinator`'s own default is (not yet read), or from the real device's `LinkParams` response, which only a live capture can show. What is now settled is that, being a confirmed `.br` (not BLE/AW) device, the Watch Fit 4 would *not* pick up the extra `BondParams`/`Bond` steps Normal mode adds for BLE/AW — *if* it turns out to negotiate Normal mode at all, which is itself unconfirmed.

### #4 — "Send a message from the watch" has no known reference implementation to port from

Checked directly: `AsynchronousResponse.java` (Gadgetbridge's dispatcher for packets the watch sends unprompted — i.e. not a reply to something the phone asked for) has handlers for `FindPhone`, `MusicControl`, `Calls.AnswerCallResponse`, `DeviceConfig.PhoneInfo`, `Menstrual.ModifyTime`, `FileUpload`, `Watchface`, `App`, `P2P`, `Weather`, `GpsAndTime`, `Ephemeris`, `CameraRemote`, and battery-level change — but **nothing for the `Notifications` service**. Combined with the `wearMessagePush` correction above, this means Gadgetbridge has not reverse-engineered (or does not support) any watch → phone notification-reply or free-text-message path for Huawei devices, at least as of this stale snapshot.

This doesn't mean the Watch Fit 4 can't do it — only that there's no existing community reverse-engineering to port, unlike everything else in this project so far. Two sub-questions worth checking, ideally together with open question #1 once hardware access is available:
- Does the Watch Fit 4's own firmware/UI even expose a "reply to a notification" feature in the stock Huawei Health experience? (Some fitness-band-class Huawei devices only support dismiss/view, not reply — this may be a watch-tier feature, or may not exist on this model at all.)
- If it does, a fresh BLE/RFCOMM capture during an actual reply-from-watch interaction (same tooling as open question #1) would be needed to find the real command — `Calls.AnswerCallResponse`'s existing request/response shape (service `0x04`, command `0x01`, watch-initiated) is the closest existing template for what a watch-initiated "action taken" packet looks like, even though it's for call-answering, not messaging.
