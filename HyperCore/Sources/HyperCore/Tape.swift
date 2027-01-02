import Foundation

/// A trade of the exchange's public stream.
public struct PublicTrade: Identifiable, Hashable {
    public let px: Double
    public let sz: Double
    public let isBuy: Bool
    public let time: Date
    public let tid: Int64
    /// Transaction of the taker's order; all zeros for the parts of a TWAP.
    public var hash: String
    /// Buyer and seller addresses (the stream's `users`).
    public var buyer: String?
    public var seller: String?
    public var id: Int64 { tid }

    public init(px: Double, sz: Double, isBuy: Bool, time: Date, tid: Int64, hash: String = "", buyer: String? = nil, seller: String? = nil) {
        self.px = px
        self.sz = sz
        self.isBuy = isBuy
        self.time = time
        self.tid = tid
        self.hash = hash
        self.buyer = buyer
        self.seller = seller
    }

    /// The side that crossed the spread: the buyer on a buy (side B), the seller on a sell.
    public var taker: String? { isBuy ? buyer : seller }
    public var maker: String? { isBuy ? seller : buyer }
}

/// The trades feed by orders. An order that meets many resting ones comes from the exchange as that many
/// trades, often a hundred: here it is one row with the whole size. Also tells what is large in this market.
public struct Tape {
    public struct Order: Identifiable, Equatable {
        /// The id of its first trade: the row stays the same while the order grows.
        public let id: Int64
        public let isBuy: Bool
        public let time: Date
        public let taker: String?
        /// Nil when there were several.
        public private(set) var maker: String?
        /// The furthest price it reached.
        public private(set) var px: Double
        public private(set) var sz: Double
        public private(set) var usd: Double
        /// Trades it came in.
        public private(set) var parts = 1
        private let hash: String

        init(_ t: PublicTrade) {
            id = t.tid
            isBuy = t.isBuy
            time = t.time
            taker = t.taker
            maker = t.maker
            px = t.px
            sz = t.sz
            usd = t.px * t.sz
            hash = t.hash
        }

        public var averagePx: Double { sz > 0 ? usd / sz : px }

        func includes(_ t: PublicTrade) -> Bool {
            time == t.time && isBuy == t.isBuy && hash == t.hash && taker == t.taker
        }

        mutating func add(_ t: PublicTrade) {
            px = isBuy ? max(px, t.px) : min(px, t.px)
            sz += t.sz
            usd += t.px * t.sz
            parts += 1
            if maker != t.maker { maker = nil }
        }
    }

    public enum Level { case small, large, huge }

    /// Sizes in USD from which an order is large and huge.
    public struct Steps: Equatable, Sendable {
        public let large: Double
        public let huge: Double

        /// In no market less than this; also until there are enough orders to compare.
        public static let least = Steps(large: 5_000, huge: 20_000)
    }

    private static let keep = 500
    private static let keepFiltered = 300
    private static let enough = 20

    /// Newest first.
    private var orders: [Order] = []
    /// Orders passing the filter, kept apart: on a busy market the latest orders roll over in seconds,
    /// and large ones would vanish from a filtered list almost at once.
    private var filtered: [Order] = []
    private var normal: Steps?
    /// Orders seen in all, and at the last count of the steps.
    private var seen = 0
    private var counted = 0

    /// Smallest order to show, in USD; 0 shows all.
    public var minUsd: Double {
        didSet { if oldValue != minUsd { filtered = minUsd > 0 ? Array(orders.filter { $0.usd >= minUsd }.prefix(Self.keepFiltered)) : [] } }
    }

    public init(minUsd: Double = 0) { self.minUsd = minUsd }

    /// Nothing has come yet, whatever the filter.
    public var isEmpty: Bool { orders.isEmpty }
    /// What the list shows, newest first.
    public var visible: [Order] { minUsd > 0 ? filtered : orders }

    /// With a filter on, the steps rise above it: otherwise every row left would be a huge one.
    public var steps: Steps {
        let steps = normal ?? Steps.least
        return Steps(large: max(steps.large, minUsd * 2), huge: max(steps.huge, minUsd * 5))
    }

    public static func level(_ usd: Double, _ steps: Steps) -> Level {
        usd >= steps.huge ? .huge : usd >= steps.large ? .large : .small
    }

    /// Adds trades not seen before, oldest first.
    public mutating func add(_ trades: [PublicTrade]) {
        for t in trades { add(t) }
        if orders.count > Self.keep { orders.removeLast(orders.count - Self.keep) }
        if filtered.count > Self.keepFiltered { filtered.removeLast(filtered.count - Self.keepFiltered) }
        if seen >= Self.enough, normal == nil || seen - counted >= min(25, counted / 4) { countSteps() }
    }

    private mutating func add(_ t: PublicTrade) {
        var i = 0
        while i < orders.count, orders[i].time > t.time { i += 1 }
        var same = i
        while same < orders.count, orders[same].time == t.time {
            if orders[same].includes(t) {
                orders[same].add(t)
                filter(orders[same])
                return
            }
            same += 1
        }
        let order = Order(t)
        orders.insert(order, at: i)
        seen += 1
        filter(order)
    }

    /// Puts a new or a grown order into the filtered list.
    private mutating func filter(_ order: Order) {
        guard minUsd > 0, order.usd >= minUsd else { return }
        var i = 0
        while i < filtered.count, filtered[i].time > order.time { i += 1 }
        var same = i
        while same < filtered.count, filtered[same].time == order.time {
            if filtered[same].id == order.id {
                filtered[same] = order
                return
            }
            same += 1
        }
        filtered.insert(order, at: i)
    }

    /// About one order in five is large and one in twenty huge, if they do stand out from the usual one
    /// and are not below the least.
    private mutating func countSteps() {
        counted = seen
        let sizes = orders.map(\.usd).sorted()
        func size(_ share: Double) -> Double { sizes[Int(share * Double(sizes.count - 1))] }
        let large = Self.round(max(size(0.8), size(0.5) * 3, Steps.least.large), before: normal?.large)
        let huge = Self.round(max(size(0.95), large * 4, Steps.least.huge), before: normal?.huge)
        normal = Steps(large: large, huge: huge)
    }

    /// To 1, 2 or 5 and zeros; the value before stays while it is close, so that rows don't blink.
    static func round(_ value: Double, before: Double?) -> Double {
        if let before, value < before * 1.7, value > before / 1.7 { return before }
        let unit = pow(10, floor(log10(value)))
        let steps = [unit, unit * 2, unit * 5, unit * 10]
        return steps.min { abs(log($0 / value)) < abs(log($1 / value)) } ?? value
    }
}
