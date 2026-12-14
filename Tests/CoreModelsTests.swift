import Foundation
import Testing
@testable import CoreModels

@Suite("CoreModels Tests")
struct CoreModelsTests {
    private let baseURL = URL(fileURLWithPath: "/tmp/test")

    @Test("Пресеты InterfaceScale имеют точные метрики и русские названия")
    func interfaceScaleMetrics() {
        #expect(InterfaceScale.allCases == [.compact, .standard, .large, .extraLarge])

        #expect(InterfaceScale.compact.displayName == "Компактный")
        #expect(InterfaceScale.compact.rowHeight == 18)
        #expect(InterfaceScale.compact.fontSize == 11)
        #expect(InterfaceScale.compact.iconSize == 14)
        #expect(InterfaceScale.compact.tabHeight == 24)
        #expect(InterfaceScale.compact.padding == 6)

        #expect(InterfaceScale.standard.displayName == "Стандартный")
        #expect(InterfaceScale.standard.rowHeight == 22)
        #expect(InterfaceScale.standard.fontSize == 13)
        #expect(InterfaceScale.standard.iconSize == 16)
        #expect(InterfaceScale.standard.tabHeight == 28)
        #expect(InterfaceScale.standard.padding == 8)

        #expect(InterfaceScale.large.displayName == "Крупный")
        #expect(InterfaceScale.large.rowHeight == 28)
        #expect(InterfaceScale.large.fontSize == 15)
        #expect(InterfaceScale.large.iconSize == 20)
        #expect(InterfaceScale.large.tabHeight == 34)
        #expect(InterfaceScale.large.padding == 10)

        #expect(InterfaceScale.extraLarge.displayName == "Очень крупный")
        #expect(InterfaceScale.extraLarge.rowHeight == 34)
        #expect(InterfaceScale.extraLarge.fontSize == 17)
        #expect(InterfaceScale.extraLarge.iconSize == 24)
        #expect(InterfaceScale.extraLarge.tabHeight == 40)
        #expect(InterfaceScale.extraLarge.padding == 14)

        #expect(InterfaceScale.compact.shortSymbol == "S")
        #expect(InterfaceScale.standard.shortSymbol == "M")
        #expect(InterfaceScale.large.shortSymbol == "L")
        #expect(InterfaceScale.extraLarge.shortSymbol == "XL")

        #expect(InterfaceScale.compact.compactLabel == "Компакт")
        #expect(InterfaceScale.standard.compactLabel == "Стандарт")
        #expect(InterfaceScale.large.compactLabel == "Крупный")
        #expect(InterfaceScale.extraLarge.compactLabel == "Экстра")
    }

    @Test("Переходы масштаба zoomIn, zoomOut и reset")
    func interfaceScaleNavigation() {
        #expect(InterfaceScale.compact.zoomOut() == .compact)
        #expect(InterfaceScale.compact.zoomIn() == .standard)
        #expect(InterfaceScale.standard.zoomIn() == .large)
        #expect(InterfaceScale.large.zoomIn() == .extraLarge)
        #expect(InterfaceScale.extraLarge.zoomIn() == .extraLarge)
        #expect(InterfaceScale.extraLarge.zoomOut() == .large)
        #expect(InterfaceScale.large.zoomOut() == .standard)
        #expect(InterfaceScale.standard.zoomOut() == .compact)
        #expect(InterfaceScale.reset() == .standard)
    }

    @Test("Форматирование прав POSIX и флага isExecutable")
    func filePermissionsFormatting() {
        let dir = FilePermissions(mode: 0o040755)
        #expect(dir.symbolicString == "drwxr-xr-x")
        #expect(dir.isExecutable)

        let regular = FilePermissions(mode: 0o100644)
        #expect(regular.symbolicString == "-rw-r--r--")
        #expect(!regular.isExecutable)

        let symlink = FilePermissions(mode: 0o120777)
        #expect(symlink.symbolicString == "lrwxrwxrwx")
        #expect(symlink.isExecutable)

        let script = FilePermissions(mode: 0o100750)
        #expect(script.symbolicString == "-rwxr-x---")
        #expect(script.isExecutable)
    }

    @Test("Форматирование formattedSize и разбор расширений FileItem")
    func fileItemFormatting() {
        let parent = FileItem.parentEntry(at: .local(baseURL))
        #expect(parent.formattedSize == "")
        #expect(parent.isParentEntry)

        let folder = FileItem(
            name: "Documents",
            isDirectory: true,
            size: nil,
            location: .local(baseURL.appendingPathComponent("Documents"))
        )
        #expect(folder.formattedSize == "<DIR>")
        #expect(folder.fileExtension == "")

        let sizedFolder = FileItem(
            name: "Caches",
            isDirectory: true,
            size: 2048,
            location: .local(baseURL.appendingPathComponent("Caches"))
        )
        #expect(sizedFolder.formattedSize != "<DIR>")
        #expect(!sizedFolder.formattedSize.isEmpty)

        let file = FileItem(
            name: "archive.tar.gz",
            isDirectory: false,
            size: 1024,
            location: .local(baseURL.appendingPathComponent("archive.tar.gz"))
        )
        #expect(file.stem == "archive.tar")
        #expect(file.fileExtension == "gz")
        #expect(!file.formattedSize.isEmpty)

        let dotfile = FileItem(
            name: ".DS_Store",
            isDirectory: false,
            size: 6148,
            location: .local(baseURL.appendingPathComponent(".DS_Store"))
        )
        #expect(dotfile.isHidden)
        #expect(dotfile.stem == ".DS_Store")
        #expect(dotfile.fileExtension == "")
    }

