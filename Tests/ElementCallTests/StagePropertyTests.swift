//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import ElementCallHost
@testable import ElementCallKit
@testable import ElementCallUI
import Foundation
import PropertyBased
import Testing

/// Random sequences of what happens to a stage — people joining, leaving, speaking and sharing,
/// scrolls, rotations, full screen, minimizing — through the real call, view model and layout, over
/// a session that windows its rosters as the core does. After each one the stage is let settle and
/// its invariants checked; a failure is shrunk to the fewest steps that still fail.
///
/// Every run draws new sequences. A failure prints the `.fixedSeed` that replays it, to put on the
/// test while fixing it and never to commit. `STAGE_PROPERTY_CASES` sets how many are run.
@MainActor
struct StagePropertyTests {
    @Test(.shrinking)
    func whatIsDrawnHasItsRecordAndIsWhatIsAskedFor() async {
        let cases = ProcessInfo.processInfo.environment["STAGE_PROPERTY_CASES"].flatMap(Int.init) ?? 100
        await propertyCheck(count: cases, input: StageStep.generator.array(of: 1...40)) { steps in
            if let failure = await PropertyStage.run(steps) {
                Issue.record("\(failure)")
            }
        }
    }
}

/// An event and how it lands. The chances are the step's own rather than drawn during the run, so
/// shrinking one step away leaves the others doing what they did.
nonisolated struct StageStep: CustomDebugStringConvertible {
    let event: StageEvent
    /// The next step lands on a stage still catching up with this one.
    let isHurried: Bool
    /// Picks the order effects run in.
    let order: UInt64
    
    static var generator: Generator<StageStep, some Sequence<(StageEvent.Drawn, Bool, UInt64)> & SendableMetatype> {
        zip(StageEvent.generator, Gen.bool(1.0 / 3), Gen.uint64().withoutShrink()).map { StageStep(event: $0, isHurried: $1, order: $2) }
    }
    
    /// What a failure lists, in an array, which prints its elements this way.
    var debugDescription: String {
        "\(event)\(isHurried ? " hurried" : "")"
    }
}

/// One thing that happens. Tiles are named by an index taken modulo what is there, so a step still
/// means something once the ones before it have been shrunk away.
nonisolated enum StageEvent {
    case join(Int)
    case leave(Int)
    case toggleVideo(Int)
    case toggleSpeaking(Int)
    case toggleShare(Int)
    case promote(Int)
    /// A fraction of the furthest the stage can scroll.
    case scroll(Double)
    case rotate
    case toggleFullscreen(Int)
    case nextHero
    case toggleMinimized
    case wait(Int)
    
    typealias Drawn = (index: Int, value: Any)
    
    static var generator: Generator<StageEvent, AnySequence<Drawn>> {
        let tile = Gen.int(in: 0...63)
        return Gen.frequency((14, Gen.int(in: 1...8).map(StageEvent.join)),
                             (8, tile.map(StageEvent.leave)),
                             (8, tile.map(StageEvent.toggleVideo)),
                             (8, tile.map(StageEvent.toggleSpeaking)),
                             (6, tile.map(StageEvent.toggleShare)),
                             (6, tile.map(StageEvent.promote)),
                             // The two ends are where a user lands most.
                             (14, Gen.element(of: [0.0, 1.0]).map { StageEvent.scroll($0 ?? 0) }),
                             (8, Gen.double(in: 0...1).map(StageEvent.scroll)),
                             (8, Gen.always(StageEvent.rotate)),
                             (7, tile.map(StageEvent.toggleFullscreen)),
                             (3, Gen.always(StageEvent.nextHero)),
                             (3, Gen.always(StageEvent.toggleMinimized)),
                             (7, Gen.element(of: [100, 1000, 6000]).map { StageEvent.wait($0 ?? 100) }))
    }
}

