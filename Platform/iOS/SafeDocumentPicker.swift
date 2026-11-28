//
// Copyright © 2026 osy. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

#if canImport(UIKit)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
private final class SafePickerHostViewController: UIViewController {
    @available(iOS 27.1, tvOS 27.1, visionOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
        .disabled
    }
}

/// Presents `UIDocumentPickerViewController` modally with `.fullScreen` from a dedicated
/// top-level `UIWindow` on the active `UIWindowScene`.
///
/// On iOS 27 / iPhone Duo:
/// 1. Embedding `UIDocumentPickerViewController` directly in `UIViewControllerRepresentable`
///    fails to connect `DOCRemoteViewController` (rendering a blank view with only the tab bar).
/// 2. Presenting `.fileImporter` or `.fullScreenCover` from inside `NavigationSplitView`
///    (`UIArrangementViewController`) or nested sheets scopes/clips the presentation to a
///    split column (~480pt) and conflicts with the vertical bar.
/// Presenting via `UIViewController.present(_:animated:)` on a dedicated top-level `UIWindow`
/// with `preferredVerticalBarBehavior = .disabled` ensures true full-screen rendering.
@MainActor
final class SafeDocumentPickerPresenter: NSObject, ObservableObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private var overlayWindow: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private var onDismissBinding: (() -> Void)?
    private var onPickCallback: ((Result<[URL], Error>) -> Void)?
    private var isPresenting = false

    func present(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onDismiss: @escaping () -> Void,
        onPick: @escaping (Result<[URL], Error>) -> Void
    ) {
        guard !isPresenting else { return }
        guard let windowScene = Self.activeWindowScene() else {
            onDismiss()
            return
        }

        isPresenting = true
        self.onDismissBinding = onDismiss
        self.onPickCallback = onPick
        self.previousKeyWindow = windowScene.windows.first(where: \.isKeyWindow)

        let hostVC = SafePickerHostViewController()
        hostVC.view.backgroundColor = .clear

        let window = UIWindow(windowScene: windowScene)
        window.frame = windowScene.coordinateSpace.bounds
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.rootViewController = hostVC
        window.makeKeyAndVisible()
        self.overlayWindow = window

        let types = allowedContentTypes.isEmpty ? [.item] : allowedContentTypes
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.modalPresentationStyle = .fullScreen
        picker.view.backgroundColor = .systemBackground
        picker.delegate = self
        picker.presentationController?.delegate = self

        DispatchQueue.main.async { [weak self, weak hostVC] in
            guard let self = self, let hostVC = hostVC, self.isPresenting else { return }
            hostVC.present(picker, animated: true)
        }
    }

    func dismissIfNeeded() {
        guard isPresenting else { return }
        tearDown(pickedURLs: nil)
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            self.tearDown(pickedURLs: urls)
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            self.tearDown(pickedURLs: nil)
        }
    }

    nonisolated func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        Task { @MainActor in
            self.tearDown(pickedURLs: nil)
        }
    }

    private func tearDown(pickedURLs: [URL]?) {
        guard isPresenting else { return }
        isPresenting = false

        let dismissBinding = self.onDismissBinding
        let pickCallback = self.onPickCallback
        self.onDismissBinding = nil
        self.onPickCallback = nil

        let finishCleanup = { [weak self] in
            guard let self = self else { return }
            self.overlayWindow?.isHidden = true
            self.overlayWindow?.rootViewController = nil
            self.overlayWindow = nil
            self.previousKeyWindow?.makeKey()
            self.previousKeyWindow = nil
            dismissBinding?()
            if let urls = pickedURLs {
                pickCallback?(.success(urls))
            }
        }

        if let hostVC = overlayWindow?.rootViewController,
           let presented = hostVC.presentedViewController {
            if let coordinator = presented.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    finishCleanup()
                }
            } else if !presented.isBeingDismissed {
                hostVC.dismiss(animated: true) {
                    finishCleanup()
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    finishCleanup()
                }
            }
        } else {
            finishCleanup()
        }
    }

    private static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active
        }
        return scenes.first(where: { $0.activationState == .foregroundInactive }) ?? scenes.first
    }
}

private struct SafeFileImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let allowedContentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: (Result<[URL], Error>) -> Void

    @StateObject private var presenter = SafeDocumentPickerPresenter()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { newValue in
                if newValue {
                    presenter.present(
                        allowedContentTypes: allowedContentTypes,
                        allowsMultipleSelection: allowsMultipleSelection,
                        onDismiss: { isPresented = false },
                        onPick: onPick
                    )
                } else {
                    presenter.dismissIfNeeded()
                }
            }
            .onDisappear {
                presenter.dismissIfNeeded()
            }
    }
}

extension View {
    func safeFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onCompletion: @escaping (Result<[URL], Error>) -> Void
    ) -> some View {
        modifier(
            SafeFileImporterModifier(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                onPick: onCompletion
            )
        )
    }

    func safeFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        onCompletion: @escaping (Result<URL, Error>) -> Void
    ) -> some View {
        modifier(
            SafeFileImporterModifier(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: false,
                onPick: { result in
                    switch result {
                    case .success(let urls):
                        if let first = urls.first {
                            onCompletion(.success(first))
                        }
                    case .failure(let error):
                        onCompletion(.failure(error))
                    }
                }
            )
        )
    }
}
#endif
