import UIKit

final class IconPhotoPickerPresenter: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    static let shared = IconPhotoPickerPresenter()
    private var completion: ((UIImage?) -> Void)?

    func present(completion: @escaping (UIImage?) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
            ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { completion(nil); return }
        self.completion = completion
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.photoLibrary) ? .photoLibrary : .savedPhotosAlbum
        picker.allowsEditing = true
        picker.delegate = self
        top.present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true) { [weak self] in
            let callback = self?.completion
            self?.completion = nil
            callback?(image)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { [weak self] in
            let callback = self?.completion
            self?.completion = nil
            callback?(nil)
        }
    }
}
