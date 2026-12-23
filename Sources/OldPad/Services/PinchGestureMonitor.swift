import Foundation

/// Monitors global 4-finger / thumb+3-finger pinch-in gestures on Apple trackpads
/// by dynamically loading `MultitouchSupport.framework` (no hard link dependency).
final class PinchGestureMonitor {
    fileprivate struct MTPoint {
        var x: Float
        var y: Float
    }

    fileprivate struct MTVector {
        var position: MTPoint
        var velocity: MTPoint
    }

    fileprivate struct MTTouch {
        var frame: Int32
        var timestamp: Double
        var pathIndex: Int32
        var state: UInt32
        var fingerID: Int32
        var handID: Int32
        var normalizedVector: MTVector
        var zTotal: Float
        var field9: Int32
        var angle: Float
        var majorAxis: Float
        var minorAxis: Float
        var absoluteVector: MTVector
        var field14: Int32
        var field15: Int32
        var zDensity: Float
    }

    private typealias MTDeviceRef = UnsafeMutableRawPointer
    private typealias MTContactCallback = @convention(c) (
        MTDeviceRef?,
        UnsafeMutableRawPointer?,
        Int32,
        Double,
        Int32
    ) -> Int32

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTRegisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
    private typealias MTUnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
    private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Int32
    private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Int32

    private static let instanceLock = NSLock()
    private static var activeInstance: PinchGestureMonitor?

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var deviceList: CFArray?
    private var devices: [MTDeviceRef] = []
    private var unregisterFn: MTUnregisterCallbackFn?
    private var stopFn: MTDeviceStopFn?

    // Gesture tracking state (accessed on MultitouchSupport callback queue)
    private let stateLock = NSLock()
    private var minSpread: Float?
    private var peakSpread: Float = 0
    private var swipeStartCentroid: (x: Float, y: Float)?
    private var swipeFingerCount: Int = 0
    private var hasFiredForGesture = false
    private var lastTriggerTime: Double = 0

    private(set) var isRunning = false
    var onPinchIn: (() -> Void)?
    var onPinchOut: (() -> Void)?
    var onMissionControlSwipe: (() -> Void)?

