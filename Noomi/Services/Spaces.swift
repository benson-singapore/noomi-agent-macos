import AppKit

/// Which kind of Space is showing on a screen. macOS has no public way to ask, so this uses the
/// window server's own calls, looked up by name; if they are ever missing it simply says "unknown".
enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CurrentSpace = @convention(c) (Int32, CFString) -> Int
    private typealias SpaceType = @convention(c) (Int32, Int) -> Int32

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let connection = symbol("CGSMainConnectionID", as: MainConnection.self)
    private static let currentSpace = symbol("CGSManagedDisplayGetCurrentSpace", as: CurrentSpace.self)
    private static let spaceType = symbol("CGSSpaceGetType", as: SpaceType.self)

    /// True when the Space showing on `screen` belongs to a full-screen app; nil when it cannot be told.
    static func isFullScreen(on screen: NSScreen) -> Bool? {
        guard let connection, let currentSpace, let spaceType,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let text = CFUUIDCreateString(nil, uuid)
        else { return nil }
        let id = connection()
        let space = currentSpace(id, text)
        guard space != 0 else { return nil }
        // 0 ordinary desktop, 2 system, 4 a full-screen app.
        return spaceType(id, space) == 4
    }
}
