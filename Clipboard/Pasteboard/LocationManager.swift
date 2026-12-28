//
//  LocationManager.swift
//  Clipboard
//
//  Created by Riley Testut on 11/6/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import CoreLocation

class LocationManager: NSObject
{
    private let locationManager: CLLocationManager

    /// Whether updates are wanted. They begin once iOS allows them.
    private var isStarted = false

    override init()
    {
        self.locationManager = CLLocationManager()
        // A distance filter of CLLocationDistanceMax stops updates almost entirely, which lets
        // iOS suspend the app. Continuous updates keep the location session (and the app) alive.
        self.locationManager.distanceFilter = kCLDistanceFilterNone
        self.locationManager.pausesLocationUpdatesAutomatically = false
        self.locationManager.allowsBackgroundLocationUpdates = true
        self.locationManager.showsBackgroundLocationIndicator = false
        self.locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        
        super.init()
        
        self.locationManager.delegate = self
    }
    
    func start()
    {
        self.isStarted = true

        if CLLocationManager.authorizationStatus() == .notDetermined || CLLocationManager.authorizationStatus() == .authorizedWhenInUse
        {
            self.locationManager.requestAlwaysAuthorization()
            return
        }
        
        self.locationManager.startUpdatingLocation()

        // Significant-change monitoring lets iOS relaunch the app after it has been terminated,
        // so background monitoring doesn't depend on the app still being in memory.
        self.locationManager.startMonitoringSignificantLocationChanges()

        // A user force-quit stops capture until the app is opened again. That is an
        // accepted limit (2026-10-25). Region monitoring was considered as a way to be
        // relaunched after a force-quit and dropped; see the "Surviving the app being
        // closed" section of docs/ios-pasteboard-background-access.md.
    }

    func stop()
    {
        self.locationManager.stopUpdatingLocation()
        self.locationManager.stopMonitoringSignificantLocationChanges()
        self.isStarted = false
    }
}

extension LocationManager: CLLocationManagerDelegate
{
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus)
    {
        // This also arrives as soon as the manager is made, whether or not it's wanted.
        guard self.isStarted, status == .authorizedAlways else { return }
        self.start()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Swift.Error)
    {
        Diagnostics.shared.log("Location failed: \(error)")
    }
}