/// The stage without SwiftUI: the layout's input, and the effects `ElementCallStage` and the tiles'
/// video views have on the call. A value is declared only when it changes, as `onChange` does, and
/// the effects of one pass run in a random order, since SwiftUI promises none.
@MainActor
private final class PropertyStage {
    private let player: MatrixRTCScenarioPlayer
    private let controller: ElementCallController
    private let viewModel: ElementCallScreenViewModel
    private var random = Xoshiro(seed: (0, 0, 0, 1))
    
    private var roster: [MatrixRTCScenario.Token] = []
    private var joined = 0
    private var area = CGSize(width: 393, height: 734)
    private var scrollOffset: CGFloat = 0
    private var liveTileIDs: Set<MatrixRTCTileID> = []
    private var offsetBeforeFullscreen: CGFloat?
    private var isMinimized = false
    private var isHurried = false
    
    private struct Visibility: Equatable {
        var paused: Set<MatrixRTCTileID>
        var released: Set<MatrixRTCTileID>
    }
    
    private var seenVisibility: Visibility?
    private var seenWindow: MatrixRTCDetailWindow?
    private var mounted: [MatrixRTCTileID: (slot: VideoFrameSlot, size: CGSize)] = [:]
    
    private struct Broken: Error {
        let what: String
    }
    
    static func run(_ steps: [StageStep]) async -> String? {
        let stage = PropertyStage()
        defer { stage.controller.setSpotlightTile(nil) }
        await stage.player.start()
        var failure: String?
        for (index, step) in ([StageStep(event: .join(3), isHurried: false, order: 0)] + steps).enumerated() {
            do {
                stage.isHurried = step.isHurried && index < steps.count
                stage.random = Xoshiro(seed: (step.order, 0, 0, 1))
                try await stage.apply(step.event)
                guard !stage.isHurried else { continue }
                // A step with nothing to act on settles nothing, and the one before may have been hurried.
                try await stage.settle()
                try stage.check(hasWaited: {
                    if case .wait(6000) = step.event {
                        true
                    } else {
                        false
                    }
                }())
            } catch {
                failure = "after \(step.event): \((error as? Broken)?.what ?? "\(error)")\n\(stage.summary)"
                break
            }
        }
        await stage.player.call.disconnect()
        return failure
    }
    
    private init() {
        player = MatrixRTCScenarioPlayer(scenario: .init(name: "property", frames: []), appliesDetailWindow: true)
        controller = .fake(connection: .connected, call: player.call)
        viewModel = ElementCallScreenViewModel(controller: controller)
    }
    
    private var call: MatrixRTCMediaSession {
        player.call
    }
    
    private var context: ElementCallScreenContext {
        viewModel.context
    }
    
    // MARK: - Steps
    
