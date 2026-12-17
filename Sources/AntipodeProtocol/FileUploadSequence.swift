// Antipode — an independent iOS client for Huawei wearables
//
// This file ports the *order of operations* `AsynchronousResponse.
// handleFileUpload` drives for the generic `FileUpload` service
// (`0x28`, wire shapes already in `FileUploadPackets.swift`) —
// confirmed directly from `AsynchronousResponse.java`'s own
// `handleFileUpload` method, `HuaweiUploadManager.java`, and the three
// small "Send*" request classes it drives (`SendFileUploadHash`,
// `SendFileUploadAck`, `SendFileUploadComplete`). Nothing before this
// file connected the already-ported request/response shapes in
// `FileUploadPackets.swift` into "what does the phone send once this
// particular incoming message comes back" — this is that, in the same
// spirit as `PairingSequence.swift` connects `TLV.swift`/`Crypto.swift`/
// `Commands.swift` into an actual pairing order.
//
// Unlike `PairingSequence.swift`'s `steps(...)`, which can list a whole
// pairing sequence upfront because every step is known ahead of time,
// this file cannot precompute the chunk-transfer loop: how many chunks
// there are, and how large each one is, is decided by the watch
// itself, one `FileNextChunkParams` notification at a time. So this
// models a single-step transition function — "given this one incoming
// message, what does the phone do next" — rather than an upfront list.
// That's a genuine structural difference from `PairingSequence.swift`,
// not an inconsistency: it mirrors how `AsynchronousResponse.
// handleFileUpload` itself is actually written (a response-driven
// dispatcher keyed on `commandId`, not a precomputed queue).
//
// A naming note carried over from `FileUploadPackets.swift`'s own
// header: several of the "Response"-suffixed types this file reacts to
// (`FileHashSendResponse`, `FileUploadConsultAckResponse`,
// `FileNextChunkParams`, `FileUploadResultResponse`,
// `FileUploadDeviceResponse`) are, despite the name, the watch's own
// unsolicited/incoming messages that drive the *next* phone-initiated
// step — confirmed by reading `AsynchronousResponse.handleFileUpload`
// directly, which answers every one of them with something sent back
// (`FileInfoSendResponse` is the one exception: a plain acknowledgement
// with no further action beyond error handling).
//
// What this file does NOT cover: actually building or sending the raw
// chunk bytes (`FileNextChunkSend`, command `0x06`) — already flagged
// as deliberately out of scope in `FileUploadPackets.swift`'s own
// header, for the same reason given there (a stateful raw-byte framer
// outside the TLV path). `FileUploadAction.sendNextChunk` below only
// says *that* a chunk should go out next, carrying the
// position/size the watch asked for — slicing the actual file bytes
// is left to whichever caller eventually drives a live upload. Also
// not covered, for the same "host-app territory" reasoning
// `ContactsP2PPackets.swift`/`CalendarP2PPackets.swift` already use:
// computing the file's SHA-256 (`HuaweiUploadManager.FileUploadInfo.
// setBytes`'s own job) or reading the file's bytes in the first place.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/AsynchronousResponse.java
//                    (handleFileUpload)
//                    service/devices/huawei/HuaweiUploadManager.java
//                    service/devices/huawei/requests/SendFileUploadHash.java
//                    service/devices/huawei/requests/SendFileUploadAck.java
//                    service/devices/huawei/requests/SendFileUploadComplete.java
//     Copyright (C) 2024 Vitalii Tomin and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// What the phone should do next, in response to one incoming
/// `FileUpload` message. Mirrors exactly the branches
/// `AsynchronousResponse.handleFileUpload` takes after its own
/// `commandId` dispatch, minus the Android-side UI/busy-state and
/// callback plumbing (`onUploadStart`/`onUploadProgress`/
/// `onUploadComplete`/`onError`, `setDeviceBusy`/`unsetDeviceBusy`),
/// which belongs to whichever host app eventually drives a live
/// upload, not to this protocol layer.
public enum FileUploadAction: Equatable {
    /// `FileInfoSendResponse` arrived with a non-success `result`.
    /// Upstream aborts here (clears `fileUploadInfo`, reports the
    /// error to its callback) without sending anything back. A
    /// success `result` is not modeled as an action at all — see
    /// `FileUploadSequence.afterInfoSendResponse(result:)`, which
    /// returns `nil` for it.
    case abort(code: Int32)

    /// The watch's own `FileHashSend` message assigned `fileId`.
    /// Always answered with `SendFileUploadHash`, i.e.
    /// `FileHashSendRequest.payload(fileId:hash:)`. The caller
    /// supplies `hash` — this project makes no claim about where the
    /// file's SHA-256 is computed, only that it's needed here (see
    /// this file's header).
    case sendHash(fileId: UInt8)

