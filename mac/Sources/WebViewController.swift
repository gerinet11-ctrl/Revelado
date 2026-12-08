import UIKit
import WebKit
import UniformTypeIdentifiers

/// La ventana de Moon en el Mac: la misma página que en el iPhone, servida desde dentro de la app.
/// Normalmente en http://localhost:<puerto fijo>/ (MacWebServer: página «segura», micrófono y videos como en Safari);
/// si ese servidor no arranca, con la dirección propia moon://app/.
final class WebViewController: UIViewController, WKUIDelegate {
    private var webView: WKWebView!
    private let bridge = MacBridge()

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(AppFiles(), forURLScheme: "moon")
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let ucc = config.userContentController
        // La página espera las funciones de Capacitor del iPhone: aquí se dan las mismas, conectadas a MacBridge.
        ucc.addUserScript(WKUserScript(source: MacBridge.shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if ProcessInfo.processInfo.arguments.contains("-moonSelfTest") {
            ucc.addUserScript(WKUserScript(source: "window.__moonAutoTest = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        // Los mensajes «MOON…» y los errores de la página salen también en el registro de la app (para encontrar fallos).
        let espejo = "(function(){var o=console.log;console.log=function(){try{var t=[].map.call(arguments,String).join(' ');if(t.indexOf('MOON')===0)window.webkit.messageHandlers.log.postMessage(t)}catch(e){}return o.apply(console,arguments)};window.addEventListener('error',function(e){try{window.webkit.messageHandlers.log.postMessage('ERROR '+e.message+' '+(e.filename||'')+':'+(e.lineno||''))}catch(x){}});window.addEventListener('unhandledrejection',function(e){try{window.webkit.messageHandlers.log.postMessage('ERROR promesa: '+((e.reason&&(e.reason.message||e.reason.code))||e.reason))}catch(x){}});})();"
        ucc.addUserScript(WKUserScript(source: espejo, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(ConsoleLog(), name: "log")
        ucc.addScriptMessageHandler(bridge, contentWorld: .page, name: "moon")
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.uiDelegate = self
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0x13 / 255.0, green: 0x12 / 255.0, blue: 0x11 / 255.0, alpha: 1)
        wv.scrollView.backgroundColor = wv.backgroundColor
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 16.4, *) { wv.isInspectable = ProcessInfo.processInfo.arguments.contains("-moonInspect") }
        webView = wv
        // La página va debajo de la barra de título (con los tres botones de la ventana), no detrás: así no se corta abajo.
        let root = UIView()
        root.backgroundColor = wv.backgroundColor
        wv.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            wv.bottomAnchor.constraint(equalTo: root.safeAreaLayoutGuide.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        MacWebServer.shared.start { [weak self] port in
            let url = port > 0 ? "http://localhost:\(port)/index.html" : "moon://app/index.html"
            self?.webView.load(URLRequest(url: URL(string: url)!))
        }
        // Solo en las pruebas automáticas: informe del estado de la página.
        if ProcessInfo.processInfo.arguments.contains("-moonSelfTest") {
            // A los 18 s: cierra la bienvenida y abre el editor de fotos con la foto de ejemplo (para la captura).
            DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
                let js = "(function(){var m=document.getElementById('wl-modal');if(m)m.hidden=true;var f=document.getElementById('home-foto');if(f)f.click();setTimeout(function(){var s=document.getElementById('home-sample');if(s)s.click();},800);return 'ok';})()"
                self?.webView.evaluateJavaScript(js) { r, e in print("MOONMAC abrir editor: \(String(describing: r)) \(String(describing: e))") }
            }
            for delay in [6.0, 14.0, 40.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    let js = "JSON.stringify({plat: window.Capacitor && window.Capacitor.getPlatform(), origen: location.origin, segura: window.isSecureContext, micro: !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia), splash: (document.getElementById('splash')||{}).hidden, ancho: innerWidth, alto: innerHeight, errs: window.__errs || []})"
                    if let v = self?.view, let w = v.window { print("MOONMAC ventana \(w.bounds.size) · vista \(v.bounds.size) · márgenes \(v.safeAreaInsets)") }
                    self?.webView.evaluateJavaScript(js) { r, e in
                        print("MOONMAC estado de la página (\(delay) s): \(String(describing: r)) \(String(describing: e))")
                    }
                }
            }
        }
    }

    // ⌘V con fotos o videos copiados (en el Finder o en otra app). La página solo recibe «pegar» cuando hay un campo
    // de texto activo; si no, la orden sube hasta aquí: se copian los archivos a la app y se le pasan a la página.
    private static let tiposPegables = [UTType.fileURL, .image, .movie].map(\.identifier)

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) {
            let pb = UIPasteboard.general   // solo se mira qué tipos hay (no se lee el contenido)
            return pb.hasImages || pb.contains(pasteboardTypes: Self.tiposPegables, inItemSet: nil)
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let providers = UIPasteboard.general.itemProviders
        print("MOONPEGAR \(providers.count) elementos: \(providers.map { $0.registeredTypeIdentifiers })")
        let group = DispatchGroup(), lock = NSLock()
        var listos: [[String: String]] = []
        for p in providers {
            group.enter()
            Self.copiar(p) { url in
                if let url {
                    let item = ["u": "/medio/" + url.lastPathComponent, "n": url.lastPathComponent.split(separator: "-", maxSplits: 5).last.map(String.init) ?? url.lastPathComponent, "t": AppFiles.mime(for: url)]
                    lock.lock(); listos.append(item); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            print("MOONPEGAR listos: \(listos.count)")
            guard !listos.isEmpty, let data = try? JSONSerialization.data(withJSONObject: listos), let json = String(data: data, encoding: .utf8) else { return }
            self?.webView.evaluateJavaScript("window.__moonPegar && window.__moonPegar(\(json)); 0") { _, e in if let e { print("MOONPEGAR error JS: \(e)") } }
        }
    }

    /// Copia un elemento del portapapeles a la carpeta de la app (la que se sirve en /medio/). nil si no es foto ni video.
    private static func copiar(_ p: NSItemProvider, _ hecho: @escaping (URL?) -> Void) {
        func guardar(_ origen: URL, nombre: String) -> URL? {
            let ext = origen.pathExtension.lowercased()
            guard let tipo = UTType(filenameExtension: ext), tipo.conforms(to: .image) || tipo.conforms(to: .movie) || tipo.conforms(to: .audiovisualContent) else { return nil }
            let acceso = origen.startAccessingSecurityScopedResource()
            defer { if acceso { origen.stopAccessingSecurityScopedResource() } }
            let base = nombre.hasSuffix("." + ext) ? nombre : nombre + "." + ext
            guard let destino = MoonFileStore.shared.create(name: base.replacingOccurrences(of: " ", with: "_"))?.url else { return nil }
            do { try? FileManager.default.removeItem(at: destino); try FileManager.default.copyItem(at: origen, to: destino); return destino }
            catch { print("MOONPEGAR no se pudo copiar \(origen.lastPathComponent): \(error.localizedDescription)"); return nil }
        }
        // 1) Archivos copiados en el Finder: llegan como dirección del archivo (su «imagen» es solo el ícono).
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                var url = item as? URL
                if url == nil, let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                if url == nil, let s = item as? String { url = URL(string: s) }
                guard let url, url.isFileURL else { print("MOONPEGAR sin archivo: \(String(describing: error))"); hecho(nil); return }
                hecho(guardar(url, nombre: url.deletingPathExtension().lastPathComponent))
            }
            return
        }
        // 2) Fotos o videos copiados desde otra app (Fotos, Vista Previa, un navegador…).
        let tipos = p.registeredTypeIdentifiers.compactMap { UTType($0) }
        // Se prefieren formatos que la página abre directo (PNG, JPEG, HEIC); un TIFF (Vista Previa) se pasa a PNG.
        let preferidas: [UTType] = [.png, .jpeg, .heic, .webP, .gif]
        guard let tipo = tipos.first(where: { $0.conforms(to: .movie) }) ?? preferidas.first(where: { tipos.contains($0) })
                ?? tipos.first(where: { $0.conforms(to: .image) && $0 != .icns }) else { hecho(nil); return }
        if tipo.conforms(to: .image) && !preferidas.contains(tipo) {
            p.loadDataRepresentation(forTypeIdentifier: tipo.identifier) { data, error in
                guard let data, let png = UIImage(data: data)?.pngData() else { print("MOONPEGAR imagen no válida: \(String(describing: error))"); hecho(nil); return }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
                do { try png.write(to: tmp) } catch { hecho(nil); return }
                hecho(guardar(tmp, nombre: p.suggestedName ?? "pegado"))
                try? FileManager.default.removeItem(at: tmp)
            }
            return
        }
        p.loadFileRepresentation(forTypeIdentifier: tipo.identifier) { url, error in
            guard let url else { print("MOONPEGAR sin datos: \(String(describing: error))"); hecho(nil); return }
            var origen = url
            if origen.pathExtension.isEmpty, let ext = tipo.preferredFilenameExtension {   // a veces llega sin extensión
                let conExt = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
                try? FileManager.default.copyItem(at: url, to: conExt); origen = conExt
            }
            hecho(guardar(origen, nombre: p.suggestedName ?? "pegado"))
        }
    }

    // Diálogos de la página (avisos y confirmaciones) como ventanas del Mac.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Aceptar", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "Aceptar", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    // Micrófono (grabar la voz de un video): se permite a la propia página.
    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.protocol == "moon" || origin.host == "localhost" || origin.host == "127.0.0.1" ? .grant : .deny)
    }
}

