import CoreFileSystem
import CoreModels
@testable import CoreOperations
import Darwin
import Foundation
@testable import MacComanderUI
import Synchronization
import Testing

@Suite("Privileged Delete & Admin Auth Tests", .serialized)
struct PrivilegedDeleteTests {
    @Test("isPermissionDeniedError распознаёт прямые и вложенные ошибки прав и отсеивает прочие")
    func permissionErrorDetection() {
        let cocoaWrite = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let cocoaRead = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        let posixAccess = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let posixPerm = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrapped = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteUnknownError,
            userInfo: [NSUnderlyingErrorKey: posixPerm]
        )
        let osStatus = NSError(domain: NSOSStatusErrorDomain, code: -60005)
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(cocoaWrite))
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(cocoaRead))
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(posixAccess))
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(posixPerm))
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(wrapped))
        #expect(PrivilegedFileDeleter.isPermissionDeniedError(osStatus))

        let notFound = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        let readOnly = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError)
        #expect(!PrivilegedFileDeleter.isPermissionDeniedError(notFound))
        #expect(!PrivilegedFileDeleter.isPermissionDeniedError(readOnly))
    }

    @Test("validatePathsForPrivilegedDeletion блокирует системные корни и пропускает целевые объекты")
    func pathValidationGuard() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let blocked = [
            URL(fileURLWithPath: "/"),
            URL(fileURLWithPath: "/System"),
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Users"),
            home,
            home.appendingPathComponent(".Trash")
        ]
        for url in blocked {
            #expect(throws: VFSError.self) {
                _ = try PrivilegedFileDeleter.validatePathsForPrivilegedDeletion([url])
            }
        }

        let allowedTrashItem = home.appendingPathComponent(".Trash/CapCut_2026-12-14_16-56-10")
        let allowedApp = URL(fileURLWithPath: "/Applications/SomeApp.app")
        let validated = try PrivilegedFileDeleter.validatePathsForPrivilegedDeletion([allowedTrashItem, allowedApp])
        #expect(validated == [allowedTrashItem.standardizedFileURL.path, allowedApp.standardizedFileURL.path])
    }

    @Test("Экранирование и генерация скриптов работают со спецсимволами и без /dev/null")
    func scriptGenerationAndEscaping() {
        let tricky = "/Users/jake/.Trash/О'кей \"тест\" $(whoami).app"
        let quoted = PrivilegedFileDeleter.shellQuote(tricky)
        #expect(quoted == "'/Users/jake/.Trash/О'\\''кей \"тест\" $(whoami).app'")

        let permScript = PrivilegedFileDeleter.buildPermanentDeleteScript(paths: [tricky])
        #expect(permScript.contains("chflags -R nouchg"))
        #expect(permScript.contains("chmod -RN"))
        #expect(!permScript.contains("nouchg --"))
        #expect(!permScript.contains("-RN --"))
        #expect(permScript.contains("rm -rf --"))
        #expect(permScript.contains(quoted))
        #expect(!permScript.contains("/dev/null"))

        let trashScript = PrivilegedFileDeleter.buildMoveToTrashScript(paths: [tricky], trashDirectoryPath: "/Users/jake/.Trash")
        #expect(trashScript.contains("trash_dir='/Users/jake/.Trash'"))
        #expect(trashScript.contains("mkdir -p -- \"$trash_dir\""))
        #expect(trashScript.contains("mv -- \"$p\" \"$dest\""))
        #expect(!trashScript.contains("/dev/null"))

        let appleScript = PrivilegedFileDeleter.buildAppleScript(shellCommand: permScript, prompt: "Удалить \"папку\"?")
        #expect(appleScript.contains("with administrator privileges"))
        #expect(appleScript.contains("with prompt \"Удалить \\\"папку\\\"?\""))
    }

    @Test("isUserCanceledError распознаёт отмену Touch ID / пароля (-128)")
    func userCanceledDetection() {
        #expect(PrivilegedFileDeleter.isUserCanceledError(stderr: "execution error: User canceled. (-128)", exitCode: 1))
        #expect(PrivilegedFileDeleter.isUserCanceledError(stderr: "Ошибка: отменено пользователем.", exitCode: 1))
        #expect(!PrivilegedFileDeleter.isUserCanceledError(stderr: "permission denied", exitCode: 1))
        #expect(!PrivilegedFileDeleter.isUserCanceledError(stderr: "User canceled. (-128)", exitCode: 0))
    }

    @Test("FileOperationsWorker.deleteItems вызывает privilegedDeleter при ошибке прав и пробрасывает отмену")
    func workerFallsBackToPrivilegedDeleter() throws {
        guard geteuid() != 0 else { return }
        let fm = FileManager.default
        let lockedDir = fm.temporaryDirectory.appendingPathComponent("MC-PrivLock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        let protectedFile = lockedDir.appendingPathComponent("secret.bin")
        try Data("protected".utf8).write(to: protectedFile)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedDir.path)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path)
            try? fm.removeItem(at: lockedDir)
        }

        let captured = Mutex<([URL], Bool)>(([], true))
        let worker = FileOperationsWorker(privilegedDeleter: { urls, moveToTrash in
            captured.withLock { $0 = (urls, moveToTrash) }
        })
        try worker.deleteItems([protectedFile], moveToTrash: false)
        let recorded = captured.withLock { $0 }
        #expect(recorded.0 == [protectedFile.standardizedFileURL])
        #expect(recorded.1 == false)

        let cancellingWorker = FileOperationsWorker(privilegedDeleter: { _, _ in
            throw CancellationError()
        })
        #expect(throws: CancellationError.self) {
            try cancellingWorker.deleteItems([protectedFile], moveToTrash: false)
        }
    }

    @Test("DiskAnalyzerViewModel: отмена Touch ID (CancellationError) не показывает ошибку")
    @MainActor
    func analyzerCancellationIsSilent() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-PrivCancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("protected_dir", isDirectory: true)
        let node = FolderSizeNode(
            url: target,
            name: "protected_dir",
            isDirectory: true,
            sizeBytes: 1024,
            itemCount: 1,
            modificationDate: Date()
        )
        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        vm.deleteHandler = { _, _ in throw CancellationError() }
        vm.trashNode(node)

        for _ in 0..<40 {
            if vm.deletingNodeIDs.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(vm.deletingNodeIDs.isEmpty)
        #expect(vm.errorMessage == nil)
    }

    @Test("Реальный прогон osascript + /bin/sh: синтаксис, удаление папок/симлинков и перенос с коллизией")
    func realOsascriptAndShellExecution() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MC-Osascript-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let trickyDir = root.appendingPathComponent("Папка 'тест' $(echo nope)", isDirectory: true)
        try fm.createDirectory(at: trickyDir, withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: trickyDir.appendingPathComponent("file.txt"))

        let targetFile = root.appendingPathComponent("keep_target.txt")
        try Data("keep".utf8).write(to: targetFile)
        let symlink = root.appendingPathComponent("link_to_target")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: targetFile)

        let permScript = PrivilegedFileDeleter.buildPermanentDeleteScript(paths: [trickyDir.path, symlink.path])
        let permLiteral = PrivilegedFileDeleter.appleScriptLiteral(permScript)
        #expect(try Self.runProcess("/bin/sh", args: ["-n"], stdin: permScript).status == 0)

        let roundTripped = try Self.runProcess("/usr/bin/osascript", args: ["-"], stdin: "return \(permLiteral)")
        #expect(roundTripped.status == 0)
        #expect(roundTripped.stdout.contains("\n"))

        let permExec = try Self.runProcess("/usr/bin/osascript", args: ["-"], stdin: "do shell script \(permLiteral)")
        #expect(permExec.status == 0, "stderr: \(permExec.stderr)")
        #expect(permExec.stderr.isEmpty, "unexpected stderr: \(permExec.stderr)")
        #expect(!fm.fileExists(atPath: trickyDir.path))
        #expect(!fm.fileExists(atPath: symlink.path))
        #expect(fm.fileExists(atPath: targetFile.path))

        let trashDir = root.appendingPathComponent("MockTrash", isDirectory: true)
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: trashDir.appendingPathComponent("report.txt"))
        let sourceReport = root.appendingPathComponent("report.txt")
        try Data("moved".utf8).write(to: sourceReport)

        let trashScript = PrivilegedFileDeleter.buildMoveToTrashScript(paths: [sourceReport.path], trashDirectoryPath: trashDir.path)
        let trashLiteral = PrivilegedFileDeleter.appleScriptLiteral(trashScript)
        #expect(try Self.runProcess("/bin/sh", args: ["-n"], stdin: trashScript).status == 0)

        let trashExec = try Self.runProcess("/usr/bin/osascript", args: ["-"], stdin: "do shell script \(trashLiteral)")
        #expect(trashExec.status == 0, "stderr: \(trashExec.stderr)")
        #expect(trashExec.stderr.isEmpty, "unexpected stderr: \(trashExec.stderr)")
        #expect(!fm.fileExists(atPath: sourceReport.path))
        #expect(fm.fileExists(atPath: trashDir.appendingPathComponent("report.txt").path))
        #expect(fm.fileExists(atPath: trashDir.appendingPathComponent("report 2.txt").path))
    }

    @Test("requiresDirectSudoForFDA выбирает прямое sudo для TCC-папок и отмена пароля бросает CancellationError")
    func directSudoRoutingAndCancel() {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        #expect(PrivilegedFileDeleter.requiresDirectSudoForFDA(paths: [home + "/.Trash/CapCut_2026-12-14_16-56-10"]))
        #expect(PrivilegedFileDeleter.requiresDirectSudoForFDA(paths: [home + "/Desktop/locked"]))
        #expect(!PrivilegedFileDeleter.requiresDirectSudoForFDA(paths: ["/Applications/SomeApp.app"]))
        #expect(!PrivilegedFileDeleter.requiresDirectSudoForFDA(paths: ["/tmp/some_file"]))

        #expect(throws: CancellationError.self) {
            try PrivilegedFileDeleter.runWithDirectSudo(shellCommand: "true", prompt: "test", passwordProvider: { _ in nil })
        }
    }

    private static func runProcess(_ executable: String, args: [String], stdin: String) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        if let data = stdin.data(using: .utf8) {
            inPipe.fileHandleForWriting.write(data)
        }
        try? inPipe.fileHandleForWriting.close()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
