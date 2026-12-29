import SwiftUI

struct DebDetailView: View {
    @EnvironmentObject var model: AppModel
    let package: TCDebPackage

    private var installed: Bool {
        model.installed.contains {
            $0.packageID == package.packageID &&
            $0.version == package.version
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(LinearGradient(colors: [
                                    Color(red: 0.48, green: 0.30, blue: 1.0),
                                    Color(red: 0.20, green: 0.68, blue: 1.0)
                                ], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 70, height: 70)
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(package.name)
                                .font(.title2.weight(.bold))
                            Text("\(package.packageID) · \(package.version)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            if package.nativeTweakCore {
                                Text("Native TweakCore")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.blue.opacity(0.22))
                                    .clipShape(Capsule())
                            } else {
                                Text("Rootless deb · translated")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.purple.opacity(0.22))
                                    .clipShape(Capsule())
                            }
                            if package.paid {
                                Text("Paid · use Sileo or Zebra")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.25))
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    if !package.packageDescription.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Description").font(.headline)
                            Text(package.packageDescription)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }

                    VStack(spacing: 10) {
                        MetadataRow(label: "Architecture", value: package.architecture.isEmpty ? "all" : package.architecture)
                        MetadataRow(label: "Section", value: package.section.isEmpty ? "Tweaks" : package.section)
                        if !package.repoName.isEmpty {
                            MetadataRow(label: "Source", value: package.repoName)
                        }
                        MetadataRow(label: "Storage", value: "/var/mobile/TweakCore/rootfs/var/jb")
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    if model.isInstalling {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Installing through TweakCore…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    } else if package.paid {
                        Text("Paid packages cannot be downloaded here. Buy it in Sileo or Zebra, then share the .deb file to Hvrizxn.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    } else if installed {
                        VStack(spacing: 10) {
                            Label("Installed", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.green)
                            Button {
                                model.respring()
                            } label: {
                                Label("Respring SpringBoard", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button {
                            model.install(package)
                        } label: {
                            Label("Install Package", systemImage: "arrow.down.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.48, green: 0.30, blue: 1.0))
                    }

                    if let error = model.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(18)
            }
            .navigationTitle("Package Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { model.selectedPackage = nil }
                }
            }
        }
    }
}

struct MetadataRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.monospaced()).multilineTextAlignment(.trailing)
        }
    }
}
