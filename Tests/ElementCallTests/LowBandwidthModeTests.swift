//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

// `@testable` for the constraint rewrite, the controller's scripted join, and the tile composition.
@testable import ElementCallHost
@testable import ElementCallKit
@testable import ElementCallUI
import Foundation
import MatrixRtc
import Testing

/// What Low bandwidth mode asks of the SFU (055 R1, R21): every remote camera paused, a shown share
/// at its lowest layer, and what the stage asked for given back when it ends.
@Suite("Low bandwidth mode: what is received")
@MainActor
struct LowBandwidthConstraintsTests {
    private func stream(_ name: String, _ kind: MatrixRTCStreamKind = .camera) -> MatrixRTCStreamRef {
        MatrixRTCStreamRef(memberID: "@\(name):example.com:DEVICE", kind: kind)
    }
    
    private func player(_ text: String) async throws -> MatrixRTCScenarioPlayer {
        let player = try MatrixRTCScenarioPlayer(scenario: MatrixRTCScenario.parse(text, name: "t"))
        await player.start()
        _ = await player.step()
        return player
    }
    
    private func last(_ player: MatrixRTCScenarioPlayer, _ stream: MatrixRTCStreamRef) -> MatrixRTCScriptedSession.ConstraintsRecord? {
        player.session.constraints.last { $0.stream == stream }
    }
    
    private let shown = CGSize(width: 640, height: 352)
    
    @Test
    func camerasArePausedAndASharedScreenIsAskedForAtItsLowestLayer() async throws {
        let player = try await player("0s A#*v Av Bv")
        player.call.setVideoConstraints(.init(isVisible: true, pixelSize: shown), memberID: stream("A").memberID, kind: .screenShare)
        player.call.setVideoConstraints(.init(isVisible: true, pixelSize: shown), memberID: stream("B").memberID)
        
        player.call.setLowBandwidth(true)
        await player.settle()
        
        #expect(last(player, stream("B"))?.constraints == .init(isEnabled: true, isVisible: false, pixelSize: nil))
        let share = try #require(last(player, stream("A", .screenShare)))
        #expect(share.constraints.isVisible)
        #expect(share.isLowestQuality)
        // What the stage asked for is kept, for tile stats and for the way back.
        #expect(player.call.requestedVideoConstraints(memberID: stream("B").memberID) == .init(isVisible: true, pixelSize: shown))
        #expect(!player.session.constraints.contains { $0.stream.kind == .microphone || $0.stream.kind == .screenShareAudio })
        
        player.call.setLowBandwidth(false)
        await player.settle()
        #expect(last(player, stream("B"))?.constraints == .init(isVisible: true, pixelSize: shown))
        #expect(last(player, stream("A", .screenShare))?.isLowestQuality == false)
        #expect(last(player, stream("A", .screenShare))?.constraints == .init(isVisible: true, pixelSize: shown))
        await player.call.disconnect()
    }
    
    /// The stage writes on every pass; a write during the mode must not bring a camera back.
    @Test
    func aStageWriteDuringTheModeIsRewrittenToo() async throws {
        let player = try await player("0s Bv Cv")
        player.call.setLowBandwidth(true)
        player.call.setVideoConstraints(.init(isVisible: true, pixelSize: shown), memberID: stream("C").memberID)
        player.call.attachVideo(VideoFrameSlot(), memberID: stream("B").memberID)
        await player.settle()
        
        #expect(last(player, stream("C"))?.constraints.isVisible == false)
        #expect(last(player, stream("B"))?.constraints.isVisible == false)
        await player.call.disconnect()
    }
    
    /// A share the stage paused or released stays so: the mode only caps what is shown.
    @Test
    func aPausedOrReleasedShareStaysSo() {
        let paused = MatrixRTCMediaSession.constraintsToSend(.init(isVisible: false, pixelSize: shown), kind: .screenShare, isLowBandwidth: true)
        #expect(!paused.visible)
        #expect(paused.detail == .auto)
        let released = MatrixRTCMediaSession.constraintsToSend(.init(isEnabled: false, isVisible: false, pixelSize: nil), kind: .screenShare, isLowBandwidth: true)
        #expect(!released.enabled)
        let camera = MatrixRTCMediaSession.constraintsToSend(.init(isEnabled: false, isVisible: false, pixelSize: nil), kind: .camera, isLowBandwidth: true)
        #expect(!camera.enabled, "a released camera is not re-enabled by the mode")
    }
    
    /// R18: in the mode nobody else has video, a received share included, and the window falls to
    /// its placeholder.
    @Test
    func leavingTheAppIsAsForACallWithNoVideo() async throws {
        let player = try await player("0s A#*v Bv")
        #expect(player.call.hasVideo)
        
        player.call.setLowBandwidth(true)
        #expect(!player.call.hasVideo)
        #expect(player.call.pictureInPictureCandidate(spotlight: MatrixRTCTileID(memberID: stream("A").memberID, kind: .screenShare)) == nil)
        await player.call.disconnect()
    }
}

