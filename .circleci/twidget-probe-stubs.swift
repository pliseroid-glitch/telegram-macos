import AppKit
import LoomCore
import LoomUI
import PlatformServices

enum WidgetSandbox { typealias PlatformView = NSView }
typealias WidgetResizeAnchor = Int
typealias WidgetAssetResolver = (String) -> String?
protocol Renderer: AnyObject {
    var view: NSView { get }
    var onMessage: ((String) -> Void)? { get set }
    var onDiag: ((String, String) -> Void)? { get set }
    func load()
    func send(_ json: String)
    func setTheme(_ theme: String)
    func evaluate(_ script: String, completion: @escaping (String?) -> Void)
    func destroy()
}
protocol ParsedMessageRenderer: AnyObject {
    var onParsedMessage: (([String: Any], [String: String]) -> Void)? { get set }
}
struct LoomEmbeddedScreen { let view: LoomView }
enum HTMLBubbleView {
    static let placeholderHeight: CGFloat = 40
    static var mountedScreen: LoomEmbeddedScreen?
    static func makeScreen(frame: CGRect, placeholder: Bool) -> LoomEmbeddedScreen? { mountedScreen }
}
struct HTMLBubbleAppearance {}
final class HTMLBubbleState {
    func prepareRemoteTwidget(appearance: HTMLBubbleAppearance, width: CGFloat) -> Bool { false }
    func dropRemotePrepared() {}
}
enum MainTimeMeter { static var onServiceTrip: (() -> Void)? }
struct WidgetPool {
    static let shared = WidgetPool()
    func drain() {}
    func setNeedsUpdate() {}
}
typealias EnginePool = WidgetPool
typealias ValidatorPool = WidgetPool
typealias WidgetFeed = WidgetPool
struct Filter { let flatMatrix: [Double] = [] }
struct Presentation { let contentFilter = Filter() }
let presentation = Presentation()
enum HTMLTwidgetSnapshot {
    static func capture(_ view: NSView) -> (snapshot: AnyObject, bytes: Int)? { nil }
}
final class RemoteWidgetRenderer {
    static var isAvailable = false
    static func dropWarmConnection() {}
    static func prewarm(width: CGFloat) {}
    var preparesOffscreen = false
    var keepsTilesWhileHidden = false
    var resizeAnchor: WidgetResizeAnchor?
    var selectedText: String?
    var onTextSelectionChange: ((Bool) -> Void)?
    var textSelectionColor = NSColor.clear
    var colorMatrix: [Double]?
    var framesShown = 0
    init?(theme: String, width: CGFloat, selectsTextByDefault: Bool) {}
    func setVisible(_ visible: Bool) {}
    func clearTextSelection() {}
    func containsHorizontalScrollRegion(at point: CGPoint) -> Bool { false }
    func snapshot() -> NSView? { nil }
}

