//
//  AppDelegate.swift
//  Clipboard
//
//  Created by Riley Testut on 6/10/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import AVFoundation

import ClipboardKit
import Roxas

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    {
        // First, so a crash anywhere in startup is caught. Off unless the build carries a DSN.
        CrashReporting.start()

        // Before anything reads a setting or a clipping.
        TestStore.update()

        // Override point for customization after application launch.
        print(RoxasVersionNumber)
        
        Diagnostics.shared.log("App launched; state=\(UIApplication.shared.applicationState.rawValue)")

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil) }
        }, CFNotificationName.didChangePasteStack.rawValue, nil, .deliverImmediately)
        
        PasteStackActivityController.shared.start()

        UserDefaults.shared.registerAppDefaults()
        SavingGap.startTracking()
        
        func printError<T>(from result: Result<T, Error>, title: String)
        {
            guard let error = result.error else { return }
            print(title, error)
        }
        
        #if DEBUG
        DemoClippings.skipOnboardingIfRequested()
        #endif

        DatabaseManager.shared.prepare() { result in
            printError(from: result, title: "Database Error:")
            if case .failure(let error) = result
            {
                CrashReporting.report(.database, "Database failed to load", error: error)
            }

            #if DEBUG
            DemoClippings.seedIfRequested()
            #endif

            if case .success = result
            {
                DatabaseManager.shared.classifyClippings()
                DispatchQueue.main.async {
                    PasteStackActivityController.shared.update()
                    CloudSync.shared.start()
                }
            }
        }
        
        ApplicationMonitor.shared.start()
        
        #if DEBUG
        // Stages the capture ledger into the app's Documents directory so the device
        // test script can pull it off the phone with devicectl:
        //   devicectl device process launch --environment-variables '{"CLIPBOARD_EXPORT_LEDGER":"1"}' ...
        if ProcessInfo.processInfo.environment["CLIPBOARD_EXPORT_LEDGER"] == "1",
           let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        {
            let exported = CaptureLedger.shared.exportCopy(to: documents.appendingPathComponent("capture-ledger.jsonl"))
            NSLog("Capture ledger export requested; succeeded=%d", exported)

            Task {
                try? await DiagnosticsReport.make().write(to: documents.appendingPathComponent("capture-report.txt"), atomically: true, encoding: .utf8)

                // Each phase of a test counts from nothing.
                if TestStore.isActive { CaptureLedger.shared.clear() }
            }
        }

        // Lets a simulator or device run exercise the private reader without
        // going through a URL prompt:
        //   simctl launch --env CLIPBOARD_DAEMON_SELFTEST=1 ...
        if ProcessInfo.processInfo.environment["CLIPBOARD_DAEMON_SELFTEST"] == "1"
        {
            NSLog("Pasteboard daemon reader available: %d", PasteboardDaemonReader.isAvailable())
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSLog("Running pasteboard daemon self-test.")
                ApplicationMonitor.shared.pasteboardMonitor.savePasteboardUsingDaemonReader()
            }
        }
        #endif
        
        return true
    }
    
    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }
}
