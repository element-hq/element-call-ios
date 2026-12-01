//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CoreGraphics
import UIKit

/// The rotation a camera frame is tagged with: degrees clockwise that a sensor-native frame turns to
/// stand upright for the interface it was taken under.
///
/// The table is libwebrtc's `RTCCameraVideoCapturer`'s, and it assumes every phone mounts its camera
/// the same way; the iPhone Duo's does not. `AVCaptureDevice.RotationCoordinator` knows how a camera is really mounted, but it answers for
/// the *device's* orientation, while frames follow the *interface's* so that a phone with rotation
/// locked sends what its user sees. So the coordinator is used only to learn how far this camera
/// sits from the table's assumption, and that offset is added to the table's answer.
nonisolated enum CameraRotation {
    /// For a camera mounted the usual way. Interface landscapeLeft is the device turned to
    /// landscapeRight.
    static func degrees(for orientation: UIInterfaceOrientation, isFrontFacing: Bool) -> Int {
        switch orientation {
        case .portrait: 90
        case .portraitUpsideDown: 270
        case .landscapeLeft: isFrontFacing ? 0 : 180
        case .landscapeRight: isFrontFacing ? 180 : 0
        default: 90
        }
    }
    
    /// How far this camera is mounted from the usual way, from the coordinator's angle for the
    /// device held `deviceOrientation`.
    ///
    /// Learned only upright or upside down, where the front and back cameras agree. In landscape the
    /// table's answer depends on the facing, and an offset learned from a disagreement there about
    /// the front camera's mirroring would turn every later portrait frame upside down. Flat on a
    /// table, or with no angle yet, there is nothing to learn and the caller keeps what it had.
    static func mountingOffset(coordinatorAngle: CGFloat?, deviceOrientation: UIDeviceOrientation) -> Int? {
        guard let coordinatorAngle else { return nil }
        let expected = switch deviceOrientation {
        case .portrait: 90
        case .portraitUpsideDown: 270
        default: Int?.none
        }
        guard let expected else { return nil }
        let angle = Int(coordinatorAngle.rounded())
        // The coordinator only ever answers in quarter turns; anything else is not an angle we can tag.
        guard angle % 90 == 0 else { return nil }
        return normalized(angle - expected)
    }
    
    static func degrees(for orientation: UIInterfaceOrientation, isFrontFacing: Bool, mountingOffset: Int) -> Int {
        normalized(degrees(for: orientation, isFrontFacing: isFrontFacing) + mountingOffset)
    }
    
    private static func normalized(_ degrees: Int) -> Int {
        (degrees % 360 + 360) % 360
    }
}
