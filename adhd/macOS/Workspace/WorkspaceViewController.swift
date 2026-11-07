//
//  WorkspaceViewController.swift
//  adhd
//

#if os(macOS)
import AppKit
import SwiftUI

@MainActor
final class WorkspaceViewController: NSViewController {
    private let model: WorkspaceModel

    init(model: WorkspaceModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func loadView() {
        let host = NSHostingView(rootView: WorkspaceRootView(model: model))
        // The window draws edge to edge under its titlebar toolbar; the root
        // view places content itself, so SwiftUI must not inset for that band.
        host.safeAreaRegions = []
        view = host
    }
}
#endif
