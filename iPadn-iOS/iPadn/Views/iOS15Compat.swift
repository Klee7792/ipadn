import SwiftUI
import UIKit

// MARK: - Async sleep (Task.sleep(for:) is iOS 16+)

func compatSleep(milliseconds: Int) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, milliseconds)) * 1_000_000)
}

func compatSleep(milliseconds: Double) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, milliseconds) * 1_000_000))
}

func compatSleep(seconds: Int) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, seconds)) * 1_000_000_000)
}

func compatSleep(seconds: Double) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
}

// MARK: - Navigation (NavigationStack / NavigationPath / NavigationSplitView are iOS 16+)
//
// On iOS 15 this is backed by NavigationView plus hidden NavigationLinks that
// follow a path binding. The public names intentionally shadow SwiftUI's
// iOS 16-only types so existing call sites keep working unchanged.

struct NavigationPath: Equatable {
    fileprivate var elements: [AnyHashable] = []

    init() {}

    var isEmpty: Bool { elements.isEmpty }
    var count: Int { elements.count }

    mutating func append<V: Hashable>(_ value: V) {
        elements.append(AnyHashable(value))
    }

    mutating func removeLast(_ k: Int = 1) {
        elements.removeLast(min(max(0, k), elements.count))
    }

    mutating func removeAll() {
        elements.removeAll()
    }
}

final class CompatNavigationModel: ObservableObject {
    private let externalPath: Binding<NavigationPath>?
    @Published private var localPath = NavigationPath()
    @Published fileprivate var destinations: [ObjectIdentifier: (AnyHashable) -> AnyView] = [:]

    init(externalPath: Binding<NavigationPath>?) {
        self.externalPath = externalPath
    }

    var currentPath: NavigationPath {
        get { externalPath?.wrappedValue ?? localPath }
        set {
            if let externalPath {
                externalPath.wrappedValue = newValue
            } else {
                localPath = newValue
            }
            objectWillChange.send()
        }
    }

    func replacePath(_ path: NavigationPath) {
        if externalPath == nil {
            localPath = path
        } else {
            externalPath?.wrappedValue = path
        }
        objectWillChange.send()
    }

    func push(_ value: AnyHashable) {
        var next = currentPath
        next.append(value)
        replacePath(next)
    }

    func register<D: Hashable, Destination: View>(_ type: D.Type, destination: @escaping (D) -> Destination) {
        destinations[ObjectIdentifier(type)] = { element in
            guard let value = element.base as? D else { return AnyView(EmptyView()) }
            return AnyView(destination(value))
        }
    }

    func destinationView(for element: AnyHashable) -> AnyView {
        let key = ObjectIdentifier(type(of: element.base))
        return destinations[key]?(AnyHashable(element.base)) ?? AnyView(EmptyView())
    }
}

struct NavigationStack<Content: View>: View {
    @StateObject private var model: CompatNavigationModel
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        _model = StateObject(wrappedValue: CompatNavigationModel(externalPath: nil))
        self.content = content
    }

    init(path: Binding<NavigationPath>, @ViewBuilder content: @escaping () -> Content) {
        _model = StateObject(wrappedValue: CompatNavigationModel(externalPath: path))
        self.content = content
    }

    var body: some View {
        NavigationView {
            CompatNavigationRoot(content: content)
                .environmentObject(model)
        }
        .navigationViewStyle(.stack)
    }
}

private struct CompatNavigationRoot<Content: View>: View {
    let content: () -> Content

    var body: some View {
        CompatStackLevel(index: 0) {
            content()
        }
    }
}

private struct CompatStackLevel<Content: View>: View {
    let index: Int
    let content: () -> Content

    init(index: Int, @ViewBuilder content: @escaping () -> Content) {
        self.index = index
        self.content = content
    }

    var body: some View {
        content()
            .background(CompatNextRouteLink(index: index))
    }
}

private struct CompatNextRouteLink: View {
    @EnvironmentObject private var model: CompatNavigationModel
    let index: Int

    var body: some View {
        let path = model.currentPath
        if path.elements.count > index {
            let element = path.elements[index]
            NavigationLink(isActive: activeBinding, destination: {
                CompatStackLevel(index: index + 1) {
                    model.destinationView(for: element)
                }
            }, label: {
                EmptyView()
            })
            .hidden()
        }
    }

