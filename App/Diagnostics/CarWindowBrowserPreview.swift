#if DEBUG
import SwiftUI

/// Hosts the same browser controller in a normal iPhone scene for UI tests.
struct CarWindowBrowserPreview: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CarWindowBrowserController {
        CarWindowBrowserController()
    }

    func updateUIViewController(_ controller: CarWindowBrowserController, context: Context) {}

    static func dismantleUIViewController(_ controller: CarWindowBrowserController, coordinator: ()) {
        controller.resetForInactivity()
    }
}
#endif
