@testable import ABChromium
import ABCore
import Synchronization
import Testing

@Suite struct PageSignalRelayTests {
    @Test func sustainedEmissionsDoNotOverflowStack() async {
        let relay = PageSignalRelay()
        let count = Mutex(0)
        relay.connect { _, _ in
            count.withLock { $0 += 1 }
        }
        let tab = TabID.first
        let signal = PageSignal.dialogClosed
        let iterations = 50_000
        await Task.detached {
            for _ in 0..<iterations {
                relay.emit(signal, from: tab)
            }
        }.value
        #expect(count.withLock { $0 } == iterations)
    }

    @Test func reconnectDisconnectAndReentrantDisconnectWork() {
        let relay = PageSignalRelay()
        let log = Mutex<[String]>([])
        relay.connect { _, _ in
            log.withLock { $0.append("first") }
            relay.connect(nil)
        }
        relay.emit(.dialogClosed, from: .first)
        relay.emit(.dialogClosed, from: .first)
        #expect(log.withLock { $0 } == ["first"])

        relay.connect { tab, _ in
            log.withLock { $0.append("second:\(tab.rawValue)") }
        }
        relay.emit(.dialogClosed, from: .first)
        #expect(log.withLock { $0 } == ["first", "second:t1"])
    }
}
