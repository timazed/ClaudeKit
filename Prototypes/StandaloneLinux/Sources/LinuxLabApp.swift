import Foundation
import SwiftUI
import SafariServices

@main
struct LinuxLabApp: App {
    var body: some Scene {
        WindowGroup { HarnessView() }
    }
}

private enum GuestFiles {
    static func prepare() throws -> URL {
        guard let source = Bundle.main.url(forResource: "guest", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let fm = FileManager.default
        var root = URL.applicationSupportDirectory.appending(path: "guest", directoryHint: .isDirectory)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try root.setResourceValues(settings)
        // Keep the guest home and session files across launches. Refresh the bundled
        // Linux runtime from the signed app so an upgrade cannot run a stale binary.
        for item in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            let target = root.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                if ["root", "workspace"].contains(item.lastPathComponent) { continue }
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: item, to: target)
        }
        for path in ["tmp", "root", "dev/pts", "workspace", "proc", "usr/bin"] {
            try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for path in ["bin/claude", "bin/sh", "lib/ld-musl-aarch64.so.1"] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent(path).path)
        }
        return root
    }
}

// Keep the app active so the guest's own loopback listener receives the callback.
private struct SignInBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct HarnessView: View {
    @StateObject private var session = GuestSession()
    @State private var started = false
    @State private var error: String?
    @State private var text = ""
    @State private var showingBrowser = false
    private let versionOnly = ProcessInfo.processInfo.arguments.contains("--version")

    private var needsLogin: Bool {
        session.ready && ["Send /login to sign in", "Try /login again"].contains(session.status)
    }

    private var authURL: URL? {
        guard let url = session.loginURL, url.scheme == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              ["claude.com", "claude.ai"].contains(host) else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("Linux ARM64 on iPhone", systemImage: "iphone")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                HStack {
                    if !session.ready && error == nil && session.output.isEmpty { ProgressView() }
                    Text(error ?? (needsLogin ? "Sign in to start chatting" : session.status))
                        .accessibilityIdentifier("runtime-status")
                }
                .font(.callout)
                ScrollViewReader { scroll in
                    ScrollView {
                        Text(session.output)
                            .font(.system(.body, design: versionOnly ? .monospaced : .default))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("runtime-output")
                        Color.clear.frame(height: 1).id("end")
                    }
                    .onChange(of: session.output) { _, _ in scroll.scrollTo("end") }
                }
                .padding()
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                if !versionOnly {
                    if needsLogin {
                        Button("Sign in with Claude") { session.send("/login") }
                            .buttonStyle(.borderedProminent)
                    } else if authURL != nil {
                        Button("Open Claude sign-in") { showingBrowser = true }.buttonStyle(.borderedProminent)
                    } else {
                        HStack {
                            TextField("Message Claude", text: $text, axis: .vertical)
                                .lineLimit(1...5)
                                .textFieldStyle(.roundedBorder)
                            Button("Send", systemImage: "arrow.up.circle.fill") {
                                let message = text
                                text = ""
                                session.send(message)
                            }
                            .labelStyle(.iconOnly)
                            .font(.title)
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .disabled(!session.ready || session.loginURL != nil)
                    }
                }
            }
            .padding()
            .navigationTitle("Linux Lab")
            .onChange(of: authURL) { _, url in showingBrowser = url != nil }
            .sheet(isPresented: $showingBrowser) {
                if let authURL { SignInBrowser(url: authURL).ignoresSafeArea() }
            }
            .task {
                guard !started else { return }
                started = true
                do {
                    let root = try await Task.detached(priority: .userInitiated) { try GuestFiles.prepare() }.value
                    session.start(root: root, versionOnly: versionOnly)
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