    private var activeBinding: Binding<Bool> {
        Binding(get: { model.currentPath.elements.count > index }, set: { active in
            guard !active, model.currentPath.elements.count > index else { return }
            var next = model.currentPath
            next.elements.removeLast(next.elements.count - index)
            model.replacePath(next)
        })
    }
}

struct NavigationSplitView<Sidebar: View, Detail: View>: View {
    private let sidebar: Sidebar
    private let detail: Detail

    init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.sidebar = sidebar()
        self.detail = detail()
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            SwiftUI.NavigationSplitView {
                sidebar
            } detail: {
                detail
            }
        } else {
            NavigationView {
                sidebar
                detail
            }
            .navigationViewStyle(.columns)
        }
    }
}

/// Replacement for `CompatRouteLink(value:)` (iOS 16+).
struct CompatRouteLink<Label: View>: View {
    @EnvironmentObject private var model: CompatNavigationModel
    private let value: AnyHashable
    private let label: Label

    init<Value: Hashable>(value: Value, @ViewBuilder label: () -> Label) {
        self.value = AnyHashable(value)
        self.label = label()
    }

    var body: some View {
        Button(action: { model.push(value) }) {
            label
        }
    }
}

extension View {
    /// Replacement for `navigationDestination(for:destination:)`.
    func navigationDestination<D: Hashable, Destination: View>(
        for data: D.Type,
        @ViewBuilder destination: @escaping (D) -> Destination
    ) -> some View {
        modifier(CompatNavigationDestinationModifier(data: data, destination: destination))
    }

    /// Replacement for `navigationDestination(isPresented:destination:)`.
    func navigationDestination<Destination: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        background(
            NavigationLink(isActive: isPresented, destination: destination, label: { EmptyView() })
                .hidden()
        )
    }

    /// Replacement for `navigationSplitViewColumnWidth(min:ideal:max:)`.
    @ViewBuilder func compatNavigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View {
        if #available(iOS 16.0, *) {
            navigationSplitViewColumnWidth(min: min, ideal: ideal, max: max)
        } else {
            self
        }
    }
}

private struct CompatNavigationDestinationModifier<D: Hashable, Destination: View>: ViewModifier {
    @EnvironmentObject private var model: CompatNavigationModel
    let data: D.Type
    let destination: (D) -> Destination

    func body(content: Content) -> some View {
        content.onAppear {
            model.register(data, destination: destination)
        }
    }
}

// MARK: - LabeledContent (iOS 16+)

struct LabeledContentStyleConfiguration {
    let label: AnyView
    let content: AnyView
}

protocol LabeledContentStyle {
    typealias Configuration = LabeledContentStyleConfiguration
    associatedtype Body: View
    @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
}

struct AnyLabeledContentStyle {
    let makeBody: (LabeledContentStyleConfiguration) -> AnyView

    init<S: LabeledContentStyle>(_ style: S) {
        makeBody = { configuration in AnyView(style.makeBody(configuration: configuration)) }
    }
}

private struct LabeledContentStyleKey: EnvironmentKey {
    static let defaultValue: AnyLabeledContentStyle? = nil
}

extension EnvironmentValues {
    var compatLabeledContentStyle: AnyLabeledContentStyle? {
        get { self[LabeledContentStyleKey.self] }
        set { self[LabeledContentStyleKey.self] = newValue }
    }
}

extension View {
    func labeledContentStyle<S: LabeledContentStyle>(_ style: S) -> some View {
        environment(\.compatLabeledContentStyle, AnyLabeledContentStyle(style))
    }
}

struct LabeledContent<Label: View, Content: View>: View {
    @Environment(\.compatLabeledContentStyle) private var style
    let label: Label
    let content: Content

    @ViewBuilder var body: some View {
        if let style {
            style.makeBody(LabeledContentStyleConfiguration(label: AnyView(label), content: AnyView(content)))
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label.foregroundStyle(.primary)
                Spacer(minLength: 12)
                content.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
        }
    }
}

extension LabeledContent where Label == Text, Content == Text {
    init(_ titleKey: LocalizedStringKey, value: String) {
        self.init(label: Text(titleKey), content: Text(value))
    }

