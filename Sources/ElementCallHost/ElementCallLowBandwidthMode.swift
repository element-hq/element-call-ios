//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

/// Low bandwidth mode for the call in progress (055): no camera either way, screen shares at their
/// lowest layer. A value, so the controller and the harness run the same rules.
public nonisolated struct ElementCallLowBandwidthMode: Equatable, Sendable {
    public private(set) var isOn = false
    /// The camera as the button showed it when the mode came on, to go back to (R5). Written during
    /// the mode only by what changes the user's choice: the host turning the camera off, a voice
    /// join, a permission answer.
    public internal(set) var cameraToRestore = false
    
    public init() { }
    
    /// False when already on: a second turn-on must not save the "off" the mode itself caused.
    public mutating func turnOn(isCameraEnabled: Bool) -> Bool {
        guard !isOn else { return false }
        isOn = true
        cameraToRestore = isCameraEnabled
        return true
    }
    
    /// The camera to restore, or nil when the mode was already off.
    public mutating func turnOff() -> Bool? {
        guard isOn else { return nil }
        isOn = false
        defer { cameraToRestore = false }
        return cameraToRestore
    }
}
