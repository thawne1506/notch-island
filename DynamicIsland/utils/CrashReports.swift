//
//  CrashReports.swift
//  DynamicIsland
//
//  macOS names a crash report after the process that crashed
//  ("NotchIsland-2026-12-23-101112.ips"); recent macOS writes `.ips`, older
//  versions `.crash`.
//

import Foundation

enum CrashReports {
    /// The app's process name, which prefixes its reports.
    static let processName = "NotchIsland"

    /// Whether a file in DiagnosticReports is a crash report of this app.
    static func isCrashReport(_ fileName: String) -> Bool {
        fileName.hasPrefix(processName + "-") && (fileName.hasSuffix(".ips") || fileName.hasSuffix(".crash"))
    }

    /// The newest crash report among `fileNames`. The timestamp in the name
    /// sorts in time order.
    static func latest(in fileNames: [String]) -> String? {
        fileNames.filter(isCrashReport).max()
    }
}
