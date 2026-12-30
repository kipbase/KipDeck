import Foundation

/// Wraparound-safe 16-bit sequence reorder queue, ported from Chiaki's reorderqueue.c.
final class PSReorderQueue<Element> {
    enum DropStrategy {
        case begin
        case end
    }

    private struct Entry {
        var value: Element?
        var isSet = false
    }

    private let sizeExponent: Int
    private var slots: [Entry]
    private(set) var begin: UInt16
    private(set) var count = 0
    var dropStrategy: DropStrategy = .end

    init(sizeExponent: Int, begin: UInt16) {
        self.sizeExponent = sizeExponent
        self.begin = begin
        self.slots = Array(repeating: Entry(), count: 1 << sizeExponent)
    }

    private var mask: Int { (1 << sizeExponent) - 1 }
    private var capacity: Int { 1 << sizeExponent }

    static func isNewer(_ a: UInt16, than b: UInt16) -> Bool {
        Int16(bitPattern: a &- b) > 0
    }

    static func isOlder(_ a: UInt16, than b: UInt16) -> Bool {
        Int16(bitPattern: a &- b) < 0
    }

    private func ge(_ a: UInt16, _ b: UInt16) -> Bool {
        a == b || Self.isNewer(a, than: b)
    }

    private func lt(_ a: UInt16, _ b: UInt16) -> Bool {
        Self.isOlder(a, than: b)
    }

    func push(_ seqNum: UInt16, _ value: Element, onDrop: (UInt16, Element) -> Void) {
        let end = begin &+ UInt16(truncatingIfNeeded: count)
        if ge(seqNum, begin) && lt(seqNum, end) {
            let index = Int(seqNum) & mask
            if slots[index].isSet {
                onDrop(seqNum, value)
                return
            }
            slots[index] = Entry(value: value, isSet: true)
            return
        }
        if lt(seqNum, begin) {
            onDrop(seqNum, value)
            return
        }

        // seqNum >= end
        if !ge(seqNum, end) {
            if count == 0 && dropStrategy == .begin {
                begin = seqNum
            } else {
                onDrop(seqNum, value)
                return
            }
        }

        var freeElements = capacity - count
        var totalEnd = end &+ UInt16(truncatingIfNeeded: freeElements)
        let newEnd = seqNum &+ 1
        if lt(totalEnd, newEnd) {
            if dropStrategy == .end {
                onDrop(seqNum, value)
                return
            }
            while count > 0 && lt(totalEnd, newEnd) {
                let index = Int(begin) & mask
                if slots[index].isSet, let dropped = slots[index].value {
                    onDrop(begin, dropped)
                }
                slots[index] = Entry()
                begin &+= 1
                count -= 1
                freeElements = capacity - count
                let currentEnd = begin &+ UInt16(truncatingIfNeeded: count)
                totalEnd = currentEnd &+ UInt16(truncatingIfNeeded: freeElements)
            }
            if count == 0 {
                begin = seqNum
            }
        }

        var cursor = begin &+ UInt16(truncatingIfNeeded: count)
        while lt(cursor, newEnd) {
            slots[Int(cursor) & mask] = Entry()
            count += 1
            cursor = begin &+ UInt16(truncatingIfNeeded: count)
        }
        slots[Int(seqNum) & mask] = Entry(value: value, isSet: true)
    }

    func pull() -> (seqNum: UInt16, value: Element)? {
        guard count > 0 else { return nil }
        let index = Int(begin) & mask
        guard slots[index].isSet, let value = slots[index].value else { return nil }
        slots[index] = Entry()
        let seq = begin
        begin &+= 1
        count -= 1
        return (seq, value)
    }

    func peek(index: Int) -> (seqNum: UInt16, value: Element)? {
        guard index >= 0, index < count else { return nil }
        let seq = begin &+ UInt16(truncatingIfNeeded: index)
        let entry = slots[Int(seq) & mask]
        guard entry.isSet, let value = entry.value else { return nil }
        return (seq, value)
    }

    /// Skips `amount` leading sequence slots, dropping any buffered entries skipped over.
    func skip(_ amount: Int, onDrop: (UInt16, Element) -> Void) {
        guard amount > 0 else { return }
        let limit = min(amount, count)
        for _ in 0..<limit {
            let index = Int(begin) & mask
            if slots[index].isSet, let value = slots[index].value {
                onDrop(begin, value)
            }
            slots[index] = Entry()
            begin &+= 1
            count -= 1
        }
    }
}
