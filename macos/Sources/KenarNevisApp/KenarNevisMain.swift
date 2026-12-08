import AppKit
import KenarNevisKit

@main
struct KenarNevisExecutable {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppCoordinator()
        app.delegate = delegate
        app.run()
    }
}