    private static let contactCallback: MTContactCallback = { _, rawTouches, count, timestamp, _ in
        instanceLock.lock()
        let monitor = PinchGestureMonitor.activeInstance
        instanceLock.unlock()
        guard let monitor,
              let rawTouches,
              count > 0 else {
            return 0
        }
        let touches = rawTouches.assumingMemoryBound(to: MTTouch.self)
        monitor.processTouches(touches, count: Int(count), timestamp: timestamp)
        return 0
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard !isRunning else { return }

        guard let handle = frameworkHandle ?? dlopen(
            "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
            RTLD_LAZY
        ) else {
            NSLog("[OldPad] MultitouchSupport.framework unavailable; 4-finger pinch disabled.")
            return
        }
        frameworkHandle = handle

        guard let createListSym = dlsym(handle, "MTDeviceCreateList"),
              let registerSym = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregisterSym = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let startSym = dlsym(handle, "MTDeviceStart"),
              let stopSym = dlsym(handle, "MTDeviceStop") else {
            NSLog("[OldPad] MultitouchSupport symbols missing; 4-finger pinch disabled.")
            return
        }

        let createList = unsafeBitCast(createListSym, to: MTDeviceCreateListFn.self)
        let register = unsafeBitCast(registerSym, to: MTRegisterCallbackFn.self)
        let unregister = unsafeBitCast(unregisterSym, to: MTUnregisterCallbackFn.self)
        let startDevice = unsafeBitCast(startSym, to: MTDeviceStartFn.self)
        let stopDevice = unsafeBitCast(stopSym, to: MTDeviceStopFn.self)

        self.unregisterFn = unregister
        self.stopFn = stopDevice

        guard let cfList = createList()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(cfList)
        guard count > 0 else { return }

        deviceList = cfList
        Self.instanceLock.lock()
        PinchGestureMonitor.activeInstance = self
        Self.instanceLock.unlock()
        resetGestureState()

        var startedDevices: [MTDeviceRef] = []
        for idx in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(cfList, idx) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: rawPtr)
            register(dev, Self.contactCallback)
            _ = startDevice(dev, 0)
            startedDevices.append(dev)
        }

        devices = startedDevices
        isRunning = !devices.isEmpty
    }

    func stop() {
        guard isRunning || !devices.isEmpty else { return }
        isRunning = false

        for dev in devices {
            unregisterFn?(dev, Self.contactCallback)
            _ = stopFn?(dev)
        }
        devices.removeAll()
        deviceList = nil

        Self.instanceLock.lock()
        if PinchGestureMonitor.activeInstance === self {
            PinchGestureMonitor.activeInstance = nil
        }
        Self.instanceLock.unlock()
        resetGestureState()
    }

    private func resetGestureState() {
        stateLock.lock()
        minSpread = nil
        peakSpread = 0
        swipeStartCentroid = nil
        swipeFingerCount = 0
        hasFiredForGesture = false
        stateLock.unlock()
    }

    private func processTouches(_ touches: UnsafeMutablePointer<MTTouch>, count: Int, timestamp: Double) {
        // Fast zero-allocation check: bail out immediately for 1-2 finger touches (normal cursor/scroll)
        var activeCount = 0
        for i in 0..<count {
            let s = touches[i].state
            if s >= 3 && s <= 5 {
                activeCount += 1
            }
        }

        if activeCount < 3 {
            stateLock.lock()
            if swipeStartCentroid != nil || minSpread != nil || hasFiredForGesture {
                minSpread = nil
                peakSpread = 0
                swipeStartCentroid = nil
                swipeFingerCount = 0
                hasFiredForGesture = false
            }
            stateLock.unlock()
            return
        }

        // Active states on Apple trackpads: 3 (starting), 4 (touching/moving), 5 (lingering)
        var sumX: Float = 0
        var sumY: Float = 0
        var positions: [(Float, Float)] = []
        positions.reserveCapacity(activeCount)

        for i in 0..<count {
            let t = touches[i]
            if t.state >= 3 && t.state <= 5 {
                let x = t.normalizedVector.position.x
                let y = t.normalizedVector.position.y
                sumX += x
                sumY += y
                positions.append((x, y))
            }
        }

        stateLock.lock()
        defer { stateLock.unlock() }

        let cx = sumX / Float(activeCount)
        let cy = sumY / Float(activeCount)

        // Track 3- or 4-finger upward swipe (Mission Control)
        if activeCount == 3 || activeCount == 4 {
            if swipeStartCentroid == nil || swipeFingerCount != activeCount {
                swipeStartCentroid = (cx, cy)
                swipeFingerCount = activeCount
            } else if let start = swipeStartCentroid, !hasFiredForGesture {
                let dx = cx - start.x
                let dy = cy - start.y
                let cooldownElapsed = (timestamp - lastTriggerTime) > 0.35
                if cooldownElapsed && dy >= 0.075 && dy > abs(dx) * 1.25 {
                    hasFiredForGesture = true
                    lastTriggerTime = timestamp
                    DispatchQueue.main.async { [weak self] in
                        self?.onMissionControlSwipe?()
                    }
                    return
                }
            }
        } else {
            swipeStartCentroid = nil
            swipeFingerCount = 0
        }

        guard activeCount >= 4 else {
            minSpread = nil
            peakSpread = 0
            return
        }
        var distSum: Float = 0
        for (x, y) in positions {
            let dx = x - cx
            let dy = y - cy
            distSum += sqrt(dx * dx + dy * dy)
        }
        let spread = distSum / Float(activeCount)

        if minSpread == nil {
            minSpread = spread
            peakSpread = spread
            return
        }

        if spread < minSpread! {
            minSpread = spread
        }
        if spread > peakSpread {
            peakSpread = spread
        }

        guard !hasFiredForGesture else { return }
        let cooldownElapsed = (timestamp - lastTriggerTime) > 0.55
        guard cooldownElapsed else { return }

        // Pinch IN (fingers closing together)
        if peakSpread > 0.14 {
            let shrunkBy = peakSpread - spread
            let ratio = spread / peakSpread
            if shrunkBy >= 0.085 && ratio <= 0.72 {
                hasFiredForGesture = true
                lastTriggerTime = timestamp
                DispatchQueue.main.async { [weak self] in
                    self?.onPinchIn?()
                }
                return
            }
        }

        // Spread OUT (fingers expanding apart)
        if let lowest = minSpread, lowest > 0.04 {
            let expandedBy = spread - lowest
            let ratio = spread / lowest
            if expandedBy >= 0.085 && ratio >= 1.38 {
                hasFiredForGesture = true
                lastTriggerTime = timestamp
                DispatchQueue.main.async { [weak self] in
                    self?.onPinchOut?()
                }
            }
        }
    }

    deinit {
        stop()
        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
    }
}
