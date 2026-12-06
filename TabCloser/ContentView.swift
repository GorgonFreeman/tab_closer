import SwiftUI

@MainActor
final class TabListModel: ObservableObject {
    @Published var sections: [(domain: String, tabs: [ChromeTab])] = []
    @Published var statusMessage: String?
    @Published var isLoading = false

    func refresh() {
        isLoading = true
        statusMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tabs = try ChromeTabs.fetchTabs()
                let grouped = ChromeTabs.groupedByDomain(tabs)
                DispatchQueue.main.async {
                    self.sections = grouped
                    self.isLoading = false
                    if grouped.isEmpty {
                        self.statusMessage = "No open Chrome tabs."
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.sections = []
                    self.isLoading = false
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    func open(_ tab: ChromeTab) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try ChromeTabs.activateTab(tab)
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    func close(_ tab: ChromeTab) {
        closeAll([tab])
    }

    func saveForLater(_ tab: ChromeTab) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try ChromeTabs.bookmarkAndCloseTab(tab)
                DispatchQueue.main.async {
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = error.localizedDescription
                    self.refresh()
                }
            }
        }
    }

    func closeAll(_ tabs: [ChromeTab]) {
        guard !tabs.isEmpty else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try ChromeTabs.closeTabs(tabs)
                DispatchQueue.main.async {
                    self.refresh()
                }
            } catch {
                // Indices can race while Chrome settles; wait briefly then refresh quietly.
                Thread.sleep(forTimeInterval: 2)
                DispatchQueue.main.async {
                    self.refresh()
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var model = TabListModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tab Closer")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button {
                    model.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh tabs")
                .disabled(model.isLoading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if let statusMessage = model.statusMessage, model.sections.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Text(statusMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("Refresh") {
                        model.refresh()
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.sections, id: \.domain) { section in
                        Section {
                            ForEach(section.tabs) { tab in
                                HStack(spacing: 10) {
                                    Button {
                                        model.saveForLater(tab)
                                    } label: {
                                        Image(systemName: "bookmark")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Save for later and close tab")

                                    Button {
                                        model.open(tab)
                                    } label: {
                                        Text(tab.title)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Open tab")

                                    if tab.url != tab.title {
                                        Text(tab.url)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .help(tab.url)
                                    } else {
                                        Spacer(minLength: 0)
                                    }

                                    Button {
                                        model.close(tab)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Close tab")
                                }
                                .padding(.vertical, 2)
                            }
                        } header: {
                            HStack(spacing: 10) {
                                Text(section.domain)
                                    .font(.headline)
                                    .textCase(nil)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Button {
                                    model.closeAll(section.tabs)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Close all tabs for \(section.domain)")
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .onAppear {
            model.refresh()
        }
    }
}

#Preview {
    ContentView()
        .frame(width: 480, height: 560)
}