    init<S: StringProtocol>(_ title: S, value: String) {
        self.init(label: Text(title), content: Text(value))
    }
}

extension LabeledContent where Label == Text {
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(label: Text(titleKey), content: content())
    }

    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(label: Text(title), content: content())
    }
}

extension LabeledContent {
    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(label: label(), content: content())
    }
}

// MARK: - ShareLink (iOS 16+)

struct ShareLink<Label: View>: View {
    private let item: Any
    private let label: Label

    init<Item>(item: Item, @ViewBuilder label: () -> Label) {
        self.item = item
        self.label = label()
    }

    var body: some View {
        Button(action: { presentShareSheet(item) }) {
            label
        }
    }
}

private func presentShareSheet(_ item: Any) {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap(\.windows)
    let window = windows.first(where: \.isKeyWindow) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
        top = presented
    }
    guard let presenter = top else { return }
    let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
    if let popover = controller.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
        popover.permittedArrowDirections = []
    }
    presenter.present(controller, animated: true)
}

// MARK: - Presentation and toolbar modifiers (iOS 16+)

enum CompatPresentationDetent: Equatable {
    case medium
    case large
    case height(CGFloat)
}

enum CompatBarVisibility: Equatable {
    case automatic
    case hidden
    case visible
}

enum CompatBarColorScheme: Equatable {
    case light
    case dark
}

extension View {
    @ViewBuilder func compatPresentationDetents(_ detents: [CompatPresentationDetent]) -> some View {
        if #available(iOS 16.0, *) {
            let values = Set(detents.map { detent -> PresentationDetent in
                switch detent {
                case .medium: return .medium
                case .large: return .large
                case .height(let height): return .height(height)
                }
            })
            presentationDetents(values)
        } else {
            self
        }
    }

    @ViewBuilder func compatPresentationDragIndicator(_ visible: Bool) -> some View {
        if #available(iOS 16.0, *) {
            presentationDragIndicator(visible ? .visible : .hidden)
        } else {
            self
        }
    }

    @ViewBuilder func compatTabBarBackgroundVisible() -> some View {
        if #available(iOS 16.0, *) {
            toolbarBackground(.visible, for: .tabBar)
        } else {
            self
        }
    }

    @ViewBuilder func compatTabBarBackgroundMaterial<S: ShapeStyle>(_ style: S) -> some View {
        if #available(iOS 16.0, *) {
            toolbarBackground(style, for: .tabBar)
        } else {
            self
        }
    }

    @ViewBuilder func compatNavigationBarBackground(_ visibility: CompatBarVisibility) -> some View {
        if #available(iOS 16.0, *) {
            let value: Visibility = visibility == .hidden ? .hidden : (visibility == .visible ? .visible : .automatic)
            toolbarBackground(value, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder func compatNavigationBarColorScheme(_ scheme: CompatBarColorScheme?) -> some View {
        if #available(iOS 16.0, *) {
            let value: ColorScheme? = scheme == .dark ? .dark : (scheme == .light ? .light : nil)
            toolbarColorScheme(value, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder func compatScrollDisabled(_ disabled: Bool) -> some View {
        if #available(iOS 16.0, *) {
            scrollDisabled(disabled)
        } else {
            self.disabled(disabled)
        }
    }

    @ViewBuilder func compatScrollContentBackgroundHidden() -> some View {
        if #available(iOS 16.0, *) {
            scrollContentBackground(.hidden)
        } else {
            self
        }
    }

    @ViewBuilder func compatScrollDismissesKeyboardInteractively() -> some View {
        if #available(iOS 16.0, *) {
            scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }

    @ViewBuilder func compatContentTransitionOpacity() -> some View {
        if #available(iOS 16.0, *) {
            contentTransition(.opacity)
        } else {
            self
        }
    }
}

extension View {
    /// `fontWeight` on arbitrary views is iOS 16+; fall back to a body-weight font on iOS 15.
    @ViewBuilder func compatFontWeight(_ weight: Font.Weight) -> some View {
        if #available(iOS 16.0, *) {
            fontWeight(weight)
        } else {
            font(.body.weight(weight))
        }
    }
}
