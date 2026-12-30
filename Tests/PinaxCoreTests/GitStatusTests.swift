import Testing
import Foundation
@testable import PinaxCore

@Suite struct GitStatusParserTests {
    @Test func clean() {
        let s = GitStatus.parse("""
        # branch.oid 1111111111111111111111111111111111111111
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +0 -0
        """)
        #expect(s.branch == "main" && !s.detached && s.hasUpstream)
        #expect(s.ahead == 0 && s.behind == 0 && s.isClean && s.changedFiles == 0)
    }

    @Test func aheadBehind() {
        let s = GitStatus.parse("# branch.oid abc\n# branch.head feature/x\n# branch.upstream origin/feature/x\n# branch.ab +3 -12\n")
        #expect(s.branch == "feature/x" && s.ahead == 3 && s.behind == 12)
    }

    @Test func detached() {
        let s = GitStatus.parse("# branch.oid 0123456789abcdef0123456789abcdef01234567\n# branch.head (detached)\n")
        #expect(s.detached && s.branch == "0123456" && !s.hasUpstream)
    }

    @Test func untrackedModifiedStaged() {
        let s = GitStatus.parse("""
        # branch.oid a
        # branch.head main
        1 M. N... 100644 100644 100644 aaa bbb staged.txt
        1 .M N... 100644 100644 100644 aaa bbb modified.txt
        1 MM N... 100644 100644 100644 aaa bbb both.txt
        1 A. N... 000000 100644 100644 000 bbb added.txt
        2 R. N... 100644 100644 100644 aaa bbb R100 new name.txt\told.txt
        ? untracked one.txt
        ? other.txt
        ! ignored.log
        """)
        #expect(s.staged == 4)      // staged, both, added, renamed
        #expect(s.modified == 2)    // modified, both
        #expect(s.untracked == 2)
        #expect(s.conflicted == 0)
        #expect(s.changedFiles == 7)
        #expect(!s.isClean)
    }

    @Test func conflict() {
        let s = GitStatus.parse("""
        # branch.oid a
        # branch.head main
        u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt
        1 .M N... 100644 100644 100644 aaa bbb other.txt
        """)
        #expect(s.conflicted == 1 && s.modified == 1 && s.staged == 0 && s.changedFiles == 2)
    }

    @Test func initialRepoNoCommits() {
        let s = GitStatus.parse("# branch.oid (initial)\n# branch.head main\n? a.txt\n")
        #expect(s.branch == "main" && s.untracked == 1 && !s.detached)
    }

    @Test func emptyAndGarbage() {
        #expect(GitStatus.parse("") == GitSummary())
        #expect(GitStatus.parse("\n\nweird line\n# branch.ab\n").changedFiles == 0)
    }
}