    // One case per kind of event; splitting it would only hide the list.
    // swiftlint:disable:next cyclomatic_complexity
    private func apply(_ event: StageEvent) async throws {
        let people = roster.indices.filter { roster[$0].kind == .person }
        func person(_ index: Int) -> Int? {
            people.isEmpty ? nil : people[index % people.count]
        }
        switch event {
        case .join(let count):
            var next = roster
            for _ in 0..<count where next.count < 40 {
                joined += 1
                next.append(.init(name: "M\(joined)", hasVideo: joined % 5 != 0))
            }
            try await publish(next)
        case .leave(let index):
            guard let index = person(index) else { return }
            try await publish(roster.filter { $0.name != roster[index].name })
        case .toggleVideo(let index):
            guard let index = person(index) else { return }
            var next = roster
            next[index].hasVideo.toggle()
            try await publish(next)
        case .toggleSpeaking(let index):
            guard let index = person(index) else { return }
            var next = roster
            next[index].isSpeaking.toggle()
            try await publish(next)
        case .toggleShare(let index):
            guard let index = person(index) else { return }
            let name = roster[index].name
            var next = roster.filter { !($0.name == name && $0.kind == .screenShare) }
            if next.count == roster.count {
                next.insert(.init(name: name, kind: .screenShare, isHero: true, hasVideo: true), at: 0)
            }
            try await publish(next)
        case .promote(let index):
            guard let index = person(index) else { return }
            var next = roster
            next.insert(next.remove(at: index), at: next.firstIndex { !$0.isHero } ?? 0)
            try await publish(next)
        case .scroll(let fraction):
            guard !isMinimized, context.fullscreenTileID == nil else { return }
            // In screenfuls, as a finger does: a pass at each offset on the way.
            let target = arrange().maxScrollOffset * fraction
            let start = scrollOffset
            let passes = max(1, Int((abs(target - start) / 200).rounded(.up)))
            for index in 1...passes {
                scrollOffset = start + (target - start) * CGFloat(index) / CGFloat(passes)
                pass()
            }
            try await settle()
        case .rotate:
            area = CGSize(width: area.height, height: area.width)
            try await settle()
        case .toggleFullscreen(let index):
            guard !isMinimized else { return }
            if context.fullscreenTileID != nil {
                context.fullscreenTileID = nil
                if let offsetBeforeFullscreen {
                    scrollOffset = offsetBeforeFullscreen
                }
                offsetBeforeFullscreen = nil
            } else if !roster.isEmpty {
                offsetBeforeFullscreen = scrollOffset
                context.fullscreenTileID = roster[index % roster.count].tileID
            }
            try await settle()
        case .nextHero:
            let heroes = ElementCallSpotlight.heroes(in: context.viewState.tiles)
            guard let spotlight = context.viewState.spotlightID, let shown = heroes.firstIndex(of: spotlight), shown + 1 < heroes.count else { return }
            context.shownHeroID = heroes[shown + 1]
            try await settle()
        case .toggleMinimized:
            isMinimized.toggle()
            if isMinimized {
                for id in Array(mounted.keys) {
                    unmount(id)
                }
                seenVisibility = nil
                seenWindow = nil
                liveTileIDs = []
                let pictureInPicture = context.viewState.pictureInPictureTile
                let also = [pictureInPicture.id, call.pictureInPictureCandidate(spotlight: pictureInPicture.id, isExact: pictureInPicture.isExact)].compactMap(\.self)
                call.setDetailWindow(.init(ranks: 0..<ElementCallView.minimizedDetailWindowLength, also: Set(also)))
            } else {
                scrollOffset = 0
            }
            try await settle()
        case .wait(let milliseconds):
            // In small steps: timers a second apart must fire in their order, not in one jump.
            isHurried = false
            for _ in 0..<max(1, milliseconds / 500) {
                await player.settle()
                player.clock.advance(by: .milliseconds(min(milliseconds, 500)))
                try await settle()
            }
        }
    }
    
    /// As the core does it: what tiles say lands at once, in the order already held, and a new order
    /// 300 ms later.
    private func publish(_ next: [MatrixRTCScenario.Token]) async throws {
        let byID = Dictionary(uniqueKeysWithValues: next.map { ($0.tileID, $0) })
        let held = roster.compactMap { byID[$0.tileID] }
        if !roster.isEmpty, held.map(\.tileID) != next.map(\.tileID) {
            roster = held
            player.session.push(roster: held)
            // Sometimes the new order lands on a stage still catching up with the last.
            if Bool.random(using: &random) {
                try await settle()
            }
            player.clock.advance(by: .milliseconds(300))
        }
        roster = next
        player.session.push(roster: next)
        try await settle()
    }
    
    // MARK: - The stage
    
    private func arrange() -> ElementCallStageLayout {
        .compute(.init(tiles: context.viewState.tiles,
                       spotlightID: context.viewState.spotlightID,
                       fullscreenID: context.fullscreenTileID,
                       scrollOffset: scrollOffset,
                       liveTileIDs: liveTileIDs,
                       metrics: .init(area: area, bottomInset: 34, controlsClearance: ElementCallView.controlsClearance),
                       speakerID: context.viewState.smallCallSpeakerID,
                       floatingInsets: .init(top: 0, bottom: ElementCallView.controlsClearance)))
    }
    
