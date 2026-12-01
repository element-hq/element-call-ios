//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementCallKit
import Testing
import UIKit

/// The tag a camera frame carries: the usual table, turned by however far this phone's camera sits
/// from the usual mounting.
nonisolated struct CameraRotationTests {
    @Test
    func aUsualPhoneTagsAsLibWebRTCDoes() {
        // The coordinator answers 90° for any camera held upright when the mounting is the usual one.
        let offset = CameraRotation.mountingOffset(coordinatorAngle: 90, deviceOrientation: .portrait)
        #expect(offset == 0)
        
        for isFrontFacing in [true, false] {
            for orientation: UIInterfaceOrientation in [.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight] {
                #expect(CameraRotation.degrees(for: orientation, isFrontFacing: isFrontFacing, mountingOffset: 0)
                    == CameraRotation.degrees(for: orientation, isFrontFacing: isFrontFacing))
            }
        }
        #expect(CameraRotation.degrees(for: .portrait, isFrontFacing: true) == 90)
        #expect(CameraRotation.degrees(for: .landscapeLeft, isFrontFacing: true) == 0)
        #expect(CameraRotation.degrees(for: .landscapeLeft, isFrontFacing: false) == 180)
    }
    
    @Test
    func aCameraMountedAQuarterTurnOffTurnsEveryTagWithIt() throws {
        let offset = try #require(CameraRotation.mountingOffset(coordinatorAngle: 0, deviceOrientation: .portrait))
        #expect(offset == 270)
        #expect(CameraRotation.degrees(for: .portrait, isFrontFacing: true, mountingOffset: offset) == 0)
        #expect(CameraRotation.degrees(for: .landscapeLeft, isFrontFacing: true, mountingOffset: offset) == 270)
        #expect(CameraRotation.degrees(for: .landscapeRight, isFrontFacing: false, mountingOffset: offset) == 270)
    }
    
    @Test
    func upsideDownTeachesTheSameOffset() {
        #expect(CameraRotation.mountingOffset(coordinatorAngle: 270, deviceOrientation: .portraitUpsideDown) == 0)
        #expect(CameraRotation.mountingOffset(coordinatorAngle: 180, deviceOrientation: .portraitUpsideDown) == 270)
    }
    
    /// In landscape the usual answer depends on the facing, and flat there is no answer at all, so
    /// nothing is learned there; a wrong offset would turn every frame after it.
    @Test
    func nothingIsLearnedWhereTheTableIsAmbiguous() {
        for orientation: UIDeviceOrientation in [.landscapeLeft, .landscapeRight, .faceUp, .faceDown, .unknown] {
            #expect(CameraRotation.mountingOffset(coordinatorAngle: 0, deviceOrientation: orientation) == nil)
        }
        #expect(CameraRotation.mountingOffset(coordinatorAngle: nil, deviceOrientation: .portrait) == nil)
        #expect(CameraRotation.mountingOffset(coordinatorAngle: 45, deviceOrientation: .portrait) == nil)
    }
}
