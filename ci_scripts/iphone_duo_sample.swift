// Test branch only. A small app with the same containers as Gua: a tab view, a split view and a stack in the detail column.
// SAMPLE_WIDTH: list width. SAMPLE_MODE: swiftui | range | uikit | style. SAMPLE_PUSH=1 pushes a screen in the detail column. SAMPLE_TAB=1 selects the second tab.
import SwiftUI
import UIKit

private let options = ProcessInfo.processInfo.environment
private let listWidth = options["SAMPLE_WIDTH"].flatMap(Double.init).map { CGFloat($0) }
private let mode = options["SAMPLE_MODE"] ?? "none"

extension EnvironmentValues {
    @Entry var probe = 0
}

@main
struct SampleApp: App {
    @State private var tab = Int(options["SAMPLE_TAB"] ?? "0") ?? 0
    
    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("Chats", systemImage: "message", value: 0) { SplitView(name: "Chats") }
                Tab("Spaces", systemImage: "circle.grid.2x2", value: 1) { SplitView(name: "Spaces") }
            }
        }
    }
}

struct ListWidth: ViewModifier {
    func body(content: Content) -> some View {
        if let listWidth, mode == "swiftui" {
            content.navigationSplitViewColumnWidth(listWidth)
        } else if let listWidth, mode == "range" {
            content.navigationSplitViewColumnWidth(min: listWidth, ideal: listWidth, max: 480)
        } else {
            content
        }
    }
}

struct SplitView: View {
    let name: String
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var path = [Int]()
    
    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(0..<30) { Text("Row \($0)") }
                .navigationTitle(name)
                .navigationBarTitleDisplayMode(.inline)
                .modifier(ListWidth())
        } detail: {
            Group {
                NavigationStack(path: $path) {
                    DetailView(label: "root", visibility: visibility)
                        .navigationDestination(for: Int.self) { _ in DetailView(label: "inner destination", visibility: visibility) }
                }
            }
            .environment(\.probe, 42)
        }
        .navigationSplitViewStyle(.balanced)
        .navigationDestination(for: Int.self) { _ in DetailView(label: "outer destination", visibility: visibility) }
        .task {
            guard options["SAMPLE_PUSH"] == "1" else { return }
            try? await Task.sleep(for: .seconds(2))
            path.append(1)
        }
    }
}

struct DetailView: View {
    let label: String
    let visibility: NavigationSplitViewVisibility
    @Environment(\.probe) private var probe
    @State private var facts = ""
    
    var body: some View {
        ScrollView {
            Text("\(label), probe \(probe)\nvisibility \(String(describing: visibility))\n\(facts)")
                .font(.footnote.monospaced())
                .padding()
        }
        .background(Color.yellow.opacity(0.3))
        .navigationTitle(label)
        .navigationBarTitleDisplayMode(.inline)
        .background(SplitViewReader(label: "\(label) probe \(probe)", facts: $facts))
    }
}

/// Reads the split view controller that SwiftUI uses.
struct SplitViewReader: UIViewControllerRepresentable {
    let label: String
    @Binding var facts: String
    
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            configure(controller.splitViewController)
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(2))
                guard let split = controller.splitViewController else { continue }
                facts = describe(split)
                write()
            }
        }
        return controller
    }
    
    func updateUIViewController(_ controller: UIViewController, context: Context) { }
    
    private func configure(_ split: UISplitViewController?) {
        guard let split, let listWidth, mode == "uikit" else { return }
        split.minimumPrimaryColumnWidth = listWidth
        split.preferredPrimaryColumnWidth = listWidth
        split.minimumSecondaryColumnWidth = 320
        split.preferredSplitBehavior = .tile
        split.preferredDisplayMode = .oneBesideSecondary
    }
    
    private func describe(_ split: UISplitViewController) -> String {
        """
        bounds \(split.view.bounds.size)
        display mode \(split.displayMode.rawValue) preferred \(split.preferredDisplayMode.rawValue)
        behavior \(split.splitBehavior.rawValue) preferred \(split.preferredSplitBehavior.rawValue)
        list \(split.primaryColumnWidth) min \(split.minimumPrimaryColumnWidth) max \(split.maximumPrimaryColumnWidth) preferred \(split.preferredPrimaryColumnWidth)
        detail min \(split.minimumSecondaryColumnWidth) preferred \(split.preferredSecondaryColumnWidth)
        """
    }
    
    private func write() {
        try? "\(label)\n\(facts)\n".write(to: .documentsDirectory.appending(path: "sample.txt"), atomically: true, encoding: .utf8)
    }
}
