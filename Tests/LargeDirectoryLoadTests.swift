import CoreFileSystem
import CoreModels
import Darwin
import Foundation
import os
import Testing

@Suite("Нагрузочный тест большого каталога (10 000 файлов)", .serialized)
struct LargeDirectoryLoadTests {
    private static let fileCount = 10_000
    private static let extensions = ["txt", "swift", "jpg", "pdf", "zip", "mp4", "json", "md", "log", "png"]

    private static func durationMilliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000.0 + Double(components.attoseconds) / 1_000_000_000_000_000.0
    }

    private static func createLargeDirectory(at directory: URL, count: Int) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let baseSec = Int(Date().timeIntervalSince1970) - 90_000
        let dirPath = directory.path

        for i in 0..<count {
            let ext = extensions[i % extensions.count]
            let fileName = String(format: "item_%05d_%05d.%@", (i * 7919) % count, i, ext)
            let fullPath = dirPath + "/" + fileName
            let fd = Darwin.open(fullPath, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
            guard fd >= 0 else {
                let err = String(cString: strerror(errno))
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(errno),
                    userInfo: [NSLocalizedDescriptionKey: "Не удалось создать \(fileName): \(err)"]
                )
            }
            defer { Darwin.close(fd) }

            let targetSize = off_t((i * 104_729) % 500_000)
            if targetSize > 0 {
                let truncateRC = Darwin.ftruncate(fd, targetSize)
                guard truncateRC == 0 else {
                    let err = String(cString: strerror(errno))
                    throw NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(errno),
                        userInfo: [NSLocalizedDescriptionKey: "Не удалось задать размер \(fileName): \(err)"]
                    )
                }
            }

            let mtimeSec = baseSec + ((i * 3571) % 86_400)
            var times: [timespec] = [
                timespec(tv_sec: mtimeSec, tv_nsec: 0),
                timespec(tv_sec: mtimeSec, tv_nsec: 0)
            ]
            _ = times.withUnsafeMutableBufferPointer { buffer in
                Darwin.futimens(fd, buffer.baseAddress)
            }
        }
    }

    private static func compareByName(_ lhs: FileItem, _ rhs: FileItem, direction: SortDirection) -> Bool {
        let cmp = lhs.name.localizedStandardCompare(rhs.name)
        if direction == .ascending {
            return cmp != .orderedDescending
        }
        return cmp != .orderedAscending
    }

    private static func compareBySize(_ lhs: FileItem, _ rhs: FileItem, direction: SortDirection) -> Bool {
        let a = lhs.size ?? -1
        let b = rhs.size ?? -1
        if a != b {
            return direction == .ascending ? a < b : a > b
        }
        return lhs.name.localizedStandardCompare(rhs.name) != .orderedDescending
    }

    private static func compareByDate(_ lhs: FileItem, _ rhs: FileItem, direction: SortDirection) -> Bool {
        if lhs.modificationDate != rhs.modificationDate {
            return direction == .ascending
                ? lhs.modificationDate < rhs.modificationDate
                : lhs.modificationDate > rhs.modificationDate
        }
        return lhs.name.localizedStandardCompare(rhs.name) != .orderedDescending
    }

    @Test("Чтение и сортировка 10 000 файлов: точность, порог < 2 с и неблокируемость главного потока")
    func readAndSortTenThousandFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComander-Load10k-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let clock = ContinuousClock()
        let genStart = clock.now
        try Self.createLargeDirectory(at: tempDir, count: Self.fileCount)
        let genMs = Self.durationMilliseconds(clock.now - genStart)

        let finishedLock = OSAllocatedUnfairLock(initialState: false)
        let readTask = Task<(items: [FileItem], duration: Duration), Error> {
            defer { finishedLock.withLock { $0 = true } }
            let localClock = ContinuousClock()
            let start = localClock.now
            let items = try await LocalFileReader().readDirectory(at: tempDir, includeHidden: false)
            return (items, localClock.now - start)
        }

        let mainActorStats = await Task { @MainActor in
            var ticks = 0
            var maxLag: Duration = .zero
            let hbClock = ContinuousClock()
            repeat {
                let tickStart = hbClock.now
                try? await Task.sleep(for: .milliseconds(5))
                let elapsed = hbClock.now - tickStart
                if elapsed > maxLag {
                    maxLag = elapsed
                }
                ticks += 1
            } while !finishedLock.withLock({ $0 })
            return (ticks: ticks, maxLag: maxLag)
        }.value

        let readResult = try await readTask.value
        let rawItems = readResult.items
        let readMs = Self.durationMilliseconds(readResult.duration)
        let maxLagMs = Self.durationMilliseconds(mainActorStats.maxLag)

        #expect(mainActorStats.ticks >= 1)
        #expect(mainActorStats.maxLag < .seconds(1))

        let parentEntries = rawItems.filter(\.isParentEntry)
        let files = rawItems.filter { !$0.isParentEntry }
        #expect(parentEntries.count == 1)
        #expect(files.count == Self.fileCount)
        #expect(Set(files.map(\.fileExtension)).count == Self.extensions.count)
        #expect(Set(files.compactMap(\.size)).count > 1_000)
        #expect(Set(files.map(\.modificationDate)).count > 1_000)

        let nameAscStart = clock.now
        let sortedNameAsc = FileSortDescriptor(column: .name, direction: .ascending).sort(rawItems)
        let sortNameMs = Self.durationMilliseconds(clock.now - nameAscStart)
        let sortedNameDesc = FileSortDescriptor(column: .name, direction: .descending).sort(rawItems)

        let sizeAscStart = clock.now
        let sortedSizeAsc = FileSortDescriptor(column: .size, direction: .ascending).sort(rawItems)
        let sortSizeMs = Self.durationMilliseconds(clock.now - sizeAscStart)
        let sortedSizeDesc = FileSortDescriptor(column: .size, direction: .descending).sort(rawItems)

        let dateAscStart = clock.now
        let sortedDateAsc = FileSortDescriptor(column: .modificationDate, direction: .ascending).sort(rawItems)
        let sortDateMs = Self.durationMilliseconds(clock.now - dateAscStart)
        let sortedDateDesc = FileSortDescriptor(column: .modificationDate, direction: .descending).sort(rawItems)

        for sorted in [sortedNameAsc, sortedNameDesc, sortedSizeAsc, sortedSizeDesc, sortedDateAsc, sortedDateDesc] {
            #expect(sorted.count == Self.fileCount + 1)
            #expect(sorted.first?.isParentEntry == true)
        }

        for idx in 1..<Self.fileCount {
            #expect(Self.compareByName(sortedNameAsc[idx], sortedNameAsc[idx + 1], direction: .ascending))
            #expect(Self.compareByName(sortedNameDesc[idx], sortedNameDesc[idx + 1], direction: .descending))
            #expect(Self.compareBySize(sortedSizeAsc[idx], sortedSizeAsc[idx + 1], direction: .ascending))
            #expect(Self.compareBySize(sortedSizeDesc[idx], sortedSizeDesc[idx + 1], direction: .descending))
            #expect(Self.compareByDate(sortedDateAsc[idx], sortedDateAsc[idx + 1], direction: .ascending))
            #expect(Self.compareByDate(sortedDateDesc[idx], sortedDateDesc[idx + 1], direction: .descending))
        }

        let totalMs = readMs + sortNameMs + sortSizeMs + sortDateMs
        let totalSeconds = totalMs / 1_000.0
        #expect(totalSeconds < 2.0)

        print(
            String(
                format: "[Load10k] генерация: %.1f мс | чтение: %.1f мс | сорт. имя: %.1f мс | размер: %.1f мс | дата: %.1f мс | чтение+сорт.: %.1f мс | MainActor тиков: %d, max lag: %.1f мс",
                genMs, readMs, sortNameMs, sortSizeMs, sortDateMs, totalMs, mainActorStats.ticks, maxLagMs
            )
        )
    }
}