/// A swipe between two shares lands on the second and asks for it, with the mode on and off. On
/// Android a handler kept from the first render refused a share that arrived later.
@Suite("Low bandwidth mode: a swipe between shares")
@MainActor
struct LowBandwidthShareSwipeTests {
    @Test(arguments: [false, true])
    func swipingToALaterShareShowsAndAsksForIt(isLowBandwidth: Bool) async throws {
        let player = try MatrixRTCScenarioPlayer(scenario: MatrixRTCScenario.parse("0s A#*v A\n1s A#*v B#*v A B", name: "t"))
        await player.start()
        _ = await player.step()
        player.call.setLowBandwidth(isLowBandwidth)
        _ = await player.step()
        
        let tiles = ElementCallScreenViewModel.tiles(roster: player.call.tiles,
                                                     own: nil,
                                                     profiles: [:],
                                                     youLabel: "You",
                                                     isLocalMicrophoneMuted: false,
                                                     localHasVideo: false,
                                                     isLowBandwidth: isLowBandwidth)
        let second = MatrixRTCTileID(memberID: "@B:example.com:DEVICE", kind: .screenShare)
        #expect(tiles.first { $0.id == second }?.hasVideo == true, "a share is received in the mode (R21)")
        #expect(ElementCallSpotlight.choose(tiles: tiles, shownHeroID: second, lastSpeakerID: nil) == .hero(second))
        
        // The spotlight's tile attaches as it comes into view and reports its size.
        let slot = VideoFrameSlot()
        player.call.attachVideo(slot, memberID: second.memberID, kind: .screenShare)
        player.call.reportDrawnSize(CGSize(width: 640, height: 360), slot: slot, memberID: second.memberID, kind: .screenShare)
        await player.settle()
        let sent = try #require(player.session.constraints.last { $0.stream == MatrixRTCStreamRef(second) })
        #expect(sent.constraints.isVisible)
        #expect(sent.isLowestQuality == isLowBandwidth)
        await player.call.disconnect()
    }
}

@Suite("Low bandwidth mode: the saved camera")
struct LowBandwidthModeValueTests {
    @Test
    func turningOnSavesTheCameraAndTurningOffGivesItBack() {
        var mode = ElementCallLowBandwidthMode()
        let turnedOn = mode.turnOn(isCameraEnabled: true)
        #expect(turnedOn)
        #expect(mode.isOn)
        let restored = mode.turnOff()
        #expect(restored == true)
        #expect(!mode.isOn)
        let restoredAgain = mode.turnOff()
        #expect(restoredAgain == nil)
        
        let turnedOnAgain = mode.turnOn(isCameraEnabled: false)
        #expect(turnedOnAgain)
        let restoredOff = mode.turnOff()
        #expect(restoredOff == false)
    }
    
    /// A second turn-on must not save the "off" the mode itself caused.
    @Test
    func turningOnTwiceKeepsTheFirstSave() {
        var mode = ElementCallLowBandwidthMode()
        _ = mode.turnOn(isCameraEnabled: true)
        let turnedOnTwice = mode.turnOn(isCameraEnabled: false)
        #expect(!turnedOnTwice)
        #expect(mode.cameraToRestore)
    }
}

/// The controller's one way in and out (055 C2), over a scripted join.
@Suite("Low bandwidth mode: the controller")
@MainActor
struct LowBandwidthControllerTests {
    private let room = ElementCallFakeRoom(roomID: "!room:example.org")
    private let videoCall = ElementCallData(intent: .video, isStartingCall: true, skipsLobby: true)
    private let voiceCall = ElementCallData(intent: .audio, isStartingCall: true, skipsLobby: true)
    
    @Test
    func turningOnStopsTheCameraAndTurningOffBringsItBack() async throws {
        let fixture = Fixture()
        fixture.controller.startCall(videoCall, room: room)
        let call = try await fixture.waitForCamera()
        
        fixture.controller.setLowBandwidthMode(true)
        #expect(call.isLowBandwidth)
        try await waitUntil { !call.isCameraEnabled }
        #expect(!fixture.controller.isCameraEnabled)
        
        fixture.controller.setLowBandwidthMode(false)
        #expect(!call.isLowBandwidth)
        try await waitUntil { call.isCameraEnabled }
        try await fixture.hangUp()
    }
    
    @Test
    func aCameraOffAtTurnOnStaysOffAfter() async throws {
        let fixture = Fixture()
        fixture.controller.startCall(voiceCall, room: room)
        try await waitUntil { fixture.controller.call != nil }
        
        fixture.controller.setLowBandwidthMode(true)
        fixture.controller.setLowBandwidthMode(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.controller.call?.isCameraEnabled == false)
        try await fixture.hangUp()
    }
    
