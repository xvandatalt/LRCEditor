import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// iOS 14/15+ compatible photo library picker wrapping `PHPickerViewController`.
/// Requires no full photo library permission prompt.
struct PhotoLibraryPicker: UIViewControllerRepresentable {
    let onPickedData: (Data) -> Void
    let onPickedImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .compatible

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoLibraryPicker

        init(parent: PhotoLibraryPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)

            guard let provider = results.first?.itemProvider else {
                parent.onCancel()
                return
            }

            if provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                    DispatchQueue.main.async {
                        if let image = object as? UIImage {
                            self?.parent.onPickedImage(image)
                        } else {
                            self?.parent.onCancel()
                        }
                    }
                }
                return
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    DispatchQueue.main.async {
                        if let data {
                            self?.parent.onPickedData(data)
                        } else {
                            self?.parent.onCancel()
                        }
                    }
                }
                return
            }

            parent.onCancel()
        }
    }
}
