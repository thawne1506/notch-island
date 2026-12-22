//
//  TrackpadHaptics.swift
//  DynamicIsland
//
//  A buzz from the Force Touch trackpad's actuator, felt even though the
//  notch never makes the app active: NSHapticFeedbackManager stays silent for
//  an app that isn't frontmost.
//

import AppKit

enum TrackpadHaptics {
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias GetDeviceID = @convention(c) (CFTypeRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias CreateActuator = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32
    private typealias Close = @convention(c) (CFTypeRef) -> Int32

    /// The private framework's functions, looked up once; nil when it is missing.
    private static let api: (CreateList, GetDeviceID, CreateActuator, Open, Actuate, Close)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let list = dlsym(handle, "MTDeviceCreateList"),
              let deviceID = dlsym(handle, "MTDeviceGetDeviceID"),
              let create = dlsym(handle, "MTActuatorCreateFromDeviceID"),
              let open = dlsym(handle, "MTActuatorOpen"),
              let actuate = dlsym(handle, "MTActuatorActuate"),
              let close = dlsym(handle, "MTActuatorClose")
        else { return nil }
        return (
            unsafeBitCast(list, to: CreateList.self),
            unsafeBitCast(deviceID, to: GetDeviceID.self),
            unsafeBitCast(create, to: CreateActuator.self),
            unsafeBitCast(open, to: Open.self),
            unsafeBitCast(actuate, to: Actuate.self),
            unsafeBitCast(close, to: Close.self)
        )
    }()

    /// A short buzz, like a phone vibrating: a firm tap from the actuator,
    /// repeated quickly enough to run together.
    static func buzz(duration: TimeInterval = 0.1, interval: TimeInterval = 0.014) {
        guard let (createList, getDeviceID, createActuator, open, actuate, close) = api,
              let devices = createList()?.takeRetainedValue() as? [CFTypeRef] else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            return
        }
        let actuators: [CFTypeRef] = devices.compactMap { device in
            var id: UInt64 = 0
            guard getDeviceID(device, &id) == 0, id != 0,
                  let actuator = createActuator(id)?.takeRetainedValue(),
                  open(actuator) == 0 else { return nil }
            return actuator
        }
        guard !actuators.isEmpty else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            return
        }
        // Off the main thread: the pulses are timed by sleeping between them.
        DispatchQueue.global(qos: .userInteractive).async {
            let pulses = max(1, Int(duration / interval))
            for _ in 0..<pulses {
                // The actuator's built-in waveforms run from weak (3) to firm
                // (6); 5 is a step below the firmest.
                for actuator in actuators { _ = actuate(actuator, 5, 0, 0, 0) }
                Thread.sleep(forTimeInterval: interval)
            }
            for actuator in actuators { _ = close(actuator) }
        }
    }
}
