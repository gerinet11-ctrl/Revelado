import Foundation
import AVFoundation
import Speech

/// Subtítulos automáticos: pasa a texto lo que se dice en un tramo de un video o audio, con el momento de cada palabra.
/// Usa el reconocimiento de voz de Apple; si el aparato puede hacerlo sin internet, se hace en el propio aparato.
/// Se comparte entre la app de iPhone (MoonExportPlugin) y la de Mac (MacBridge).
enum MoonCaptions {
    enum Failure: Error { case denied, unavailable(String), failed(String) }

    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    /// Palabras de [start, end] segundos del archivo. Tiempos relativos a `start`.
    /// Devuelve [["t": inicio, "d": duración, "w": palabra]].
    static func transcribe(path: String, start: Double, end: Double, locale: String) async throws -> (words: [[String: Any]], onDevice: Bool) {
        guard await authorize() else { throw Failure.denied }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)) else { throw Failure.unavailable("No hay reconocimiento de voz para «\(locale)»") }
        guard rec.isAvailable else { throw Failure.unavailable("El reconocimiento de voz no está disponible ahora mismo") }
        let onDevice = rec.supportsOnDeviceRecognition
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        if try await asset.loadTracks(withMediaType: .audio).isEmpty { return ([], onDevice) }   // el clip no tiene sonido
        let dur = try await asset.load(.duration).seconds
        let a = max(0, start), b = min(end, dur)
        guard b - a > 0.2 else { return ([], onDevice) }
        var words: [[String: Any]] = []
        // Por tramos de 50 s: sin internet no hay límite, pero por internet Apple acepta como mucho un minuto.
        var t = a
        while t < b - 0.2 {
            let piece = min(50, b - t)
            let audio = try await extractAudio(asset, from: t, length: piece)
            defer { try? FileManager.default.removeItem(at: audio) }
            for w in try await recognize(audio, rec) {
                words.append(["t": (w["t"] as! Double) + (t - a), "d": w["d"]!, "w": w["w"]!])
            }
            t += piece
        }
        return (words, onDevice)
    }

    private static func extractAudio(_ asset: AVURLAsset, from: Double, length: Double) async throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("subt-\(UUID().uuidString).m4a")
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.failed("No se pudo leer el audio") }
        ex.outputURL = out
        ex.outputFileType = .m4a
        ex.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600))
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in ex.exportAsynchronously { c.resume() } }
        guard ex.status == .completed else { throw Failure.failed(ex.error?.localizedDescription ?? "No se pudo leer el audio") }
        return out
    }

    private static func recognize(_ url: URL, _ rec: SFSpeechRecognizer) async throws -> [[String: Any]] {
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if #available(iOS 16.0, macOS 13.0, *) { req.addsPunctuation = true }
        final class Once { var done = false; var task: SFSpeechRecognitionTask? }
        let once = Once()
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<[[String: Any]], Error>) in
            once.task = rec.recognitionTask(with: req) { res, err in
                if once.done { return }
                if let res, res.isFinal {
                    once.done = true
                    c.resume(returning: res.bestTranscription.segments.map { ["t": $0.timestamp, "d": $0.duration, "w": $0.substring] })
                } else if let err {
                    once.done = true
                    let ns = err as NSError
                    // «No se detectó voz» no es un error: el tramo simplemente no tiene palabras
                    if ns.code == 1110 || ns.code == 203 || ns.localizedDescription.lowercased().contains("no speech") { c.resume(returning: []) }
                    else { c.resume(throwing: Failure.failed(ns.localizedDescription)) }
                }
            }
        }
    }

    /// Para responder a la página: el error como (mensaje, código).
    static func describe(_ e: Error) -> (String, String) {
        switch e {
        case Failure.denied: return ("Moon no tiene permiso para el reconocimiento de voz", "denied")
        case Failure.unavailable(let m): return (m, "unavailable")
        case Failure.failed(let m): return (m, "failed")
        default: return (e.localizedDescription, "failed")
        }
    }
}
