//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

struct OnboardingFlow: Codable, Equatable {
    enum Platform: Codable, Equatable { case iPhone, iPad }
    enum Step: Codable, Equatable { case choosePublication, chooseControlTarget, watchIntro, reader, iPadHandoff, completed }
    enum ControlTarget: Codable, Equatable { case iPhone, iPad }
    enum Effect: Equatable { case none, showIPadPaywall }

    enum PublicationSource: Codable, Equatable {
        case user, sample
        var analyticsValue: String { self == .user ? "user" : "sample" }
    }

    struct PublicationSelection: Codable, Equatable {
        let bookID: Int64
        let source: PublicationSource
    }

    private(set) var platform: Platform
    private(set) var step: Step = .choosePublication
    private(set) var publication: PublicationSelection?
    private(set) var controlTarget: ControlTarget?
    private(set) var isWatchSetupComplete = false

    var tourPages: Range<Int> { platform == .iPhone && step == .choosePublication ? 2..<3 : 0..<3 }
    var shouldShowWatchGuide: Bool { platform == .iPhone }

    init(platform: Platform) {
        self.platform = platform
        self.step = platform == .iPhone ? .watchIntro : .choosePublication
    }

    mutating func didFinishWatchIntro() {
        if step == .watchIntro { step = .choosePublication }
    }

    mutating func didChoosePublication(bookID: Int64, source: PublicationSource) {
        publication = PublicationSelection(bookID: bookID, source: source)
        controlTarget = nil
        step = .reader
    }

    @discardableResult
    mutating func didChooseControlTarget(_ target: ControlTarget, hasProAccess: Bool) -> Effect {
        skipControlTarget()
        return .none
    }

    mutating func skipControlTarget() {
        controlTarget = nil
        step = .reader
    }

    mutating func didCompleteWatchPageTurn() {
        isWatchSetupComplete = true
        step = .completed
    }

    mutating func didFinishTour() {
        guard step != .completed else { return }
        controlTarget = nil
        step = .reader
    }

    mutating func finish() { step = .completed }

    func normalizedForAutomaticRouting() -> OnboardingFlow {
        var copy = self
        if copy.step == .chooseControlTarget || copy.step == .iPadHandoff {
            copy.step = .reader
            copy.controlTarget = nil
        }
        return copy
    }
}

struct OnboardingProgressStore {
    private let defaults: UserDefaults
    private let key = "onboardingProgress.v2"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load(platform: OnboardingFlow.Platform) -> OnboardingFlow {
        guard let data = defaults.data(forKey: key),
              let flow = try? JSONDecoder().decode(OnboardingFlow.self, from: data) else {
            return OnboardingFlow(platform: platform)
        }
        return flow.normalizedForAutomaticRouting()
    }

    func save(_ flow: OnboardingFlow) {
        if let data = try? JSONEncoder().encode(flow) { defaults.set(data, forKey: key) }
    }

    func reset() { defaults.removeObject(forKey: key) }
}