    /// C7: the host cannot turn the camera on during the mode; turning it off is kept (R5).
    @Test
    func theHostTurningTheCameraOffDuringTheModeIsKept() async throws {
        let fixture = Fixture()
        fixture.controller.startCall(videoCall, room: room)
        let call = try await fixture.waitForCamera()
        fixture.controller.setLowBandwidthMode(true)
        try await waitUntil { !call.isCameraEnabled }
        
        fixture.controller.setCameraEnabled(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!call.isCameraEnabled)
        
        fixture.controller.setCameraEnabled(false)
        fixture.controller.setLowBandwidthMode(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!call.isCameraEnabled)
        try await fixture.hangUp()
    }
    
    /// R17: on while joining, the call joins with the camera off, asks no camera permission, and
    /// its session has the mode before anything is constrained.
    @Test
    func onWhileJoiningJoinsWithoutTheCamera() async throws {
        let fixture = Fixture(camera: .notAsked)
        fixture.controller.startCall(videoCall, room: room)
        fixture.controller.setLowBandwidthMode(true)
        try await waitUntil { fixture.controller.call != nil }
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(fixture.controller.call?.isLowBandwidth == true)
        #expect(fixture.controller.call?.isCameraEnabled == false)
        #expect(fixture.permissions.requests.isEmpty)
        try await fixture.hangUp()
    }
    
    /// A camera dialog answered after the mode came on starts nothing; the mode's end does.
    @Test
    func aCameraGrantDuringTheModeWaitsForItsEnd() async throws {
        let fixture = Fixture(camera: .notAsked)
        let dialog = fixture.holdDialogs()
        fixture.controller.startCall(videoCall, room: room)
        try await waitUntil { fixture.permissions.requests == [.camera] }
        
        fixture.controller.setLowBandwidthMode(true)
        dialog.answer(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.controller.call?.isCameraEnabled == false)
        
        fixture.controller.setLowBandwidthMode(false)
        try await waitUntil { fixture.controller.call?.isCameraEnabled == true }
        try await fixture.hangUp()
    }
    
    /// R17: off while our media reconnects, the camera comes back once it is connected.
    @Test
    func offDuringAReconnectRestoresTheCameraOnceConnected() async throws {
        let fixture = Fixture()
        fixture.controller.startCall(videoCall, room: room)
        let call = try await fixture.waitForCamera()
        fixture.controller.setLowBandwidthMode(true)
        try await waitUntil { !call.isCameraEnabled }
        
        fixture.player.session.push(interruptions: MatrixRTCInterruptions(ownMedia: .reconnecting))
        try await waitUntil { call.interruptions.ownMedia == .reconnecting }
        fixture.controller.setLowBandwidthMode(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!call.isCameraEnabled)
        
        fixture.player.session.push(interruptions: MatrixRTCInterruptions(ownMedia: .connected))
        try await waitUntil { call.isCameraEnabled }
        try await fixture.hangUp()
    }
    
    /// R3: every call starts with it off.
    @Test
    func aNewCallStartsWithTheModeOff() async throws {
        let fixture = Fixture()
        fixture.controller.startCall(voiceCall, room: room)
        try await waitUntil { fixture.controller.call != nil }
        fixture.controller.setLowBandwidthMode(true)
        try await fixture.hangUp()
        
        fixture.scriptJoin()
        fixture.controller.startCall(voiceCall, room: room)
        #expect(!fixture.controller.lowBandwidthMode.isOn)
        try await waitUntil { fixture.controller.call != nil }
        #expect(fixture.controller.call?.isLowBandwidth == false)
        try await fixture.hangUp()
    }
    
