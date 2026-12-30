import XRecomp360Core
import SwiftUI

/// The sheet of "Send to PS5".
struct SendUpdateView: View {
    @Bindable var model: SendUpdateModel
    let update: SendUpdateModel.Update

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send the Update for \(update.name)").font(.title3.weight(.semibold)).lineLimit(2)
            switch model.state {
            case .sending(let sent, let total):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(sent), total: Double(max(total, 1)))
                    Text(total == 0 ? "Connecting…" : "\(size(sent)) of \(size(total))").monospacedDigit().foregroundStyle(.secondary)
                    if total == 0 { hint("If macOS asks whether XRecomp360 may find devices on your local network, choose Allow.") }
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("send.progress")
            case .done(let sent):
                Label("Update \(sent.number) is on the PS5. Close the game and start it again.", systemImage: "checkmark.circle").foregroundStyle(.green).accessibilityIdentifier("send.done")
                if let warning = sent.warning { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("send.warning") }
            case .asking, .failed:
                if case .failed(let problem) = model.state {
                    Label(problem.text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("send.problem")
                }
                form
            }
            HStack {
                Spacer()
                switch model.state {
                case .sending: Button("Cancel", role: .cancel) { model.cancel() }.keyboardShortcut(.cancelAction)
                case .done: Button("Done") { model.close() }.keyboardShortcut(.defaultAction)
                case .asking, .failed:
                    Button("Close", role: .cancel) { model.close() }.keyboardShortcut(.cancelAction)
                    Button(model.state == .asking ? "Send" : "Try Again") { model.send() }.keyboardShortcut(.defaultAction).disabled(!model.canSend).accessibilityIdentifier("send.start")
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(model.isSending)
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Start NASPkg on the PS5, or another FTP program, and enter the address that it shows.").fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Address of the PS5", text: $model.host).accessibilityIdentifier("send.address")
                TextField("Port", text: $model.port).frame(width: 70).accessibilityIdentifier("send.port")
            }
            if model.asksForLogin {
                HStack {
                    TextField("Name", text: $model.name).accessibilityIdentifier("send.name")
                    SecureField("Password", text: $model.password).accessibilityIdentifier("send.password")
                }
            }
            hint("The address is kept for the next time\(model.asksForLogin ? ", the name and password are not" : ""). FTP does not encrypt anything, so only use it in your own network. You can also copy the folder by hand.")
        }
        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
    }

    private func hint(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file, allowedUnits: .mb)) }
}
