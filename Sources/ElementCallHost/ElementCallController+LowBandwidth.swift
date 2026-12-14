//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import ElementCallKit
import Observation

/// Low bandwidth mode (055): the state is ``ElementCallController/lowBandwidthMode``, per call.
public extension ElementCallController {
    /// The one way in and out of Low bandwidth mode (C2), from the More switch, the banner's
    /// Cancel, or later 054's suggestion. Not gated on developer mode.
    func setLowBandwidthMode(_ isOn: Bool) {
        if isOn {
            guard lowBandwidthMode.turnOn(isCameraEnabled: isCameraEnabled) else { return }
            log(.info, "low bandwidth mode on, camera to restore: \(lowBandwidthMode.cameraToRestore)")
            call?.setLowBandwidth(true)
            // Not `setCameraEnabled(false)`: the mode is not the user choosing (R5).
            pendingCameraEnabled = false
            if let call {
                Task { await stopCameraIfLowBandwidth(call) }
            }
            // Not restarted when the mode goes off: a new share needs ReplayKit's consent (R2, C5).
            if call?.isScreenSharing == true {
                setScreenShareEnabled(false)
            }
        } else {
            guard let restoresCamera = lowBandwidthMode.turnOff() else { return }
            log(.info, "low bandwidth mode off, restoring the camera: \(restoresCamera)")
            call?.setLowBandwidth(false)
            guard restoresCamera else { return }
            guard let call else {
                pendingCameraEnabled = true
                return
            }
            restoreCameraOnceMediaIsConnected(call)
        }
    }
}

extension ElementCallController {
    /// Nothing turns the camera on during the mode, the host included (C7); the host turning it
    /// off is a choice the restore keeps (R5). True when the mode took the change.
    func isCameraChangeTakenByLowBandwidthMode(_ enabled: Bool) -> Bool {
        guard lowBandwidthMode.isOn else { return false }
        if enabled {
            log(.info, "camera not turned on: low bandwidth mode is on")
        } else {
            lowBandwidthMode.cameraToRestore = false
        }
        return true
    }
    
    /// A start already in flight when the mode came on finishes after the mode's stop, which found
    /// the camera still off and did nothing.
    func stopCameraIfLowBandwidth(_ call: MatrixRTCMediaSession) async {
        guard lowBandwidthMode.isOn, call.isCameraEnabled else { return }
        try? await call.setCameraEnabled(false)
    }
    
    /// A camera published into a reconnecting transport can fail, and a failed restore is not
    /// retried (C6), so it waits for our media to be back (R17).
    private func restoreCameraOnceMediaIsConnected(_ call: MatrixRTCMediaSession) {
        Task { [weak self] in
            while self?.call === call, call.interruptions.ownMedia != .connected {
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = call.interruptions.ownMedia
                        _ = self?.call
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
            guard let self, self.call === call, !lowBandwidthMode.isOn else { return }
            setCameraEnabled(true)
        }
    }
}