    /// The screen: the switch reaches the controller, and a camera tap in the mode does nothing.
    @Test
    func theScreenRoutesTheSwitchAndIgnoresTheCamera() async throws {
        let fixture = Fixture()
        let viewModel = ElementCallScreenViewModel(controller: fixture.controller)
        fixture.controller.startCall(voiceCall, room: room)
        try await waitUntil { fixture.controller.call != nil }
        
        viewModel.context.send(viewAction: .setLowBandwidthMode(true))
        #expect(fixture.controller.lowBandwidthMode.isOn)
        try await waitUntil { viewModel.context.viewState.lowBandwidthMode.isOn }
        
        viewModel.context.send(viewAction: .toggleCamera)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.controller.call?.isCameraEnabled == false)
        try await fixture.hangUp()
    }
    
    // MARK: - Helpers
    
    private final class Fixture {
        let permissions: ElementCallFakeMediaPermissions
        let controller: ElementCallController
        private(set) var player: MatrixRTCScenarioPlayer!
        
        init(camera: ElementCallMediaPermission = .granted) {
            permissions = ElementCallFakeMediaPermissions(microphone: .granted, camera: camera)
            controller = ElementCallController(backend: ElementCallFakeMatrixBackend(),
                                               system: ElementCallFakeSystem(),
                                               options: ElementCallOptions(),
                                               style: .stock,
                                               logger: nil,
                                               preferences: ElementCallFakePreferencesStore(),
                                               permissions: permissions)
            controller.clock = MatrixRTCManualClock()
            controller.isAudioEnabled = false
            scriptJoin()
        }
        
        func scriptJoin() {
            let scripted = MatrixRTCScriptedCall(roomID: "!room:example.org", status: .connected(since: .now, isDegraded: false))
            let player = MatrixRTCScenarioPlayer(scenario: MatrixRTCScenario(name: "low_bandwidth", frames: []))
            self.player = player
            controller.scriptedJoin = {
                await player.start()
                return (scripted.call, player.call)
            }
        }
        
        func holdDialogs() -> Dialogs {
            let dialogs = Dialogs()
            permissions.answers = { _ in await dialogs.next() }
            return dialogs
        }
        
        func waitForCamera() async throws -> MatrixRTCMediaSession {
            for _ in 0..<1000 where controller.call?.isCameraEnabled != true {
                try await Task.sleep(for: .milliseconds(5))
            }
            return try #require(controller.call)
        }
        
        func hangUp() async throws {
            controller.hangUp()
            for _ in 0..<1000 where !controller.connection.isOver {
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(controller.connection.isOver)
        }
    }
    
    @MainActor
    private final class Dialogs {
        private var pending: [CheckedContinuation<Bool, Never>] = []
        private var early: [Bool] = []
        
        func next() async -> Bool {
            if !early.isEmpty {
                return early.removeFirst()
            }
            return await withCheckedContinuation { pending.append($0) }
        }
        
        func answer(_ granted: Bool) {
            if pending.isEmpty {
                early.append(granted)
            } else {
                pending.removeFirst().resume(returning: granted)
            }
        }
    }
}

/// Where the switch is offered and how the stage looks (055 R11, R19, R21).
@Suite("Low bandwidth mode: the screen")
struct LowBandwidthScreenTests {
    private typealias Fixtures = ElementCallPreviewFixtures
    
    @Test
    func theSwitchIsOfferedFromThreePeople() {
        var state = Fixtures.connected(tiles: Fixtures.group)
        state.isHandRaiseAvailable = true
        #expect(state.extraActions.last == .lowBandwidthMode)
        #expect(state.barSlot == .more)
    }
    
    /// Two members, a share included, are not a group call: no switch, and the indicator is the
    /// way out of a mode left on (R19, R20).
    @Test
    func aCallOfTwoOffersNoSwitchEvenWithAShare() {
        var state = Fixtures.connected(tiles: [Fixtures.alice, Fixtures.bob, Fixtures.share("Bob")])
        state.isHandRaiseAvailable = true
        #expect(!state.extraActions.contains(.lowBandwidthMode))
        
        _ = state.lowBandwidthMode.turnOn(isCameraEnabled: false)
        #expect(state.showsLowBandwidthIndicator)
    }
    
    @Test
    func theLobbyOffersNoSwitch() {
        var state = Fixtures.connected(tiles: Fixtures.group)
        state.lobby = ElementCallLobbyViewState(phase: .ready)
        #expect(!state.showsLowBandwidthModeControl)
    }
    
    /// R11, R21: a camera is drawn as off, a share as usual, and our own follows our camera.
    @Test
    func camerasAreMaskedAndSharesAreNot() {
        let camera = MatrixRTCTile(id: MatrixRTCTileID(memberID: "@b:example.com:B", kind: .person), userID: "@b:example.com", hasVideo: true)
        let share = MatrixRTCTile(id: MatrixRTCTileID(memberID: "@b:example.com:B", kind: .screenShare), userID: "@b:example.com", isHero: true, hasVideo: true)
        let tiles = ElementCallScreenViewModel.tiles(roster: MatrixRTCTileRoster([share, camera]),
                                                     own: nil,
                                                     profiles: [:],
                                                     youLabel: "You",
                                                     isLocalMicrophoneMuted: false,
                                                     localHasVideo: false,
                                                     isLowBandwidth: true)
        #expect(tiles.first { $0.id == camera.id }?.hasVideo == false)
        #expect(tiles.first { $0.id == share.id }?.hasVideo == true)
        #expect(tiles.map(\.id) == [share.id, camera.id], "the order is the core's, untouched")
    }
}

@MainActor
private func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
    for _ in 0..<1000 where !condition() {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition(), sourceLocation: sourceLocation)
}

private extension ElementCallConnection {
    var isOver: Bool {
        switch self {
        case .ended, .failed, .idle: true
        default: false
        }
    }
}
