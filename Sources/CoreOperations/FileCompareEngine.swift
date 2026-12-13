import Foundation

/// Статус пары строк в результате сравнения файлов.
public enum DiffLineStatus: String, Codable, Sendable {
    case equal, modified, insertedRight, deletedLeft
}

/// Одна строка сопоставления в side-by-side просмотре различий.
public struct DiffLinePair: Identifiable, Hashable, Sendable {
    public let id: Int
    public let leftLineNumber: Int?
    public let rightLineNumber: Int?
    public let leftText: String
    public let rightText: String
    public let status: DiffLineStatus
    public let leftChangedRange: Range<Int>?
    public let rightChangedRange: Range<Int>?

    public init(
        id: Int,
        leftLineNumber: Int?,
        rightLineNumber: Int?,
        leftText: String,
        rightText: String,
        status: DiffLineStatus,
        leftChangedRange: Range<Int>? = nil,
        rightChangedRange: Range<Int>? = nil
    ) {
        self.id = id
        self.leftLineNumber = leftLineNumber
        self.rightLineNumber = rightLineNumber
        self.leftText = leftText
        self.rightText = rightText
        self.status = status
        self.leftChangedRange = leftChangedRange
        self.rightChangedRange = rightChangedRange
    }
}

/// Итог построчного сравнения двух файлов.
public struct FileCompareResult: Sendable {
    public let rows: [DiffLinePair]
    public let diffIndices: [Int]
    public var totalDifferences: Int { diffIndices.count }

    public init(rows: [DiffLinePair], diffIndices: [Int]) {
        self.rows = rows
        self.diffIndices = diffIndices
    }
}

/// Движок сравнения текстовых файлов без `O(N*M)` матрицы памяти (префикс/суффикс + Myers с лимитом).
public struct FileCompareEngine: Sendable {
    private static let maxEditDistance = 512

    public init() {}

