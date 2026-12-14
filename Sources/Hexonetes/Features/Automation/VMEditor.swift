import AppKit
import HexoKit
import SwiftUI

/// Add or edit one SSH host.
struct VMEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @ViewState var host: SSHHost
    let onSave: (SSHHost) -> Void
    @ViewState private var password = ""
    @ViewState private var originalPassword: String?
    @ViewState private var testResult: (message: String, ok: Bool)?
    @ViewState private var testing = false
    @ViewState private var tagsText = ""
    @ViewState private var showAdvanced = false
    @ViewState private var isNew = true
    @ViewState private var saved = false

    private var canSave: Bool {
        !host.host.trimmingCharacters(in: .whitespaces).isEmpty && !(host.authMethod == .password && password.isEmpty)
    }

    var body: some View {
        SheetScaffold(
            isNew ? "Add virtual machine" : "Edit \(host.name.isEmpty ? host.host : host.name)",
            subtitle: "Connect with a password, an SSH key or agent, or a host alias from ~/.ssh/config.",
            primaryTitle: isNew ? "Add VM" : "Save",
            primaryDisabled: !canSave,
            width: 540,
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Authentication", selection: $host.authMethod) {
                    ForEach(SSHAuthMethod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if host.authMethod == .sshConfig {
                    FormField("Host alias", help: "The Host name as written in ~/.ssh/config. Port, user, key and ProxyJump come from that file.") {
                        TextField("my-server", text: $host.host).textFieldStyle(.roundedBorder)
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        FormField("IP address or hostname") {
                            TextField("192.168.1.20", text: $host.host).textFieldStyle(.roundedBorder)
                        }
                        FormField("Port") {
                            TextField("22", value: $host.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 80)
                    }
                    FormField("Username") {
                        TextField("ubuntu", text: $host.user).textFieldStyle(.roundedBorder)
                    }
                    if host.authMethod == .password {
                        FormField("Password", help: "Stored encrypted in the local Hexonetes store and handed to ssh through SSH_ASKPASS, so it never appears on a command line. After connecting, Use SSH Key switches this host to key login, which is what Ansible works best with.") {
                            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                        }
                    } else {
                        FormField("Private key", help: "Leave blank to use the default keys in ~/.ssh and the ssh-agent.") {
                            HStack(spacing: 6) {
                                TextField("~/.ssh/id_ed25519", text: $host.identityFile).textFieldStyle(.roundedBorder)
                                Button("Choose…", action: chooseKey)
                            }
                        }
                    }
                }
                FormField("Display name") {
                    TextField(host.host.isEmpty ? "lab-server" : host.host, text: $host.name).textFieldStyle(.roundedBorder)
                }
                DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 10) {
                        if host.authMethod != .sshConfig {
                            FormField("Jump host (ProxyJump)") {
                                TextField("user@bastion", text: $host.jumpHost).textFieldStyle(.roundedBorder)
                            }
                        }
                        HStack(alignment: .top, spacing: 10) {
                            FormField("Group", help: "Becomes the Ansible inventory group.") {
                                TextField("servers", text: $host.group).textFieldStyle(.roundedBorder)
                            }
                            FormField("Tags", help: "Comma separated.") {
                                TextField("gpu, prod", text: $tagsText).textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.hxBody)

                HStack(spacing: 8) {
                    Button(testing ? "Testing…" : "Test Connection", action: test)
                        .disabled(testing || !canSave)
                    if testing { ProgressView().controlSize(.small) }
                    Spacer()
                }
                if let testResult {
                    InlineBanner(tone: testResult.ok ? .ok : .error, title: testResult.ok ? "Connection works" : "Connection failed", message: testResult.message)
                }
            }
            .padding(18)
        }
        .onAppear {
            isNew = !state.workspace.snapshot.vms.contains { $0.id == host.id }
            tagsText = host.tags.joined(separator: ", ")
            originalPassword = host.password
            password = host.authMethod == .password ? (originalPassword ?? "") : ""
            showAdvanced = !host.jumpHost.isEmpty || !host.tags.isEmpty || (host.group != "servers" && !host.group.isEmpty)
        }
        .onDisappear {
            // Testing stores the typed password so ssh can read it. Put things back if the sheet was cancelled.
            if !saved { host.storePassword(isNew ? nil : originalPassword) }
        }
    }

    private var prepared: SSHHost {
        var result = host
        result.host = host.host.trimmingCharacters(in: .whitespaces)
        result.user = host.user.trimmingCharacters(in: .whitespaces)
        result.usesSSHConfig = host.authMethod == .sshConfig
        result.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if result.name.trimmingCharacters(in: .whitespaces).isEmpty { result.name = result.host }
        if result.group.trimmingCharacters(in: .whitespaces).isEmpty { result.group = "servers" }
        if result.port <= 0 || result.port > 65_535 { result.port = 22 }
        return result
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { host.identityFile = url.path }
    }

    private func save() {
        let final = prepared
        final.storePassword(final.authMethod == .password ? password : nil)
        saved = true
        onSave(final)
        dismiss()
    }

    private func test() {
        testing = true
        testResult = nil
        let candidate = prepared
        if candidate.authMethod == .password { candidate.storePassword(password) }
        Task {
            do {
                let answer = try await SSHClient(host: candidate).test()
                testResult = (answer.replacingOccurrences(of: "\n", with: " · "), true)
            } catch {
                testResult = (error.localizedDescription, false)
            }
            testing = false
        }
    }
}
