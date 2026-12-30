import Foundation

/// Tóm tắt `git status --porcelain=v2 --branch`.
public struct GitSummary: Equatable, Sendable {
    /// Tên nhánh; khi detached là 7 ký tự đầu của commit (nếu biết).
    public var branch: String
    public var detached: Bool
    public var hasUpstream: Bool
    public var ahead: Int
    public var behind: Int
    /// Số mục có thay đổi đã stage (cột X).
    public var staged: Int
    /// Số mục có thay đổi chưa stage trong working tree (cột Y).
    public var modified: Int
    public var untracked: Int
    public var conflicted: Int
    /// Số file bị ảnh hưởng (mỗi file tính một lần, dù vừa staged vừa modified).
    public var changedFiles: Int
    /// false = chỉ biết tên nhánh (đọc từ `.git/HEAD`), không biết gì về thay đổi: các số đếm đều là 0 và vô nghĩa.
    public var statusKnown: Bool

    public var isClean: Bool { changedFiles == 0 }

    public init(branch: String = "", detached: Bool = false, hasUpstream: Bool = false, ahead: Int = 0,
                behind: Int = 0, staged: Int = 0, modified: Int = 0, untracked: Int = 0,
                conflicted: Int = 0, changedFiles: Int = 0, statusKnown: Bool = true) {
        self.branch = branch
        self.detached = detached
        self.hasUpstream = hasUpstream
        self.ahead = ahead
        self.behind = behind
        self.staged = staged
        self.modified = modified
        self.untracked = untracked
        self.conflicted = conflicted
        self.changedFiles = changedFiles
        self.statusKnown = statusKnown
    }
}

/// Parser thuần cho output porcelain v2.
public enum GitStatus {
    public static func parse(_ output: String) -> GitSummary {
        var s = GitSummary()
        var oid: String?
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("# ") {
                let parts = line.dropFirst(2).split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let value = String(parts[1])
                switch parts[0] {
                case "branch.oid": oid = value
                case "branch.head":
                    if value == "(detached)" { s.detached = true } else { s.branch = value }
                case "branch.upstream": s.hasUpstream = true
                case "branch.ab":
                    for token in value.split(separator: " ") {
                        if token.hasPrefix("+") { s.ahead = Int(token.dropFirst()) ?? 0 }
                        if token.hasPrefix("-") { s.behind = Int(token.dropFirst()) ?? 0 }
                    }
                default: break
                }
                continue
            }
            switch line.first {
            case "1", "2":
                // "1 XY ..." / "2 XY ..." — XY ở ký tự 2-3.
                let xy = line.dropFirst(2).prefix(2)
                guard xy.count == 2 else { continue }
                s.changedFiles += 1
                if xy.first != "." { s.staged += 1 }
                if xy.last != "." { s.modified += 1 }
            case "u":
                s.conflicted += 1
                s.changedFiles += 1
            case "?":
                s.untracked += 1
                s.changedFiles += 1
            default: break // "!" (ignored) và dòng lạ
            }
        }
        if s.detached {
            if let oid, oid != "(initial)" { s.branch = String(oid.prefix(7)) }
        }
        return s
    }
}

/// Tên nhánh đọc thẳng từ file, không chạy git (chạy git trong repo lạ là chạy lệnh do config của repo đó chỉ định).
public enum GitHead {
    /// `HEAD` và file `.git` thật chỉ vài chục byte.
    static let maxBytes = 4096

    /// `.git` là thư mục, hoặc file `gitdir: <đường dẫn>` (worktree / submodule, chỉ đi theo một lần).
    /// nil khi không đọc được hoặc nội dung lạ.
    public static func read(repoRoot: URL) -> (branch: String, detached: Bool)? {
        let dotGit = repoRoot.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) else { return nil }
        var gitDir = dotGit
        if !isDir.boolValue {
            guard let line = smallFile(dotGit.path), line.hasPrefix("gitdir: ") else { return nil }
            let path = line.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return nil }
            gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : repoRoot.appendingPathComponent(path)
        }
        return smallFile(gitDir.appendingPathComponent("HEAD").path).flatMap(parse)
    }

    static func parse(_ text: String) -> (branch: String, detached: Bool)? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref: refs/heads/") {
            let name = String(line.dropFirst("ref: refs/heads/".count))
            guard !name.isEmpty, name.utf8.count <= 255,
                  !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            // Repo dạng reftable ghi giữ chỗ `.invalid` trong HEAD: coi như không biết.
            return name == ".invalid" ? nil : (name, false)
        }
        guard line.count == 40 || line.count == 64, line.allSatisfy(\.isHexDigit) else { return nil }
        return (String(line.prefix(7)), true)
    }

    /// Chỉ file thường, nhỏ, không theo symlink; O_NONBLOCK để FIFO giả dạng HEAD không làm treo.
    private static func smallFile(_ path: String) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= maxBytes,
              let data = try? handle.read(upToCount: maxBytes) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Danh sách repo người dùng đã bật trạng thái git, lưu trong cài đặt app. Khớp đúng gốc repo, không theo tiền tố:
