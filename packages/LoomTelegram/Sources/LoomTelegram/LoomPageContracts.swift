import Foundation
import LoomCore

public protocol LoomControllerAttachmentKey { associatedtype Value: AnyObject }
public protocol LoomPageFocusing: AnyObject { func firstResponder() -> LoomFocusTarget? }
public protocol HostedPage: AnyObject { var pageHost: LoomHost { get } }

public protocol PageStripSource: AnyObject {
    func pageIdentifier(for object: Any) -> String
    func pageFrame(for object: Any) -> CGRect
    func makePage(for identifier: String) -> HostedPage
    func prepare(_ page: HostedPage, for object: Any)
    func pageTransitionBegan()
    func pageSelectionChanged(to index: Int)
    func pageTransitionEnded()
}
