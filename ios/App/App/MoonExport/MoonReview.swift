import UIKit
import StoreKit

/// Aviso de Apple para calificar la app («¿Te gusta Moon?» con estrellas). La página lo pide después de
/// varios guardados que salieron bien; Apple decide si se muestra (como mucho 3 veces al año).
enum MoonReview {
    static func pedir() {
        DispatchQueue.main.async {
            let escenas = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let escena = escenas.first(where: { $0.activationState == .foregroundActive }) ?? escenas.first else { return }
            SKStoreReviewController.requestReview(in: escena)
        }
    }
}
