import UIKit

/// App de Mac de Moon (Mac Catalyst). La interfaz es la misma página que usa el iPhone (web/index.html),
/// mostrada en una ventana; el guardado de video usa el mismo motor nativo (MoonExport).
@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        setvbuf(stdout, nil, _IOLBF, 0)   // el registro se escribe línea a línea (para las pruebas)
        // Calienta la gráfica en segundo plano: así el primer guardado de video no espera a que se prepare.
        DispatchQueue.global(qos: .utility).async { _ = try? MoonRenderer.shared() }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    // Al cerrar la ventana se cierra la app, como en la mayoría de editores de una sola ventana.
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {}
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        #if targetEnvironment(macCatalyst)
        // Ventana que se puede agrandar; el diseño de escritorio de la página aparece a partir de 861 px de ancho.
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 960, height: 640)
        windowScene.sizeRestrictions?.maximumSize = CGSize(width: 10000, height: 10000)
        if let titlebar = windowScene.titlebar {
            titlebar.titleVisibility = .hidden
            titlebar.toolbar = nil
        }
        windowScene.title = "Moon"
        #endif
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = WebViewController()
        window.makeKeyAndVisible()
        self.window = window
        #if targetEnvironment(macCatalyst)
        // Tamaño inicial cómodo para editar (solo la primera vez; luego el Mac recuerda el que deje la persona).
        if #available(iOS 16.0, *) {
            let screen = windowScene.screen.bounds
            let w = min(1440, screen.width * 0.85), h = min(920, screen.height * 0.85)
            let frame = CGRect(x: (screen.width - w) / 2, y: (screen.height - h) / 2, width: w, height: h)
            windowScene.requestGeometryUpdate(.Mac(systemFrame: frame)) { _ in }
        }
        #endif
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        #if targetEnvironment(macCatalyst)
        // Al cerrar la única ventana, la app termina.
        exit(0)
        #endif
    }
}