    /// Асинхронно сравнивает два текстовых файла на диске.
    public func compare(leftURL: URL, rightURL: URL) async throws -> FileCompareResult {
        try Task.checkCancellation()
        let left = leftURL.standardizedFileURL
        let right = rightURL.standardizedFileURL
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let leftText = String(decoding: try Data(contentsOf: left), as: UTF8.self)
            try Task.checkCancellation()
            let rightText = String(decoding: try Data(contentsOf: right), as: UTF8.self)
            return try Self.compareSync(leftText: leftText, rightText: rightText)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Синхронное сравнение двух строк текста.
    public func compare(leftText: String, rightText: String) throws -> FileCompareResult {
        try Self.compareSync(leftText: leftText, rightText: rightText)
    }

    private typealias Op = (status: DiffLineStatus, left: String?, right: String?, lNum: Int?, rNum: Int?)

    private static func compareSync(leftText: String, rightText: String) throws -> FileCompareResult {
        let leftLines = splitLines(leftText)
        let rightLines = splitLines(rightText)

        var prefix = 0
        let minCount = min(leftLines.count, rightLines.count)
        while prefix < minCount && leftLines[prefix] == rightLines[prefix] { prefix += 1 }

        var suffix = 0
        while suffix < (minCount - prefix)
            && leftLines[leftLines.count - 1 - suffix] == rightLines[rightLines.count - 1 - suffix] {
            suffix += 1
        }

        var ops: [Op] = []
        ops.reserveCapacity(max(leftLines.count, rightLines.count))
        for i in 0..<prefix {
            ops.append((.equal, leftLines[i], rightLines[i], i + 1, i + 1))
        }

        let midLeft = Array(leftLines[prefix..<(leftLines.count - suffix)])
        let midRight = Array(rightLines[prefix..<(rightLines.count - suffix)])
        try Task.checkCancellation()
        if !midLeft.isEmpty || !midRight.isEmpty {
            ops.append(contentsOf: diffMiddle(left: midLeft, right: midRight, leftBaseLine: prefix + 1, rightBaseLine: prefix + 1))
        }

        let rightTailStart = rightLines.count - suffix
        let leftTailStart = leftLines.count - suffix
        for i in 0..<suffix {
            ops.append((.equal, leftLines[leftTailStart + i], rightLines[rightTailStart + i], leftTailStart + i + 1, rightTailStart + i + 1))
        }

        var rows: [DiffLinePair] = []
        var diffIndices: [Int] = []
        rows.reserveCapacity(ops.count)
        for (idx, op) in ops.enumerated() {
            let lText = op.left ?? "", rText = op.right ?? ""
            let ranges = op.status == .modified ? inlineChangedRanges(lText, rText) : (nil, nil)
            rows.append(DiffLinePair(
                id: idx, leftLineNumber: op.lNum, rightLineNumber: op.rNum,
                leftText: lText, rightText: rText, status: op.status,
                leftChangedRange: ranges.0, rightChangedRange: ranges.1
            ))
            if op.status != .equal { diffIndices.append(idx) }
        }
        return FileCompareResult(rows: rows, diffIndices: diffIndices)
    }

    private static func diffMiddle(left: [String], right: [String], leftBaseLine: Int, rightBaseLine: Int) -> [Op] {
        if let edits = myersEdits(left: left, right: right, maxD: maxEditDistance) {
            return collapseReplacements(edits, leftBaseLine: leftBaseLine, rightBaseLine: rightBaseLine)
        }
        var result: [Op] = []
        let shared = min(left.count, right.count)
        for i in 0..<shared {
            let status: DiffLineStatus = left[i] == right[i] ? .equal : .modified
            result.append((status, left[i], right[i], leftBaseLine + i, rightBaseLine + i))
        }
        for i in shared..<left.count { result.append((.deletedLeft, left[i], nil, leftBaseLine + i, nil)) }
        for i in shared..<right.count { result.append((.insertedRight, nil, right[i], nil, rightBaseLine + i)) }
        return result
    }

    private enum RawEdit { case equal(String, Int, Int), delete(String, Int), insert(String, Int) }

    private static func myersEdits(left: [String], right: [String], maxD: Int) -> [RawEdit]? {
        let n = left.count, m = right.count
        let limit = min(n + m, maxD), offset = limit
        var v = [Int](repeating: 0, count: 2 * limit + 1)
        var trace: [[Int]] = []

        var foundD: Int?
        outer: for d in 0...limit {
            trace.append(v)
            for k in stride(from: -d, through: d, by: 2) {
                let idx = k + offset
                var x = (k == -d || (k != d && v[idx - 1] < v[idx + 1])) ? v[idx + 1] : v[idx - 1] + 1
                var y = x - k
                while x < n && y < m && left[x] == right[y] { x += 1; y += 1 }
                v[idx] = x
                if x >= n && y >= m { foundD = d; break outer }
            }
        }
        guard let finalD = foundD else { return nil }

        var x = n, y = m
        var edits: [RawEdit] = []
        for d in stride(from: finalD, through: 0, by: -1) {
            let prevV = trace[d], k = x - y, idx = k + offset
            let prevK = d == 0 ? 0 : ((k == -d || (k != d && prevV[idx - 1] < prevV[idx + 1])) ? k + 1 : k - 1)
            let prevX = d == 0 ? 0 : prevV[prevK + offset]
            let prevY = prevX - prevK
            while x > prevX && y > prevY {
                edits.append(.equal(left[x - 1], x - 1, y - 1)); x -= 1; y -= 1
            }
            if d > 0 {
                if x == prevX { edits.append(.insert(right[y - 1], y - 1)); y -= 1 }
                else { edits.append(.delete(left[x - 1], x - 1)); x -= 1 }
            }
        }
        return edits.reversed()
    }

    private static func collapseReplacements(_ edits: [RawEdit], leftBaseLine: Int, rightBaseLine: Int) -> [Op] {
        var result: [Op] = []
        var i = 0
        while i < edits.count {
            if case .equal(let text, let lx, let rx) = edits[i] {
                result.append((.equal, text, text, leftBaseLine + lx, rightBaseLine + rx))
                i += 1
                continue
            }
            var deletes: [(String, Int)] = []
            var inserts: [(String, Int)] = []
            while i < edits.count {
                switch edits[i] {
                case .delete(let t, let lx): deletes.append((t, lx)); i += 1
                case .insert(let t, let rx): inserts.append((t, rx)); i += 1
                case .equal: break
                }
                if i < edits.count, case .equal = edits[i] { break }
            }
            let paired = min(deletes.count, inserts.count)
            for p in 0..<paired {
                result.append((.modified, deletes[p].0, inserts[p].0, leftBaseLine + deletes[p].1, rightBaseLine + inserts[p].1))
            }
            for d in paired..<deletes.count {
                result.append((.deletedLeft, deletes[d].0, nil, leftBaseLine + deletes[d].1, nil))
            }
            for ins in paired..<inserts.count {
                result.append((.insertedRight, nil, inserts[ins].0, nil, rightBaseLine + inserts[ins].1))
            }
        }
        return result
    }

    private static func inlineChangedRanges(_ lhs: String, _ rhs: String) -> (Range<Int>?, Range<Int>?) {
        let lChars = Array(lhs), rChars = Array(rhs)
        var p = 0
        while p < lChars.count && p < rChars.count && lChars[p] == rChars[p] { p += 1 }
        var s = 0
        while s < (lChars.count - p) && s < (rChars.count - p)
            && lChars[lChars.count - 1 - s] == rChars[rChars.count - 1 - s] { s += 1 }
        let lEnd = lChars.count - s, rEnd = rChars.count - s
        return (p < lEnd ? p..<lEnd : nil, p < rEnd ? p..<rEnd : nil)
    }

    private static func splitLines(_ text: String) -> [String] {
        text.isEmpty ? [] : text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
}
