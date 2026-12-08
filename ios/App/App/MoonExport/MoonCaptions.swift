import Foundation
import AVFoundation
import Speech
import NaturalLanguage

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

    /// Idiomas que se prueban con «auto»: el del aparato (si Apple lo reconoce) y, si no es el mismo idioma, español e inglés.
    static func candidates() -> [String] {
        let supported = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
        var out: [String] = []
        // Variante habitual de cada idioma cuando el aparato no dice el país (si no, «en» acababa en en-AE).
        let habitual = ["en": "en-US", "es": "es-ES", "pt": "pt-BR", "fr": "fr-FR", "de": "de-DE", "it": "it-IT", "zh": "zh-CN", "ar": "ar-SA", "nl": "nl-NL"]
        let region = (Locale.current as NSLocale).countryCode ?? ""   // vale también en iOS 15
        for pref in Locale.preferredLanguages.prefix(2) {
            let id = pref.replacingOccurrences(of: "_", with: "-")
            guard let lang = id.split(separator: "-").first.map(String.init) else { continue }
            if supported.contains(id) { out.append(id) }
            else if supported.contains("\(lang)-\(region)") { out.append("\(lang)-\(region)") }
            else if let h = habitual[lang], supported.contains(h) { out.append(h) }
            else if let alt = supported.sorted().first(where: { $0.hasPrefix(lang + "-") }) { out.append(alt) }
        }
        for d in ["es-ES", "en-US"] where !out.contains(where: { $0.hasPrefix(String(d.prefix(2))) }) && supported.contains(d) { out.append(d) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Elige el idioma escuchando los primeros segundos con cada candidato: gana el que reconoce con más seguridad.
    static func detect(_ asset: AVURLAsset, start: Double, end: Double) async throws -> String {
        let cands = candidates()
        guard cands.count > 1, end - start > 1 else { return cands.first ?? "es-ES" }
        let audio = try await extractAudio(asset, from: start, length: min(15, end - start))
        defer { try? FileManager.default.removeItem(at: audio) }
        var best = (cands[0], -1.0)
        for c in cands {
            guard let rec = SFSpeechRecognizer(locale: Locale(identifier: c)), rec.isAvailable else { continue }
            let ws = (try? await recognize(audio, rec)) ?? []
            let conf = ws.compactMap { $0["c"] as? Double }
            let seguridad = conf.reduce(0, +) / Double(max(1, conf.count))
            // La «seguridad» del reconocedor sola engaña (en español, una voz inglesa también sale con 0,95). Se mira
            // además si el texto que sacó parece de verdad de ese idioma: con el idioma equivocado sale una mezcla.
            let texto = ws.compactMap { $0["w"] as? String }.joined(separator: " ")
            let nl = NLLanguageRecognizer(); nl.processString(texto)
            let lang = String(c.prefix(2))
            let parece = nl.languageHypotheses(withMaximum: 6).first(where: { $0.key.rawValue.hasPrefix(lang) })?.value ?? 0
            let score = ws.count < 2 ? 0 : seguridad * (0.35 + 0.65 * parece) + min(0.05, Double(ws.count) * 0.002)
            print("MOONSUBS idioma \(c): \(ws.count) palabras, seguridad \(String(format: "%.2f", seguridad)), parece \(lang) \(String(format: "%.2f", parece)) → \(String(format: "%.2f", score)) «\(texto.prefix(60))»")
            if score > best.1 + 0.02 || (best.1 < 0 && score >= 0) { best = (c, score) }   // a igualdad gana el del aparato (va primero)
        }
        return best.0
    }

    /// Palabras de [start, end] segundos del archivo. Tiempos relativos a `start`.
    /// `locale` puede ser «auto»: entonces se elige solo. Devuelve [["t": inicio, "d": duración, "w": palabra]] y el idioma usado.
    static func transcribe(path: String, start: Double, end: Double, locale requested: String) async throws -> (words: [[String: Any]], onDevice: Bool, locale: String) {
        guard await authorize() else { throw Failure.denied }
        let asset0 = AVURLAsset(url: URL(fileURLWithPath: path))
        if try await asset0.loadTracks(withMediaType: .audio).isEmpty { return ([], true, requested == "auto" ? (candidates().first ?? "es-ES") : requested) }
        let dur0 = try await asset0.load(.duration).seconds
        var locale = requested
        if requested == "auto" { locale = try await detect(asset0, start: max(0, start), end: min(end, dur0)) }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)) else { throw Failure.unavailable("No hay reconocimiento de voz para «\(locale)»") }
        guard rec.isAvailable else { throw Failure.unavailable("El reconocimiento de voz no está disponible ahora mismo") }
        let onDevice = rec.supportsOnDeviceRecognition
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let dur = try await asset.load(.duration).seconds
        let a = max(0, start), b = min(end, dur)
        guard b - a > 0.2 else { return ([], onDevice, locale) }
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
        return (words, onDevice, locale)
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
        req.contextualStrings = ["Moon", "Moon Edit"]   // el nombre de la app (si no, «Moon» sale como «modo»)
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if #available(iOS 16.0, macOS 13.0, *) { req.addsPunctuation = true }
        final class Once { var done = false; var task: SFSpeechRecognitionTask? }
        let once = Once()
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<[[String: Any]], Error>) in
            once.task = rec.recognitionTask(with: req) { res, err in
                if once.done { return }
                if let res, res.isFinal {
                    once.done = true
                    c.resume(returning: res.bestTranscription.segments.map { ["t": $0.timestamp, "d": $0.duration, "w": $0.substring, "c": Double($0.confidence)] })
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