/// repo lồng bên trong một repo đã tin vẫn phải bật riêng.
public enum GitTrust {
    public static let defaultsKey = "pinax.trustedGitRepos"

    /// Đường dẫn thật (hết symlink, đúng hoa/thường trên đĩa). Dùng cho cả lúc lưu lẫn lúc kiểm.
    public static func canonicalPath(_ url: URL) -> String {
        let resolved = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        return (try? resolved.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath
            ?? resolved.standardizedFileURL.path
    }

    public static func isTrusted(_ root: URL, defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: defaultsKey)?.contains(canonicalPath(root)) ?? false
    }

    public static func setTrusted(_ trusted: Bool, root: URL, defaults: UserDefaults = .standard) {
        var list = Set(defaults.stringArray(forKey: defaultsKey) ?? [])
        let path = canonicalPath(root)
        if trusted { list.insert(path) } else { list.remove(path) }
        defaults.set(list.sorted(), forKey: defaultsKey)
    }
}

/// Đọc trạng thái git (chỉ đọc). Blocking: gọi từ nền, không gọi trên main.
/// `git status` chạy lệnh theo config của repo (fsmonitor, filter…), nên chỉ chạy cho repo trong `GitTrust`.
public struct GitStatusReader: Sendable {
    public typealias Runner = @Sendable (_ executable: String, _ arguments: [String],
                                         _ environment: [String: String], _ timeout: TimeInterval) -> Data?

    /// `xcode-select -p` chỉ chạy một lần mỗi process. Không có Command Line Tools thì `/usr/bin/git`
    /// sẽ bật hộp thoại cài đặt, nên không bao giờ được gọi.
    public static let developerToolsInstalled: Bool =
        ProcessRunner.run("/usr/bin/xcode-select", ["-p"], timeout: 3) != nil

    private let isTrusted: @Sendable (URL) -> Bool
    private let toolsAvailable: @Sendable () -> Bool
    private let runner: Runner
    public let timeout: TimeInterval

    public init(timeout: TimeInterval = 3,
                isTrusted: @escaping @Sendable (URL) -> Bool = { GitTrust.isTrusted($0) },
                toolsAvailable: @escaping @Sendable () -> Bool = { GitStatusReader.developerToolsInstalled },
                runner: Runner? = nil) {
        self.timeout = timeout
        self.isTrusted = isTrusted
        self.toolsAvailable = toolsAvailable
        self.runner = runner ?? { ProcessRunner.run($0, $1, environment: $2, timeout: $3) }
    }

    /// Thư mục gốc repo (có `.git` là thư mục hoặc file worktree/submodule), đi ngược lên từ `url`.
    public static func repoRoot(of url: URL) -> URL? {
        var dir = url.standardizedFileURL
        let fm = FileManager.default
        while true {
            if fm.fileExists(atPath: dir.appendingPathComponent(".git").path) { return dir }
            // "/".deletingLastPathComponent() là "/.." (không phải "/"), nên phải chuẩn hoá rồi mới so sánh.
            let parent = dir.deletingLastPathComponent().standardizedFileURL
            if parent.path == dir.path || dir.path == "/" { return nil }
            dir = parent
        }
    }

    /// Môi trường tối thiểu: không kế thừa GIT_* (GIT_DIR, GIT_CONFIG_*… đổi được repo và config).
    static func environment(root: String, inherited: [String: String]) -> [String: String] {
        var env: [String: String] = [:]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "XDG_CONFIG_HOME"] { env[key] = inherited[key] }
        let path = (inherited["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }
        env["PATH"] = path.isEmpty ? "/usr/bin:/bin:/usr/sbin:/sbin" : path.joined(separator: ":")
        // `.git` hỏng thì git không được leo lên đọc repo cha (chưa chắc đã được tin).
        env["GIT_CEILING_DIRECTORIES"] = (root as NSString).deletingLastPathComponent
        return env
    }

    /// nil khi không phải repo. Repo chưa tin, thiếu Command Line Tools, hết giờ hoặc git lỗi:
    /// chỉ có tên nhánh (`statusKnown` = false).
    public func summary(for dir: URL) -> GitSummary? {
        guard let found = Self.repoRoot(of: dir) else { return nil }
        // Kiểm tin cậy và chạy git trên CÙNG một đường dẫn thật.
        let root = GitTrust.canonicalPath(found)
        if isTrusted(URL(fileURLWithPath: root)), toolsAvailable(),
           // --no-optional-locks: lệnh chỉ đọc, không tranh index.lock với git của người dùng.
           // Submodule có config riêng mà người dùng chưa tin → không đi vào.
           let data = runner("/usr/bin/git",
                             ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false",
                              "-C", root, "status", "--porcelain=v2", "--branch", "--untracked-files=normal",
                              "--ignore-submodules=all"],
                             Self.environment(root: root, inherited: ProcessInfo.processInfo.environment), timeout) {
            return GitStatus.parse(String(decoding: data, as: UTF8.self))
        }
        let head = GitHead.read(repoRoot: URL(fileURLWithPath: root))
        return GitSummary(branch: head?.branch ?? "", detached: head?.detached ?? false, statusKnown: false)
    }
}
