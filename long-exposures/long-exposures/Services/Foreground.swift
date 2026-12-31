//
//  Foreground.swift
//  long-exposures
//
//  iOS stops video decoding and GPU work as soon as the app leaves the screen.
//

import UIKit

@MainActor
enum Foreground {

    private static var timesLeft = 0
    private static let observer = NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { timesLeft += 1 } }

    /// runs `work`, starting it over if the app was left in the meantime.
    static func run<T>(_ work: () async throws -> T) async throws -> T {
        _ = observer
        while true {
            while UIApplication.shared.applicationState == .background {
                try await Task.sleep(for: .milliseconds(200))
            }
            let before = timesLeft
            let result: Result<T, Error>
            do { result = .success(try await work()) } catch { result = .failure(error) }
            // even a success can't be trusted: frames drawn in the background come out blank
            if timesLeft == before { return try result.get() }
            try Task.checkCancellation()
        }
    }
}
