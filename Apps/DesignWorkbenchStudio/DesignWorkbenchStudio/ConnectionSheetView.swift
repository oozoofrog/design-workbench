import SwiftUI

struct ConnectionSheetView: View {
    @Bindable var store: StudioAppStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlInput: String = ""
    @State private var tokenOverride: String = ""
    @State private var showQRScanner: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Review Server URL") {
                    TextField("https://.../?t=... or design-workbench://connect?url=...", text: $urlInput)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif

                    SecureField("Capability Token (optional if included in URL)", text: $tokenOverride)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif

                    HStack {
                        #if os(iOS)
                        Button {
                            showQRScanner = true
                        } label: {
                            Label("Scan QR", systemImage: "qrcode.viewfinder")
                        }
                        .buttonStyle(.bordered)
                        #endif

                        Spacer()

                        Button("Connect") {
                            store.connect(rawInput: urlInput, tokenOverride: tokenOverride)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(StudioConnectionTarget.parse(urlInput, fallbackToken: tokenOverride) == nil)
                    }
                }

                if !store.recentProfiles.isEmpty {
                    Section("Saved Sessions") {
                        ForEach(store.recentProfiles) { profile in
                            HStack {
                                Button {
                                    store.loadSavedProfile(profile)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(profile.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            if let transport = profile.lastTransport {
                                                Text(transport.badgeTitle)
                                                    .font(.caption2)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(.quaternary, in: Capsule())
                                            }
                                        }
                                        Text(profile.baseURLString)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button(role: .destructive) {
                                    store.forgetProfile(profile)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Connect Review Server")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                if !store.pendingConnectionInput.isEmpty {
                    urlInput = store.pendingConnectionInput
                } else if let current = store.activeTarget?.baseURL.absoluteString {
                    urlInput = current
                }
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { scanned in
                    urlInput = scanned
                    store.connect(rawInput: scanned, tokenOverride: tokenOverride)
                    dismiss()
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}
