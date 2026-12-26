import Foundation
import IOKit

/// One finger on the trackpad. x/y are normalized 0...1 (x: left→right, y: bottom→top).
struct Touch {
    let id: Int32
    let x: Double
    let y: Double
    let size: Double      // contact size (palms are big)
    let majorAxis: Double // contact ellipse length
}

/// Called on the main thread with (deviceID, fingers currently touching).
var gTouchHandler: ((UInt, [Touch]) -> Void)?

// MultitouchSupport.framework is private, so we load it at runtime.
// Contact-frame callback: (device, fingers*, count, timestamp, frame)
typealias MTContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
private typealias MTStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
private typealias MTStopFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

// Layout of the private MTTouch struct (96 bytes).
private let kFingerStride = 96
private let kOffIdentifier = 16
private let kOffState = 20
private let kOffNormX = 32
private let kOffNormY = 36
private let kOffSize = 48
private let kOffMajor = 60

private let mtCallback: MTContactCallback = { device, data, count, _, _ in
    var touches: [Touch] = []
    if let data = data, count > 0 {
        for i in 0..<Int(count) {
            let f = data + i * kFingerStride
            let state = f.load(fromByteOffset: kOffState, as: Int32.self)
            // 4 = firmly touching. Hovering / just-landing / lifting / lingering are ignored,
            // so a finger hovering or barely grazing the surface can't start anything.
            guard state == 4 else { continue }
            touches.append(Touch(
                id: f.load(fromByteOffset: kOffIdentifier, as: Int32.self),
                x: Double(f.load(fromByteOffset: kOffNormX, as: Float.self)),
                y: Double(f.load(fromByteOffset: kOffNormY, as: Float.self)),
                size: Double(f.load(fromByteOffset: kOffSize, as: Float.self)),
                majorAxis: Double(f.load(fromByteOffset: kOffMajor, as: Float.self))))
        }
    }
    let dev = UInt(bitPattern: device)
    DispatchQueue.main.async { gTouchHandler?(dev, touches) }
    return 0
}

final class Multitouch {
    static let shared = Multitouch()

    private let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private lazy var createList: MTDeviceCreateListFn? = sym("MTDeviceCreateList")
    private lazy var register: MTRegisterFn? = sym("MTRegisterContactFrameCallback")
    private lazy var unregister: MTRegisterFn? = sym("MTUnregisterContactFrameCallback")
    private lazy var startDevice: MTStartFn? = sym("MTDeviceStart")
    private lazy var stopDevice: MTStopFn? = sym("MTDeviceStop")

    private var devices: [UnsafeMutableRawPointer] = []
    private var deviceList: CFArray?   // keep the list alive while devices are in use
    private var notifyPort: IONotificationPortRef?
    private var restartWork: DispatchWorkItem?

    private func sym<T>(_ name: String) -> T? {
        guard let handle = handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    var isAvailable: Bool { createList != nil && register != nil && startDevice != nil }
    var deviceCount: Int { devices.count }

    func start() {
        guard isAvailable, devices.isEmpty, let list = createList?()?.takeUnretainedValue() else { return }
        deviceList = list
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            register?(dev, mtCallback)
            _ = startDevice?(dev, 0)
            devices.append(dev)
        }
        Log.info("Multitouch started with \(devices.count) device(s)")
    }

    func stop() {
        for dev in devices {
            unregister?(dev, mtCallback)
            _ = stopDevice?(dev)
        }
        devices.removeAll()
        deviceList = nil
    }

    /// Restart shortly (debounced). Needed after sleep/wake and when a Magic Trackpad connects.
    func scheduleRestart(after delay: Double = 1.5) {
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stop()
            self?.start()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Watch IOKit for trackpads appearing (e.g. Bluetooth Magic Trackpad) and restart.
    func watchForNewDevices() {
        guard notifyPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        var iterator: io_iterator_t = 0
        let cb: IOServiceMatchingCallback = { _, iter in
            var any = false
            while case let obj = IOIteratorNext(iter), obj != 0 { IOObjectRelease(obj); any = true }
            if any { Multitouch.shared.scheduleRestart() }
        }
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
                                         IOServiceMatching("AppleMultitouchDevice"), cb, nil, &iterator)
        // Drain the initial matches to arm the notification.
        while case let obj = IOIteratorNext(iterator), obj != 0 { IOObjectRelease(obj) }
    }
}
