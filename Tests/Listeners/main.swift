import Foundation
let q = DispatchQueue(label:"probe")
q.sync {
    let monitor = DeviceEventMonitor(queue:q) { _ in }
    do {
        let d = try HAL.current()
        for i in 1...50 {
            try monitor.watchRoute()
            try monitor.watchDevice(d)
            try monitor.watchOverload(d)
            if i == 1 { print("registrations",monitor.count) }
            monitor.close()
            precondition(monitor.count == 0 && monitor.removalFailures == 0)
        }
        print("50 listener cycles OK")
    } catch { monitor.close(); print(error); exit(1) }
}