@Suite struct GitStatusReaderTests {
    private func git(_ dir: URL, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path] + args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0, "git \(args)")
    }

    @Test(.enabled(if: GitStatusReader.developerToolsInstalled, "needs Command Line Tools"))
    func readsTempRepo() throws {
        let box = try Sandbox()
        let repo = box.home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try git(repo, ["init", "-q", "-b", "main"])
        try Data("a".utf8).write(to: repo.appendingPathComponent("staged.txt"))
        try git(repo, ["add", "staged.txt"])
        try Data("b".utf8).write(to: repo.appendingPathComponent("sub/untracked.txt"))

        // Config độc: trạng thái đọc được nhưng lệnh fsmonitor không bao giờ chạy.
        let marker = box.root.appendingPathComponent("pwned")
        let hook = box.root.appendingPathComponent("hook.sh")
        try Data("#!/bin/sh\ntouch '\(marker.path)'\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try git(repo, ["config", "core.fsmonitor", hook.path])

        let reader = GitStatusReader(isTrusted: { _ in true })
        let s = try #require(reader.summary(for: repo.appendingPathComponent("sub")))
        #expect(s.branch == "main" && !s.detached)
        #expect(s.statusKnown && s.staged == 1 && s.untracked == 1 && s.modified == 0)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(GitStatusReader.repoRoot(of: repo.appendingPathComponent("sub"))?.standardizedFileURL.path == repo.standardizedFileURL.path)
    }

    @Test func notARepoReturnsNilWithoutSpawning() throws {
        let box = try Sandbox()
        // Sandbox nằm trong thư mục tạm, không có .git phía trên → nil.
        #expect(GitStatusReader.repoRoot(of: box.downloads) == nil)
        #expect(GitStatusReader(toolsAvailable: { true }).summary(for: box.downloads) == nil)
    }

    @Test func toolsMissingNeverRunsGit() throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(at: box.home.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let calls = RunnerSpy()
        let s = GitStatusReader(isTrusted: { _ in true }, toolsAvailable: { false }, runner: calls.run).summary(for: box.home)
        #expect(s?.statusKnown == false && calls.count == 0)
    }

    private func fakeRepo(_ box: Sandbox, head: String) throws -> URL {
        let repo = box.home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data(head.utf8).write(to: repo.appendingPathComponent(".git/HEAD"))
        return repo
    }

    @Test func untrustedRepoNeverSpawns() throws {
        let box = try Sandbox()
        let repo = try fakeRepo(box, head: "ref: refs/heads/feature/x\n")
        let calls = RunnerSpy()
        let reader = GitStatusReader(isTrusted: { _ in false }, toolsAvailable: { true }, runner: calls.run)
        let s = reader.summary(for: repo)
        #expect(s == GitSummary(branch: "feature/x", statusKnown: false))
        #expect(calls.count == 0)
    }

    @Test func trustedRepoRunsHardenedGit() throws {
        let box = try Sandbox()
        let repo = try fakeRepo(box, head: "ref: refs/heads/main\n")
        let calls = RunnerSpy()
        let reader = GitStatusReader(isTrusted: { _ in true }, toolsAvailable: { true }, runner: calls.run)
        _ = reader.summary(for: repo)
        #expect(calls.count == 1)
        #expect(calls.arguments.contains("core.fsmonitor=false") && calls.arguments.contains("core.untrackedCache=false"))
        #expect(calls.arguments.contains("--no-optional-locks"))
        let env = GitStatusReader.environment(root: "/r/repo", inherited: ["GIT_DIR": "/evil", "GIT_CONFIG_COUNT": "1", "HOME": "/h", "PATH": ".:/usr/bin"])
        #expect(env == ["HOME": "/h", "PATH": "/usr/bin", "GIT_CEILING_DIRECTORIES": "/r"])
    }

    @Test func headForms() throws {
        let box = try Sandbox()
        let sha = "0123456789abcdef0123456789abcdef01234567"
        let repo = try fakeRepo(box, head: sha + "\n")
        let detached = GitHead.read(repoRoot: repo)
        #expect(detached?.branch == "0123456" && detached?.detached == true)
        #expect(GitHead.parse("ref: refs/remotes/origin/main") == nil)
        #expect(GitHead.parse("garbage") == nil)

        // `.git` là file (worktree / submodule), đường dẫn tương đối và tuyệt đối.
        let wt = box.home.appendingPathComponent("wt")
        try box.write("HEAD", in: box.home.appendingPathComponent("meta"))
        try Data("ref: refs/heads/wt\n".utf8).write(to: box.home.appendingPathComponent("meta/HEAD"))
        try FileManager.default.createDirectory(at: wt, withIntermediateDirectories: true)
        for target in ["../meta", box.home.appendingPathComponent("meta").path] {
            try Data("gitdir: \(target)\n".utf8).write(to: wt.appendingPathComponent(".git"))
            let head = GitHead.read(repoRoot: wt)
            #expect(head?.branch == "wt" && head?.detached == false)
        }
        // HEAD quá lớn hoặc là FIFO: bỏ qua, không treo.
        try Data(repeating: 65, count: 10_000).write(to: repo.appendingPathComponent(".git/HEAD"))
        #expect(GitHead.read(repoRoot: repo) == nil)
        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git/HEAD"))
        #expect(mkfifo(repo.appendingPathComponent(".git/HEAD").path, 0o600) == 0)
        #expect(GitHead.read(repoRoot: repo) == nil)
    }

    @Test func trustIsPerExactRoot() throws {
        let box = try Sandbox()
        let repo = try fakeRepo(box, head: "ref: refs/heads/main\n")
        // Suite là đường dẫn tuyệt đối: plist nằm trong sandbox, không rơi vào ~/Library/Preferences.
        let suite = box.root.appendingPathComponent("prefs-\(UUID().uuidString)").path
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!GitTrust.isTrusted(repo, defaults: defaults))
        GitTrust.setTrusted(true, root: repo, defaults: defaults)
        let link = box.home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        #expect(GitTrust.isTrusted(repo, defaults: defaults) && GitTrust.isTrusted(link, defaults: defaults))
        #expect(!GitTrust.isTrusted(repo.appendingPathComponent("nested"), defaults: defaults))
        #expect(!GitTrust.isTrusted(box.home, defaults: defaults))
        GitTrust.setTrusted(false, root: link, defaults: defaults)
        #expect(!GitTrust.isTrusted(repo, defaults: defaults))
    }
}

/// Runner giả: đếm số lần `git` bị gọi.
private final class RunnerSpy: @unchecked Sendable {
    private(set) var count = 0
    private(set) var arguments: [String] = []
    var run: GitStatusReader.Runner {
        { [self] _, args, _, _ in count += 1; arguments = args; return Data() }
    }
}
