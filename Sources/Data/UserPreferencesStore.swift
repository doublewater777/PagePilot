//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumNavigator

protocol UserPreferencesStore {
    associatedtype Preferences: ConfigurablePreferences
    func preferences(for bookId: Book.Id) async throws -> Preferences
    func savePreferences(_ preferences: Preferences, of bookId: Book.Id) async throws
    func preferencesPublisher(for bookId: Book.Id) -> AnyPublisher<Preferences, Never>
}

/// Splits preferences between publication-specific (database) and shared (UserDefaults) stores.
final class CompositeUserPreferencesStore<Preferences: ConfigurablePreferences>: UserPreferencesStore {
    private let publicationStore: AnyUserPreferencesStore<Preferences>
    private let sharedStore: AnyUserPreferencesStore<Preferences>
    private let publicationFilter: (Preferences) -> Preferences
    private let sharedFilter: (Preferences) -> Preferences

    init<S1: UserPreferencesStore, S2: UserPreferencesStore>(
        publicationStore: S1,
        sharedStore: S2,
        publicationFilter: @escaping (Preferences) -> Preferences,
        sharedFilter: @escaping (Preferences) -> Preferences
    ) where S1.Preferences == Preferences, S2.Preferences == Preferences {
        self.publicationStore = publicationStore.eraseToAnyPreferencesStore()
        self.sharedStore = sharedStore.eraseToAnyPreferencesStore()
        self.publicationFilter = publicationFilter
        self.sharedFilter = sharedFilter
    }

    func preferences(for bookId: Book.Id) async throws -> Preferences {
        try await sharedStore.preferences(for: bookId).merging(publicationStore.preferences(for: bookId))
    }

    func savePreferences(_ preferences: Preferences, of bookId: Book.Id) async throws {
        try await publicationStore.savePreferences(publicationFilter(preferences), of: bookId)
        try await sharedStore.savePreferences(sharedFilter(preferences), of: bookId)
    }

    func preferencesPublisher(for bookId: Book.Id) -> AnyPublisher<Preferences, Never> {
        publicationStore.preferencesPublisher(for: bookId)
            .combineLatest(sharedStore.preferencesPublisher(for: bookId)) { $1.merging($0) }
            .eraseToAnyPublisher()
    }
}

final class DatabaseUserPreferencesStore<Preferences: ConfigurablePreferences>: UserPreferencesStore {
    private let books: BookRepository

    init(books: BookRepository) { self.books = books }

    func savePreferences(_ preferences: Preferences, of bookId: Book.Id) async throws {
        try await books.savePreferences(preferences, of: bookId)
    }

    func preferences(for bookId: Book.Id) async throws -> Preferences {
        try await books.get(bookId)?.preferences() ?? .empty
    }

    func preferencesPublisher(for bookId: Book.Id) -> AnyPublisher<Preferences, Never> {
        books.observe(bookId)
            .tryMap { try ($0?.preferences() as Preferences?) ?? .empty }
            .removeDuplicates()
            .assertNoFailure()
            .eraseToAnyPublisher()
    }
}

final class UserDefaultsUserPreferencesStore<Preferences: ConfigurablePreferences>: UserPreferencesStore {
    private let userDefaults: UserDefaults
    private let key = String(reflecting: Preferences.self)

    init(userDefaults: UserDefaults = .standard) { self.userDefaults = userDefaults }

    @MainActor
    func preferences(for bookId: Book.Id) async throws -> Preferences {
        guard let data = userDefaults.userPreferences[key] else { return .empty }
        return try JSONDecoder().decode(Preferences.self, from: data)
    }

    @MainActor
    func savePreferences(_ preferences: Preferences, of bookId: Book.Id) async throws {
        var userPrefs = userDefaults.userPreferences
        userPrefs[key] = try JSONEncoder().encode(preferences)
        userDefaults.userPreferences = userPrefs
    }

    func preferencesPublisher(for bookId: Book.Id) -> AnyPublisher<Preferences, Never> {
        userDefaults.publisher(for: \.userPreferences)
            .tryCompactMap { [key] dict in
                try dict[key].flatMap { try JSONDecoder().decode(Preferences.self, from: $0) }
            }
            .assertNoFailure()
            .eraseToAnyPublisher()
    }
}

private extension UserDefaults {
    @objc dynamic var userPreferences: [String: Data] {
        get { object(forKey: "userPreferences") as? [String: Data] ?? [:] }
        set { set(newValue, forKey: "userPreferences") }
    }
}

extension UserPreferencesStore {
    public func eraseToAnyPreferencesStore() -> AnyUserPreferencesStore<Preferences> {
        AnyUserPreferencesStore(self)
    }
}

struct AnyUserPreferencesStore<Preferences: ConfigurablePreferences>: UserPreferencesStore {
    private let _preferences: (Book.Id) async throws -> Preferences
    private let _savePreferences: (Preferences, Book.Id) async throws -> Void
    private let _preferencesPublisher: (Book.Id) -> AnyPublisher<Preferences, Never>

    init<P: UserPreferencesStore>(_ preferencesStore: P) where P.Preferences == Preferences {
        _preferences = preferencesStore.preferences
        _savePreferences = preferencesStore.savePreferences
        _preferencesPublisher = preferencesStore.preferencesPublisher
    }

    func preferences(for bookId: Book.Id) async throws -> Preferences { try await _preferences(bookId) }
    func savePreferences(_ preferences: Preferences, of bookId: Book.Id) async throws { try await _savePreferences(preferences, bookId) }
    func preferencesPublisher(for bookId: Book.Id) -> AnyPublisher<Preferences, Never> { _preferencesPublisher(bookId) }
}
