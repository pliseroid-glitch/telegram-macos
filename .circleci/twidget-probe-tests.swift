import AppKit
import LoomCore
import LoomUI
import PlatformServices
import XCTest

final class IsolatedTwidgetTests: XCTestCase {
    func testMissingDocumentKeepsAnEmptyTransparentSurfaceAndPublishesSize() {
        let view = TwidgetUnavailableRenderer(width: 0)
        XCTAssertEqual(view.view.frame.size, CGSize(width: 1, height: TwidgetUnavailableRenderer.height))
        XCTAssertEqual((view.view as? LoomView)?.backgroundToken, "clear")
        let done = expectation(description: "placeholder size")
        var types: [String] = []
        view.onParsedMessage = { message, _ in
            types.append(message["type"] as? String ?? "")
            if types == ["ready", "size"] {
                XCTAssertEqual(message["height"] as? Int, Int(TwidgetUnavailableRenderer.height))
                XCTAssertEqual(message["painted"] as? Bool, true)
                done.fulfill()
            }
        }
        view.load()
        wait(for: [done], timeout: 2)
    }

    func testBundledPlaceholderSurfaceAndBackgroundAreReused() {
        let mounted = LoomView(document: Document(nodes: [Node(kind: .spacer)]), startsSources: false)
        mounted.backgroundToken = "background"
        HTMLBubbleView.mountedScreen = LoomEmbeddedScreen(view: mounted)
        defer { HTMLBubbleView.mountedScreen = nil }
        let renderer = TwidgetUnavailableRenderer(width: 200)
        XCTAssertTrue(renderer.view === mounted)
        XCTAssertEqual(mounted.backgroundToken, "background")
    }

    func testSelectionUsesPortableChannelsAtTheAdapterBoundary() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 140, selectsTextByDefault: true))
        let adapter: TwidgetRendering = renderer
        adapter.setSelectionColor(PlatformColor(red: 0.8, green: 0.1, blue: 0.2, alpha: 0.5))
        let nativeColor = try XCTUnwrap(renderer.textSelectionColor.usingColorSpace(.sRGB))
        XCTAssertEqual(nativeColor.redComponent, 0.8, accuracy: 0.005)
        XCTAssertEqual(nativeColor.alphaComponent, 0.5, accuracy: 0.005)
        let placeholder: TwidgetRendering = TwidgetUnavailableRenderer(width: 140)
        placeholder.setSelectionColor(PlatformColor(red: 1, green: 0, blue: 0))
        XCTAssertNil(placeholder.selectedText)
    }

    func testServiceBackoffUsesTheSameClockAsItsDeadline() {
        TwidgetRemoteRendering.resetServiceBackoffForTests()
        defer { TwidgetRemoteRendering.resetServiceBackoffForTests() }
        TwidgetRemoteRendering.serviceTripped()
        XCTAssertTrue(TwidgetRemoteRendering.inServiceBackoff)
        XCTAssertEqual(TwidgetRemoteRendering.serviceBackoff, TwidgetRemoteRendering.serviceBackoffStart)
    }
}
