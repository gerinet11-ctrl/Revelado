import Foundation
import WebKit
import Photos
import AVFoundation

/// Puente entre la página y el Mac. Ofrece lo mismo que los complementos del iPhone (MoonSave y MoonExport),
/// con los mismos nombres y respuestas, para que la página funcione igual sin cambiar nada.
final class MacBridge: NSObject, WKScriptMessageHandlerWithReply {

    /// Lo que la página encuentra como «Capacitor» en el Mac.
    static let shim = """
    (function () {
      var call = function (plugin, method, opts) {
        return window.webkit.messageHandlers.moon.postMessage({ plugin: plugin, method: method, opts: opts || {} }).then(function (r) {
          if (r && r.__error) { var e = new Error(r.message || "Error"); e.code = r.code; e.message = r.message; throw e; }
          return r || {};
        });
      };
      window.__moonMac = true;
      window.Capacitor = {
        isNativePlatform: function () { return true; },
        getPlatform: function () { return "ios"; },
        isPluginAvailable: function () { return true; },
        nativePromise: call,
        Plugins: {}
      };
    })();
    """

    typealias Reply = (Any?, String?) -> Void

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping Reply) {
        guard let body = message.body as? [String: Any], let plugin = body["plugin"] as? String, let method = body["method"] as? String else {
            replyHandler(["__error": true, "message": "Llamada no válida", "code": "failed"], nil)
            return
        }
        let opts = body["opts"] as? [String: Any] ?? [:]
        let call = Call(opts: opts, reply: replyHandler)
        switch plugin {
        case "MoonExport": exportPlugin(method, call)
        case "MoonSave": savePlugin(method, call)
        case "MoonVoice": voicePlugin(method, call)
        case "WebView" where method == "getServerBasePath":
            call.resolve(["path": Bundle.main.resourceURL!.appendingPathComponent("web").path])
        default:
            call.reject("No disponible en el Mac: \(plugin).\(method)", "unimplemented")
        }
    }

    /// Una llamada de la página: se responde una sola vez, siempre en el hilo principal.
    final class Call {
        let opts: [String: Any]
        private var reply: Reply?
        init(opts: [String: Any], reply: @escaping Reply) { self.opts = opts; self.reply = reply }
        func string(_ k: String) -> String? { opts[k] as? String }
        func bool(_ k: String) -> Bool? { opts[k] as? Bool }
        func resolve(_ data: [String: Any] = [:]) { send(data) }
        func reject(_ message: String, _ code: String) { send(["__error": true, "message": message, "code": code]) }
        private func send(_ v: [String: Any]) {
            DispatchQueue.main.async {
                guard let r = self.reply else { return }
                self.reply = nil
                r(v, nil)
            }
        }
    }

    // MARK: - MoonExport (guardado de video con el motor nativo)

    private let io = DispatchQueue(label: "moon.mac.export.io")
    private var handles: [String: FileHandle] = [:]
    private var exporter: MoonExporter?
    private var fraction: Double = 0

    private func exportPlugin(_ method: String, _ call: Call) {
        switch method {
        case "ping":
            call.resolve(["ok": true])
        case "uploadInfo":
            io.async {
                do {
                    let port = try MoonUploadServer.shared.start()
                    call.resolve(["port": Int(port), "token": MoonUploadServer.shared.token])
                } catch { call.reject(error.localizedDescription, "failed") }
            }
        case "beginFile":
            let name = call.string("name") ?? "archivo"
            io.async {
                guard let f = MoonFileStore.shared.create(name: name) else { call.reject("No se pudo crear el archivo", "failed"); return }
                call.resolve(["id": f.id, "path": f.url.path])
            }
        case "appendFile":
            guard let id = call.string("id"), let text = call.string("data") else { call.reject("Faltan datos", "failed"); return }
            io.async {
                guard let url = MoonFileStore.shared.url(id), let data = Data(base64Encoded: text) else { call.reject("Trozo no válido", "failed"); return }
                if self.handles[id] == nil { self.handles[id] = try? FileHandle(forWritingTo: url) }
                guard let h = self.handles[id] else { call.reject("No se pudo abrir el archivo", "failed"); return }
                h.write(data)
                call.resolve()
            }
        case "endFile":
            guard let id = call.string("id") else { call.reject("Falta el identificador", "failed"); return }
            io.async {
                try? self.handles[id]?.close()
                self.handles[id] = nil
                guard let url = MoonFileStore.shared.url(id) else { call.reject("Archivo desconocido", "failed"); return }
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                call.resolve(["path": url.path, "size": size])
            }
        case "has":
            let list = call.opts["paths"] as? [String] ?? []
            call.resolve(["missing": list.filter { !FileManager.default.fileExists(atPath: $0) }])
        case "progress":
            call.resolve(["fraction": fraction])
        case "cancel":
            exporter?.cancel()
            call.resolve()
        case "clean":
            try? FileManager.default.removeItem(at: MoonFileStore.shared.folder)
            call.resolve()
        case "selfTestVideo":
            io.async {
                do { call.resolve(["path": try MoonExporter.makeTestVideo(seconds: 3).path]) }
                catch { call.reject(error.localizedDescription, "failed") }
            }
        case "pedirResena":
            MoonReview.pedir()
            call.resolve()
        case "export":
            export(call)
        case "transcribe":
            guard let path = call.string("path") else { call.reject("Falta el archivo", "failed"); return }
            let start = call.opts["start"] as? Double ?? 0, end = call.opts["end"] as? Double ?? 1e9
            let locale = call.string("locale") ?? "auto"
            Task {
                do {
                    let r = try await MoonCaptions.transcribe(path: path, start: start, end: end, locale: locale)
                    call.resolve(["words": r.words, "onDevice": r.onDevice, "locale": r.locale])
                } catch {
                    let (m, c) = MoonCaptions.describe(error)
                    call.reject(m, c)
                }
            }
        default:
            call.reject("Método desconocido: \(method)", "unimplemented")
        }
    }

    private func export(_ call: Call) {
        guard let text = call.string("project"), let data = text.data(using: .utf8) else { call.reject("Falta el proyecto", "failed"); return }
        let project: MoonProject
        do { project = try JSONDecoder().decode(MoonProject.self, from: data) }
        catch { call.reject("Proyecto no válido: \(error.localizedDescription)", "failed"); return }
        let save = call.bool("save") ?? true
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("moon-\(UUID().uuidString).mp4")
        let ex = MoonExporter(project: project)
        exporter = ex
        fraction = 0
        let started = Date()
        print("MOONMAC export pedido: \(project.clips.count) clip(s)")
        Task {
            do {
                if save {
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard status == .authorized || status == .limited else { call.reject("Sin permiso para guardar en Fotos", "denied"); return }
                }
                try await ex.export(to: out) { self.fraction = $0 }
                if save {
                    try await PHPhotoLibrary.shared().performChanges {
                        _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: out)
                    }
                    try? FileManager.default.removeItem(at: out)
                }
                self.exporter = nil
                call.resolve(["saved": save, "path": out.path, "seconds": Date().timeIntervalSince(started)])
            } catch let e as MoonError {
                self.exporter = nil
                switch e {
                case .cancelled: call.reject("Guardado cancelado", "cancelled")
                case .missing(let f): call.reject("Falta un archivo: \(f)", "missing")
                case .bad(let m): call.reject(m, "failed")
                }
            } catch {
                self.exporter = nil
                call.reject(error.localizedDescription, "failed")
            }
        }
    }

    // MARK: - MoonVoice (grabar la voz con el micrófono del Mac; la página la recibe en /grabacion/…)

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    static let voiceFolder = FileManager.default.temporaryDirectory.appendingPathComponent("moon-voz", isDirectory: true)

    private func voicePlugin(_ method: String, _ call: Call) {
        switch method {
        case "start":
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    guard ok else { call.reject("Sin permiso para el micrófono", "denied"); return }
                    try? FileManager.default.createDirectory(at: Self.voiceFolder, withIntermediateDirectories: true)
                    let url = Self.voiceFolder.appendingPathComponent("voz-\(UUID().uuidString).m4a")
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                        AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                    ]
                    // Justo después de dar el permiso el micrófono puede no estar listo: se reintenta unas veces.
                    func intento(_ n: Int) {
                        do {
                            let r = try AVAudioRecorder(url: url, settings: settings)
                            if r.record() {
                                self.recorder = r
                                self.recordingURL = url
                                print("MOONMAC voz: grabando (intento \(n))")
                                // Por si la página no llega a pedir que pare: como mucho 10 minutos.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self, weak r] in
                                    if let r, self?.recorder === r { r.stop(); print("MOONMAC voz: parada a los 10 min") }
                                }
                                call.resolve()
                                return
                            }
                        } catch {
                            print("MOONMAC voz: error \(error.localizedDescription)")
                        }
                        try? FileManager.default.removeItem(at: url)
                        if n < 5 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { intento(n + 1) } }
                        else { call.reject("No se pudo empezar a grabar", "failed") }
                    }
                    intento(1)
                }
            }
        case "stop":
            DispatchQueue.main.async {
                self.recorder?.stop()
                self.recorder = nil
                print("MOONMAC voz: parada")
                guard let url = self.recordingURL else { call.reject("No había grabación", "failed"); return }
                self.recordingURL = nil
                let port = MacWebServer.shared.port
                call.resolve(["url": "http://localhost:\(port)/grabacion/\(url.lastPathComponent)"])
            }
        default:
            call.reject("Método desconocido: \(method)", "unimplemented")
        }
    }

    // MARK: - MoonSave (guardar en Fotos un archivo enviado por trozos)

    private var saveFiles: [String: URL] = [:]
    private var saveHandles: [String: FileHandle] = [:]
    private let saveQueue = DispatchQueue(label: "moon.mac.save")

    private func savePlugin(_ method: String, _ call: Call) {
        switch method {
        case "begin":
            let name = call.string("name") ?? "moon"
            let ext = (name as NSString).pathExtension
            let id = UUID().uuidString
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("moon-\(id).\(ext.isEmpty ? "bin" : ext)")
            saveQueue.async {
                FileManager.default.createFile(atPath: url.path, contents: nil)
                guard let h = try? FileHandle(forWritingTo: url) else { call.reject("No se pudo crear el archivo temporal", "failed"); return }
                self.saveFiles[id] = url
                self.saveHandles[id] = h
                call.resolve(["id": id])
            }
        case "append":
            guard let id = call.string("id"), let text = call.string("data") else { call.reject("Faltan datos", "failed"); return }
            saveQueue.async {
                guard let h = self.saveHandles[id], let data = Data(base64Encoded: text) else { call.reject("Trozo no válido", "failed"); return }
                h.write(data)
                call.resolve()
            }
        case "finish":
            guard let id = call.string("id") else { call.reject("Falta el identificador", "failed"); return }
            let isVideo = (call.string("kind") ?? "image") == "video"
            saveQueue.async {
                guard let url = self.saveFiles[id] else { call.reject("Archivo desconocido", "failed"); return }
                try? self.saveHandles[id]?.close()
                self.saveHandles[id] = nil
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                    guard status == .authorized || status == .limited else {
                        self.removeSave(id)
                        call.reject("Sin permiso para guardar en Fotos", "denied")
                        return
                    }
                    PHPhotoLibrary.shared().performChanges({
                        if isVideo { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                        else { _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }
                    }, completionHandler: { saved, error in
                        self.removeSave(id)
                        if saved { call.resolve() } else { call.reject(error?.localizedDescription ?? "No se pudo guardar en Fotos", "failed") }
                    })
                }
            }
        case "cancel":
            if let id = call.string("id") {
                saveQueue.async { try? self.saveHandles[id]?.close(); self.saveHandles[id] = nil }
                removeSave(id)
            }
            call.resolve()
        default:
            call.reject("Método desconocido: \(method)", "unimplemented")
        }
    }

    private func removeSave(_ id: String) {
        saveQueue.async {
            if let url = self.saveFiles[id] { try? FileManager.default.removeItem(at: url) }
            self.saveFiles[id] = nil
        }
    }
}