    @Test("Сортировка сохраняет .. первой строкой и папки выше файлов")
    func sortingInvariants() throws {
        let parent = FileItem.parentEntry(at: .local(baseURL))
        let folderB = FileItem(
            name: "Beta",
            isDirectory: true,
            size: 100,
            modificationDate: Date(timeIntervalSince1970: 200),
            location: .local(baseURL.appendingPathComponent("Beta"))
        )
        let folderA = FileItem(
            name: "alpha",
            isDirectory: true,
            size: 500,
            modificationDate: Date(timeIntervalSince1970: 100),
            location: .local(baseURL.appendingPathComponent("alpha"))
        )
        let fileLarge = FileItem(
            name: "video.mp4",
            isDirectory: false,
            size: 9000,
            modificationDate: Date(timeIntervalSince1970: 300),
            location: .local(baseURL.appendingPathComponent("video.mp4"))
        )
        let fileSmall = FileItem(
            name: "notes.txt",
            isDirectory: false,
            size: 50,
            modificationDate: Date(timeIntervalSince1970: 50),
            location: .local(baseURL.appendingPathComponent("notes.txt"))
        )

        let items = [fileLarge, folderB, parent, fileSmall, folderA]

        let byNameDesc = FileSortDescriptor(column: .name, direction: .descending).sort(items)
        #expect(byNameDesc.map(\.name) == ["..", "Beta", "alpha", "video.mp4", "notes.txt"])

        let bySizeAsc = FileSortDescriptor(column: .size, direction: .ascending).sort(items)
        #expect(bySizeAsc.map(\.name) == ["..", "Beta", "alpha", "notes.txt", "video.mp4"])

        let byExtAsc = FileSortDescriptor(column: .extension, direction: .ascending).sort(items)
        let first = try #require(byExtAsc.first)
        #expect(first.isParentEntry)
        #expect(byExtAsc.map(\.name) == ["..", "alpha", "Beta", "video.mp4", "notes.txt"])
    }

    @Test("Цветовая дифференциация всех категорий и адаптивные цвета Light/Dark")
    func colorEngineCategories() {
        let engine = FileColorEngine()

        let cases: [(FileItem, FileColorCategory)] = [
            (.parentEntry(at: .local(baseURL)), .parentEntry),
            (
                FileItem(name: "Folder", isDirectory: true, location: .local(baseURL.appendingPathComponent("Folder"))),
                .directory
            ),
            (
                FileItem(
                    name: "link",
                    isDirectory: false,
                    isSymlink: true,
                    location: .local(baseURL.appendingPathComponent("link")),
                    symlinkTarget: "/usr/bin"
                ),
                .symlink
            ),
            (
                FileItem(name: "backup.zip", isDirectory: false, location: .local(baseURL.appendingPathComponent("backup.zip"))),
                .archive
            ),
            (
                FileItem(name: "clip.mkv", isDirectory: false, location: .local(baseURL.appendingPathComponent("clip.mkv"))),
                .media
            ),
            (
                FileItem(name: "MacCommander.app", isDirectory: true, location: .local(baseURL.appendingPathComponent("MacCommander.app"))),
                .executable
            ),
            (
                FileItem(name: "deploy.sh", isDirectory: false, location: .local(baseURL.appendingPathComponent("deploy.sh"))),
                .executable
            ),
            (
                FileItem(
                    name: "tool",
                    isDirectory: false,
                    permissions: FilePermissions(mode: 0o100755),
                    location: .local(baseURL.appendingPathComponent("tool"))
                ),
                .executable
            ),
            (
                FileItem(name: ".DS_Store", isDirectory: false, location: .local(baseURL.appendingPathComponent(".DS_Store"))),
                .hidden
            ),
            (
                FileItem(name: ".gitignore", isDirectory: false, location: .local(baseURL.appendingPathComponent(".gitignore"))),
                .hidden
            ),
            (
                FileItem(name: "readme.md", isDirectory: false, location: .local(baseURL.appendingPathComponent("readme.md"))),
                .regular
            )
        ]

        for (item, expectedCategory) in cases {
            #expect(engine.category(for: item) == expectedCategory)
            let light = engine.color(for: item, isDarkMode: false)
            let dark = engine.color(for: item, isDarkMode: true)
            #expect(light != dark)
        }

        let archiveExts = ["zip", "tar", "gz", "tgz", "7z", "rar", "dmg"]
        for ext in archiveExts {
            let item = FileItem(name: "file.\(ext)", isDirectory: false, location: .local(baseURL.appendingPathComponent("file.\(ext)")))
            #expect(engine.category(for: item) == .archive)
        }

        let mediaExts = ["mkv", "mp4", "mov", "flac", "mp3"]
        for ext in mediaExts {
            let item = FileItem(name: "file.\(ext)", isDirectory: false, location: .local(baseURL.appendingPathComponent("file.\(ext)")))
            #expect(engine.category(for: item) == .media)
        }
    }

    @Test("Профиль удаленного подключения и протоколы VFS")
    func remoteProfileDefaults() {
        let sftp = RemoteConnectionProfile(name: "Prod", protocolType: .sftp, host: "example.com", username: "admin")
        #expect(sftp.port == 22)
        #expect(RemoteProtocol.ftp.defaultPort == 21)
        #expect(RemoteProtocol.smb.defaultPort == 445)
        #expect(VFSError.cancelled.errorDescription != nil)
    }
}
