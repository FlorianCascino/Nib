import Testing
@testable import Nib

@MainActor
@Suite struct EventBusTests {
    @Test func deliversToSubscribersInOrder() {
        let bus = EventBus()
        var received: [String] = []
        let a = bus.subscribe { received.append("a:\($0)") }
        let b = bus.subscribe { received.append("b:\($0)") }

        bus.post(.pasted)

        #expect(received == ["a:pasted", "b:pasted"])
        a.cancel()
        b.cancel()
    }

    @Test func cancelStopsDelivery() {
        let bus = EventBus()
        var count = 0
        let subscription = bus.subscribe { _ in count += 1 }
        bus.post(.pasted)
        subscription.cancel()
        bus.post(.pasted)

        #expect(count == 1)
        #expect(bus.subscriberCount == 0)
    }

    @Test func handlerMayUnsubscribeAnotherDuringDelivery() {
        let bus = EventBus()
        var second: EventSubscription?
        var log: [String] = []
        let first = bus.subscribe { _ in
            log.append("first")
            second?.cancel()
        }
        second = bus.subscribe { _ in log.append("second") }

        bus.post(.userIdle)

        #expect(log == ["first"])
        first.cancel()
    }

    @Test func carriesPayloads() {
        let bus = EventBus()
        var last: AppEvent?
        let subscription = bus.subscribe { last = $0 }
        bus.post(.copied(sourceApp: "com.microsoft.Word"))
        #expect(last == .copied(sourceApp: "com.microsoft.Word"))
        bus.post(.timerFinished(kind: .focus))
        #expect(last == .timerFinished(kind: .focus))
        subscription.cancel()
    }

    @Test func streamReceivesEvents() async {
        let bus = EventBus()
        let stream = bus.stream()
        bus.post(.pasted)
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == .pasted)
    }
}