    /// One SwiftUI pass. True if it changed anything.
    @discardableResult
    private func pass() -> Bool {
        guard !isMinimized else { return false }
        // The screen clears a full-screen tile that has gone.
        if let id = context.fullscreenTileID, !context.viewState.tiles.contains(where: { $0.id == id }) {
            context.fullscreenTileID = nil
            offsetBeforeFullscreen = nil
        }
        let layout = arrange()
        var effects = [() -> Void]()
        let visibility = Visibility(paused: Set(layout.placements.filter { $0.visibility == .paused }.map(\.id)), released: layout.hiddenTileIDs)
        if visibility != seenVisibility {
            seenVisibility = visibility
            effects.append { [call] in call.setVideoVisibility(paused: visibility.paused, released: visibility.released) }
        }
        if layout.detailWindow != seenWindow {
            seenWindow = layout.detailWindow
            effects.append { [call] in call.setDetailWindow(layout.detailWindow) }
        }
        let drawn = Dictionary(uniqueKeysWithValues: layout.placements.filter { !$0.tile.isLocal && $0.tile.hasVideo }.map { ($0.id, Self.pixels($0.frame)) })
        // Sorted, so the shuffle below is the seed's and not the hash table's.
        for id in mounted.keys.sorted(by: Self.isBefore) where drawn[id] == nil {
            effects.append { [self] in unmount(id) }
        }
        for (id, size) in drawn.sorted(by: { Self.isBefore($0.key, $1.key) }) where mounted[id]?.size != size {
            effects.append { [self] in mount(id, size: size) }
        }
        let live = Set(layout.placements.filter { $0.visibility == .live }.map(\.id))
        let clamped = min(scrollOffset, layout.maxScrollOffset)
        let isChanged = !effects.isEmpty || live != liveTileIDs || clamped != scrollOffset
        effects.shuffled(using: &random).forEach { $0() }
        liveTileIDs = live
        scrollOffset = clamped
        return isChanged
    }
    
    private static func isBefore(_ one: MatrixRTCTileID, _ other: MatrixRTCTileID) -> Bool {
        (one.memberID, one.kind == .person ? 0 : 1) < (other.memberID, other.kind == .person ? 0 : 1)
    }
    
    private static func pixels(_ frame: CGRect) -> CGSize {
        CGSize(width: frame.width * 3, height: frame.height * 3)
    }
    
    private func mount(_ id: MatrixRTCTileID, size: CGSize) {
        let slot = mounted[id]?.slot ?? VideoFrameSlot()
        if mounted[id] == nil {
            call.attachVideo(slot, memberID: id.memberID, kind: id.kind.videoStreamKind)
        }
        mounted[id] = (slot, size)
        call.reportDrawnSize(size, slot: slot, memberID: id.memberID, kind: id.kind.videoStreamKind)
    }
    
    private func unmount(_ id: MatrixRTCTileID) {
        guard let slot = mounted.removeValue(forKey: id)?.slot else { return }
        call.detachVideo(slot, memberID: id.memberID, kind: id.kind.videoStreamKind)
    }
    
    /// Passes until nothing moves: the call holds the session's last roster, the screen shows it, and
    /// the layout has nothing left to declare. A stage that never gets there is itself a failure.
    private func settle() async throws {
        if isHurried {
            pass()
            await Task.yield()
            return
        }
        let deadline = ContinuousClock.now + .seconds(3)
        var quiet = 0
        while quiet < 3 {
            guard ContinuousClock.now < deadline else { throw Broken(what: "the stage never settled") }
            await player.settle()
            let isChanged = pass()
            if isChanged || !isCaughtUp {
                quiet = 0
                try? await Task.sleep(for: .milliseconds(1))
            } else {
                quiet += 1
            }
        }
    }
    