/// Sirve los archivos de la página que van dentro de la app (carpeta «web»).
final class AppFiles: NSObject, WKURLSchemeHandler {
    private let root = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true)

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path.removingPercentEncoding ?? url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path), let data = try? Data(contentsOf: file) else {
            let r = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
            task.didReceive(r); task.didReceive(Data()); task.didFinish()
            return
        }
        let mime = AppFiles.mime(for: file)
        let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                headerFields: ["Content-Type": mime, "Content-Length": String(data.count), "Cache-Control": "no-cache"])!
        task.didReceive(r)
        task.didReceive(data)
        task.didFinish()
    }

    static func mime(for file: URL) -> String {
        let ext = file.pathExtension.lowercased()
        return [
            "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
            "json": "application/json", "webmanifest": "application/manifest+json", "svg": "image/svg+xml",
            "png": "image/png", "jpg": "image/jpeg", "woff2": "font/woff2", "woff": "font/woff", "ttf": "font/ttf",
            "mp4": "video/mp4", "m4v": "video/x-m4v", "mov": "video/quicktime", "webm": "video/webm",
            "m4a": "audio/mp4", "mp3": "audio/mpeg", "aac": "audio/aac", "wav": "audio/wav", "ogg": "audio/ogg", "flac": "audio/flac"
        ][ext] ?? (UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream")
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Imprime en el registro los mensajes «MOON…» y los errores de la página.
final class ConsoleLog: NSObject, WKScriptMessageHandler {
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        print("MOONMAC js: \(message.body)")
    }
}
