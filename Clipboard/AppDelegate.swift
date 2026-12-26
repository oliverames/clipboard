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

        // Override point for customization after application launch.
        print(RoxasVersionNumber)
        
        Diagnostics.shared.log("App launched; state=\(UIApplication.shared.applicationState.rawValue)")
        
        UserDefaults.shared.registerAppDefaults()
        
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

            if case .success = result
            {
                DispatchQueue.main.async {
                    PlaceNames.migrateLegacyCache(in: DatabaseManager.shared.persistentContainer.viewContext)
                }
            }

            #if DEBUG
            DemoClippings.seedIfRequested()
            #endif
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