    /// The watch's `FileUploadConsultAck` message reported the
    /// negotiated `params`. Always answered with `SendFileUploadAck`,
    /// i.e. `FileUploadConsultAckRequest.payload(fileId:noEncryption:)`.
    /// `fileId` here is deliberately the one `FileHashSend` already
    /// assigned (threaded through by the caller), not `params`' own
    /// embedded `fileId` field — confirmed from source:
    /// `AsynchronousResponse` always builds `SendFileUploadAck` from
    /// `getFileUploadInfo().getFileId()`, never from
    /// `resp.fileUploadParams.file_id`, even though the watch sends
    /// both and they're expected to agree. `noEncryption` is `params.
    /// noEncrypt`'s raw byte echoed back verbatim (`!= 0`) — upstream
    /// passes `resp.fileUploadParams.no_encrypt` straight through to
    /// the ack unchanged, not `no_encrypt == 0`
    /// (`HuaweiUploadManager.FileUploadInfo.getEncrypt()`'s own
    /// *different* `no_encrypt == 0` check is a separate, unrelated
    /// accessor nothing in this handshake path actually calls).
    case sendConsultAck(fileId: UInt8, noEncryption: Bool, params: FileUploadParams)

    /// The watch's `FileNextChunkParams` notification asked for the
    /// next slice. Always answered with the raw-byte `FileNextChunkSend`
    /// framer this project doesn't port (see this file's header) — this
    /// action only carries the position/size the watch asked for.
    case sendNextChunk(bytesUploaded: Int32, nextChunkSize: Int32)

    /// The watch's `FileUploadResult` notification arrived. Always
    /// answered with `SendFileUploadComplete`, i.e.
    /// `FileUploadResultRequest.payload(fileId:)` — confirmed from
    /// source that upstream sends this unconditionally, without ever
    /// branching on the response's own `status` byte first (`status`
    /// is read into a field but nothing upstream compares it against
    /// anything). `status` is carried through here in case a caller
    /// wants it, not because it gates this action.
    case sendUploadResultAck(fileId: UInt8, status: UInt8)

    /// `FileUploadDeviceResponse` arrived — the watch reporting an
    /// error tied to a previous state. Upstream's own comment: "I
    /// don't currently know how to recover from this state... Usually
    /// happened on the programmer error on the previous state. The
    /// value of timeout is unknown." No further message is sent; the
    /// caller is only told the error.
    case reportDeviceError(fileId: UInt8, code: Int)
}

/// Pure response -> next-action functions for the `FileUpload`
/// handshake, one per incoming message type. No I/O, no mutable
/// session state, no Bluetooth — same scope discipline as
/// `PairingSequence.swift` and `HiChainSequence.swift`. The one piece
/// of state a live caller does need to carry *between* calls into this
/// enum is the `fileId` `afterHashSendAssigned` hands back — every
/// later step takes it as an explicit parameter rather than this file
/// re-deriving or storing it, the same "caller owns the session state,
/// this file only computes" split used throughout this project.
public enum FileUploadSequence {
    /// `FileInfoSendResponse` arrived. Returns `nil` on success — the
    /// confirmed upstream behavior is to send nothing at all and wait
    /// for the watch's own next move (the `FileHashSend` notification
    /// `afterHashSendAssigned` below reacts to). Returns `.abort` on
    /// any other result code, matching upstream's literal `result !=
    /// 100000` check (not the broader `isKnownSuccess` notion
    /// `ResultCode.swift` documents for other services — this specific
    /// check is a strict equality against the one known success value).
    public static func afterInfoSendResponse(result: Int32) -> FileUploadAction? {
        result == HuaweiResultCode.success.rawValue ? nil : .abort(code: result)
    }

    /// The watch's `FileHashSend` message assigned `fileId`. Upstream
    /// has no error branch here — always answered with `.sendHash`.
    public static func afterHashSendAssigned(fileId: UInt8) -> FileUploadAction {
        .sendHash(fileId: fileId)
    }

    /// The watch's `FileUploadConsultAck` message reported `params`.
    /// `fileId` is the caller-supplied value from the prior
    /// `afterHashSendAssigned` step — see `FileUploadAction.
    /// sendConsultAck`'s doc comment for why this isn't read off
    /// `params` instead.
    public static func afterConsultAck(fileId: UInt8, params: FileUploadParams) -> FileUploadAction {
        .sendConsultAck(fileId: fileId, noEncryption: params.noEncrypt != 0, params: params)
    }

    /// The watch's `FileNextChunkParams` notification arrived.
    public static func afterNextChunkParams(_ params: FileNextChunkParams) -> FileUploadAction {
        .sendNextChunk(bytesUploaded: params.bytesUploaded, nextChunkSize: params.nextChunkSize)
    }

    /// The watch's `FileUploadResult` notification arrived, carrying
    /// `status`. `fileId` is the same caller-threaded value every
    /// other step after `afterHashSendAssigned` takes.
    public static func afterUploadResult(fileId: UInt8, status: UInt8) -> FileUploadAction {
        .sendUploadResultAck(fileId: fileId, status: status)
    }

    /// `FileUploadDeviceResponse` arrived.
    public static func afterDeviceError(_ response: FileUploadDeviceResponse) -> FileUploadAction {
        .reportDeviceError(fileId: response.fileId, code: response.code)
    }
}