    private var isCaughtUp: Bool {
        guard call.tiles == MatrixRTCTileRoster(player.session.roster(), localMemberID: player.session.localMemberID) else { return false }
        let shown = context.viewState.tiles.filter { !$0.isLocal }
        return shown.map(\.id) == call.tiles.order.map(\.id)
            && shown.allSatisfy { $0.hasVideo == (call.tiles.detail[$0.id]?.hasVideo ?? false) && $0.isSpeaking == (call.tiles.detail[$0.id]?.isSpeaking ?? false) }
    }
    
    // MARK: - Invariants
    
    private func check(hasWaited: Bool) throws {
        let layout = isMinimized ? nil : arrange()
        let placements = (layout?.placements ?? []).filter { !$0.tile.isLocal }
        let placed = Set(placements.map(\.id))
        func require(_ condition: Bool, _ what: @autoclosure () -> String) throws {
            guard condition else { throw Broken(what: what()) }
        }
        if let layout {
            let everyone = Set(roster.map(\.tileID))
            let hidden = layout.hiddenTileIDs.filter { $0.memberID != player.session.localMemberID }
            try require(placed.count == placements.count, "a tile is placed twice")
            try require(placed.isDisjoint(with: hidden) && placed.union(hidden) == everyone, "a tile is neither placed nor hidden, or both")
            let grid = layout.placements.filter { $0.appearance == .card && !$0.isSpotlight }
            for (index, one) in grid.enumerated() {
                for other in grid[(index + 1)...] {
                    try require(!one.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame.insetBy(dx: 0.5, dy: 0.5)), "\(name(one.id)) and \(name(other.id)) overlap")
                }
            }
            for placement in placements {
                try require(placement.visibility == .live || !placement.frame.intersects(layout.viewport), "\(name(placement.id)) is on screen but not live")
                try require(call.tiles.detail[placement.id] != nil, "\(name(placement.id)) is drawn without its record")
            }
        }
        for token in roster {
            let id = token.tileID
            let asked = player.session.lastConstraints(for: MatrixRTCStreamRef(id))
            let placement = placements.first { $0.id == id }
            if let placement, placement.visibility == .live {
                guard token.hasVideo else { continue }
                let size = Self.pixels(placement.frame)
                let snapped = CGSize(width: (size.width / 16).rounded() * 16, height: (size.height / 16).rounded() * 16)
                try require(asked == .init(isEnabled: true, isVisible: true, pixelSize: snapped), "\(name(id)) is live at \(snapped) but was asked for as \(String(describing: asked))")
            } else if layout != nil || hasWaited {
                // Minimized, a stream goes on for the linger after its last view.
                try require(asked?.isVisible != true, "\(name(id)) is off screen but still asked for")
            }
            if hasWaited, layout?.hiddenTileIDs.contains(id) == true {
                try require(asked?.isEnabled != true, "\(name(id)) is hidden but was never released")
            }
        }
    }
    
    private func name(_ id: MatrixRTCTileID) -> String {
        (roster.first { $0.tileID == id }?.name ?? id.memberID) + (id.kind == .screenShare ? "#" : "")
    }
    
    private var summary: String {
        let layout = arrange()
        let window = player.session.detailWindow
        return """
        \(Int(area.width))x\(Int(area.height)) offset \(Int(scrollOffset)) minimized \(isMinimized) fullscreen \(context.fullscreenTileID.map(name) ?? "-") spotlight \(context.viewState.spotlightID.map(name) ?? "-")
        order \(roster.map { name($0.tileID) + ($0.isSpeaking ? "!" : "") + ($0.hasVideo ? "v" : "") }.joined(separator: " "))
        window wanted \(layout.detailWindow.ranks) also \(layout.detailWindow.also.map(name)), declared \(window.map { "\($0.offset)..<\($0.offset + $0.length) also \($0.also.map(name))" } ?? "none")
        placed \(layout.placements.map { "\(name($0.id)):\($0.visibility)" }.joined(separator: " "))
        without record \(roster.map(\.tileID).filter { call.tiles.detail[$0] == nil }.map(name))
        """
    }
}
