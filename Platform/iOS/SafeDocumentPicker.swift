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

/// Reusable `UIDocumentPickerViewController` wrapper using full-screen presentation
/// to work around the iOS 27 / iPhone Duo blank `.fileImporter` sheet bug when
/// presented from nested sheets or `NavigationSplitView` columns.
struct SafeDocumentPicker: UIViewControllerRepresentable {
    let allowedContentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: (Result<[URL], Error>) -> Void

    @Environment(\.presentationMode) private var presentationMode

    init(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onPick: @escaping (Result<[URL], Error>) -> Void
    ) {
        self.allowedContentTypes = allowedContentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onPick = onPick
    }

    init(
        allowedContentTypes: [UTType],
        onPickSingle: @escaping (Result<URL, Error>) -> Void
    ) {
        self.allowedContentTypes = allowedContentTypes
        self.allowsMultipleSelection = false
        self.onPick = { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    onPickSingle(.success(first))
                }
            case .failure(let error):
                onPickSingle(.failure(error))
            }
        }
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types = allowedContentTypes.isEmpty ? [.item] : allowedContentTypes
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.modalPresentationStyle = .fullScreen
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        uiViewController.allowsMultipleSelection = allowsMultipleSelection
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: SafeDocumentPicker

        init(_ parent: SafeDocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.presentationMode.wrappedValue.dismiss()
            DispatchQueue.main.async {
                self.parent.onPick(.success(urls))
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}
#endif
