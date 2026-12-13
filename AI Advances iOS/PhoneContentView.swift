import SwiftUI

/// Tabs for the four pages people check most, and More for the rest, data sources and feedback.
struct PhoneContentView: View {
    @Environment(DataStore.self) private var store
    @AppStorage("phoneTab") private var tab: Tab = .trends

    enum Tab: String {
        case trends, forecasts, labs, advances, more
    }

    var body: some View {
        TabView(selection: $tab) {
            PageScreen(page: .trends)
                .tabItem { Label("Trends", systemImage: Page.trends.symbol) }
                .tag(Tab.trends)
            PageScreen(page: .forecasts)
                .tabItem { Label("Forecasts", systemImage: Page.forecasts.symbol) }
                .tag(Tab.forecasts)
            PageScreen(page: .labs)
                .tabItem { Label("Labs", systemImage: Page.labs.symbol) }
                .tag(Tab.labs)
            PageScreen(page: .advances)
                .tabItem { Label("Latest", systemImage: Page.advances.symbol) }
                .badge(store.newFeedIDs.count)
                .tag(Tab.advances)
            MoreScreen()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(Tab.more)
        }
    }
}

/// One page in its own navigation stack (a tab's root).
private struct PageScreen: View {
    let page: Page

    var body: some View {
        NavigationStack { PageBody(page: page) }
    }
}

/// A page with the loading and error states, pull to refresh, and the data-status button.
struct PageBody: View {
    @Environment(DataStore.self) private var store
    let page: Page
    @State private var showSources = false

    var body: some View {
        Group {
            if store.data.results.isEmpty {
                if let error = store.loadError {
                    ContentUnavailableView("Couldn’t load data", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView("Loading data…")
                }
            } else {
                ScrollView {
                    page.view
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .refreshable { await store.refresh() }
            }
        }
        .navigationTitle(page.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSources = true } label: {
                    if store.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: store.status.values.contains { $0.error != nil } ? "exclamationmark.icloud" : "icloud")
                    }
                }
                .accessibilityLabel("Data sources. \(store.statusText)")
            }
        }
        .sheet(isPresented: $showSources) { SourcesSheet() }
    }
}

/// Where the data comes from and when it last updated, with a button to update now.
struct SourcesSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(store.statusText, systemImage: "clock").font(.callout)
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Label(store.isRefreshing ? "Updating…" : "Update now", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isRefreshing)
                    SourcesView().padding(-16)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The remaining five pages, plus data sources and feedback.
private struct MoreScreen: View {
    @State private var showSources = false
    @State private var showFeedback = false

    static let pages: [Page] = [.capabilities, .models, .cost, .context, .compute]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Self.pages) { p in
                        NavigationLink(value: p) { Label(p.rawValue, systemImage: p.symbol) }
                    }
                }
                Section {
                    Button { showSources = true } label: { Label("Data sources", systemImage: "icloud") }
                    Button { showFeedback = true } label: { Label("Send feedback", systemImage: "bubble.left") }
                }
            }
            .navigationTitle("More")
            .navigationDestination(for: Page.self) { PageBody(page: $0) }
        }
        .sheet(isPresented: $showSources) { SourcesSheet() }
        .sheet(isPresented: $showFeedback) { FeedbackView() }
    }
}
