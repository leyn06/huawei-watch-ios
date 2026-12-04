// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class PermissionCheckPacketsTests: XCTestCase {
    func testPermissionCheckRequestParsesPresentPermission() throws {
        let tlv = HuaweiTLV().put(0x01, Int16(7))
        let request = try PermissionCheckRequest(tlv: tlv)
        XCTAssertEqual(request.permission, 7)
    }

    func testPermissionCheckRequestDefaultsToNilWhenTagMissing() throws {
        let tlv = HuaweiTLV()
        let request = try PermissionCheckRequest(tlv: tlv)
        XCTAssertNil(request.permission)
    }

    func testPermissionCheckResponseSerializesBothTags() throws {
        let tlv = PermissionCheckResponse(permission: 7, status: 1).serialize()
        XCTAssertEqual(try tlv.int16(0x01), 7)
        XCTAssertEqual(try tlv.int16(0x02), 1)
    }
}
