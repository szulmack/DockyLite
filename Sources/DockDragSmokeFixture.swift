import AppKit

// Supplies window coordinates and an actual pasteboard to the same AppKit
// destination callbacks used by pointer drags, without moving the user's mouse.
final class DockDragSmokeFixture: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingSource: Any?
    let draggingSourceOperationMask: NSDragOperation
    let draggedImageLocation: NSPoint
    let draggedImage: NSImage? = nil
    let draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(surface: NSView, point: NSPoint, source: TileView? = nil, appURL: URL? = nil) {
        draggingDestinationWindow = surface.window
        draggingLocation = surface.convert(point, to: nil)
        draggedImageLocation = draggingLocation
        draggingSource = source
        draggingSourceOperationMask = source == nil ? .copy : .move
        super.init()
        if let item = source?.dragItem, let data = try? JSONEncoder().encode(item) {
            draggingPasteboard.setData(data, forType: TileView.dragType)
        } else if let url = appURL {
            draggingPasteboard.setString(url.absoluteString, forType: .fileURL)
        }
    }

    deinit { draggingPasteboard.releaseGlobally() }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
