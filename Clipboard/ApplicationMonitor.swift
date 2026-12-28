//
//  ApplicationMonitor.swift
//  Clipboard
//
//  Created by Riley Testut on 6/27/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit

import ClipboardKit

/// Writes a small rolling log into the app's own caches, where a connected Mac can read it without a debugger or
/// Console. Nothing is written while Verbose Logging is off.
final class Diagnostics
{
    static let shared = Diagnostics()
    
    private let queue = DispatchQueue(label: "com.oliverames.clipboard.diagnostics")
    private let maximumSize = 256 * 1024
    
    private var fileURL: URL?
    {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("clipboard-diagnostics.log")
    }
    
    func log(_ message: String)
    {
        NSLog("Diagnostics: %@", message)
        
        guard UserDefaults.shared.captureDiagnosticsEnabled else { return }

        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        
        self.queue.async {
            self.append(line, to: self.fileURL)
        }
    }

    /// Everything logged so far, oldest first.
    func contents() -> String
    {
        self.queue.sync {
            self.fileURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
    }

    func clear()
    {
        self.queue.sync {
            guard let fileURL = self.fileURL else { return }
            try? FileManager.default.removeItem(at: fileURL)
        }
    }
}

private extension Diagnostics
{
    func append(_ text: String, to fileURL: URL?)
    {
        guard let fileURL = fileURL else { return }
        
        if let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = attributes[.size] as? Int,
           size > self.maximumSize
        {
            // Keep the newer half, from the start of a line.
            let newest = ((try? Data(contentsOf: fileURL)) ?? Data()).suffix(self.maximumSize / 2)
            try? Data(newest.drop { $0 != UInt8(ascii: "\n") }.dropFirst()).write(to: fileURL, options: .atomic)
        }
        
        if !FileManager.default.fileExists(atPath: fileURL.path)
        {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil, attributes: nil)
        }
        
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try? handle.close()
    }
}

class ApplicationMonitor
{
    static let shared = ApplicationMonitor()
    
    let pasteboardMonitor = PasteboardMonitor()
    let locationManager = LocationManager()
    
    private(set) var isMonitoring = false

    private var loggingObservation: NSKeyValueObservation?
    private var heartbeatTimer: Timer?
}

extension ApplicationMonitor
{
    func start()
    {
        guard !self.isMonitoring else { return }
        self.isMonitoring = true
        
        Diagnostics.shared.log("ApplicationMonitor start")
        
        self.startHeartbeat()
        
        self.pasteboardMonitor.start() { (result) in
            switch result
            {
            case .success:
                self.updateLocation()
                Diagnostics.shared.log("Monitoring started")
                
            case .failure(let error):
                self.isMonitoring = false
                Diagnostics.shared.log("Monitoring failed: \(error)")
            }
        }
    }

    /// Location only keeps the app running to hear copies made in other apps, so it's off when those aren't saved.
    /// Call this when the saving method changes.
    func updateLocation()
    {
        if UserDefaults.shared.backgroundSavingMethod == .off
        {
            self.locationManager.stop()
        }
        else
        {
            self.locationManager.start()
        }
    }
}

private extension ApplicationMonitor
{
    /// While Verbose Logging is on, leaves a line in the log every minute. A gap shows when iOS had suspended or ended the app.
    func startHeartbeat()
    {
        self.loggingObservation = UserDefaults.shared.observe(\.captureDiagnosticsEnabled, options: .initial) { [weak self] (defaults, change) in
            DispatchQueue.main.async {
                self?.heartbeatTimer?.invalidate()
                self?.heartbeatTimer = nil
                guard let self, UserDefaults.shared.captureDiagnosticsEnabled else { return }

                let timer = Timer(timeInterval: 60, repeats: true) { _ in
                    Diagnostics.shared.log("Heartbeat; state=\(UIApplication.shared.applicationState.rawValue)")
                }
                timer.tolerance = 15
                RunLoop.main.add(timer, forMode: .common)
                self.heartbeatTimer = timer
            }
        }
    }
}
