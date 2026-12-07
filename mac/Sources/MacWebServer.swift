import Foundation
import Network

/// Sirve la página de Moon en http://localhost:<puerto fijo>/ solo dentro del propio Mac.
/// Con esa dirección el navegador interno trata la página como «segura»: así funcionan el micrófono (grabar la voz)
/// y los videos igual que en Safari. El puerto es fijo para que la página conserve sus proyectos guardados.
final class MacWebServer {
    static let shared = MacWebServer()
    static let ports: [UInt16] = Array(47831...47840)

    private let root = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true).standardizedFileURL
    private let queue = DispatchQueue(label: "moon.mac.web")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    /// Arranca en el primer puerto libre de la lista y avisa con el puerto (0 si no se pudo).
    func start(_ done: @escaping (UInt16) -> Void) {
        tryPort(0, done)
    }

    private func tryPort(_ i: Int, _ done: @escaping (UInt16) -> Void) {
        guard i < Self.ports.count, let p = NWEndpoint.Port(rawValue: Self.ports[i]) else { done(0); return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: p)
        guard let l = try? NWListener(using: params) else { tryPort(i + 1, done); return }
        var answered = false
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.stateUpdateHandler = { [weak self] st in
            switch st {
            case .ready:
                guard !answered else { return }
                answered = true
                self?.listener = l
                self?.port = Self.ports[i]
                print("MOONMAC página en http://localhost:\(Self.ports[i])/")
                DispatchQueue.main.async { done(Self.ports[i]) }
            case .failed:
                l.cancel()
                guard !answered else { return }
                answered = true
                self?.queue.async { self?.tryPort(i + 1, done) }
            default: break
            }
        }
        l.start(queue: queue)
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        var buffer = Data()
        func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
                guard let self else { c.cancel(); return }
                if let data { buffer.append(data) }
                if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                    self.respond(c, head)
                } else if done || error != nil || buffer.count > 64 * 1024 {
                    c.cancel()
                } else {
                    receive()
                }
            }
        }
        receive()
    }

    private func respond(_ c: NWConnection, _ head: String) {
        let first = head.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
        let parts = first.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else { send(c, 405, "text/plain", Data("No permitido".utf8), head: false); return }
        var path = String(parts[1])
        if let q = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<q]) }
        path = path.removingPercentEncoding ?? path
        if path.isEmpty || path == "/" { path = "/index.html" }
        // Videos y audios que la página pasó a la app (/medio/) y grabaciones de voz (/grabacion/): se entregan por partes
        for (prefix, dir) in [("/medio/", MoonFileStore.shared.folder), ("/grabacion/", MacBridge.voiceFolder)] where path.hasPrefix(prefix) {
            let d = dir.standardizedFileURL
            let f = d.appendingPathComponent(String(path.dropFirst(prefix.count))).standardizedFileURL
            guard f.path.hasPrefix(d.path + "/") else { send(c, 404, "text/plain", Data("No encontrado".utf8), head: false); return }
            sendFile(c, f, head, headOnly: parts[0] == "HEAD")
            return
        }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            send(c, 404, "text/plain", Data("No encontrado".utf8), head: parts[0] == "HEAD")
            return
        }
        send(c, 200, AppFiles.mime(for: file), data, head: parts[0] == "HEAD")
    }

    /// Envía un archivo con soporte de «Range» (el reproductor de Apple pide los videos por trozos) y sin cargarlo entero.
    private func sendFile(_ c: NWConnection, _ url: URL, _ head: String, headOnly: Bool) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value,
              let fh = try? FileHandle(forReadingFrom: url) else {
            send(c, 404, "text/plain", Data("No encontrado".utf8), head: headOnly); return
        }
        var start: Int64 = 0, end: Int64 = max(0, size - 1), partial = false
        for line in head.split(separator: "\r\n") where line.lowercased().hasPrefix("range:") {
            let v = line.split(separator: "=", maxSplits: 1).last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            let ab = v.split(separator: ",").first.map(String.init) ?? ""
            let bits = ab.split(separator: "-", omittingEmptySubsequences: false).map { String($0) }
            if bits.count == 2 {
                if bits[0].isEmpty, let n = Int64(bits[1]) { start = max(0, size - n) }          // los últimos n bytes
                else if let a = Int64(bits[0]) { start = a; if let b = Int64(bits[1]) { end = min(b, size - 1) } }
                partial = true
            }
        }
        if partial && (start >= size || start > end) {
            let h = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            try? fh.close()
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let len = size == 0 ? 0 : end - start + 1
        var h = "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\nContent-Type: \(AppFiles.mime(for: url))\r\n"
        h += "Content-Length: \(len)\r\nAccept-Ranges: bytes\r\n"
        if partial { h += "Content-Range: bytes \(start)-\(end)/\(size)\r\n" }
        h += "Cache-Control: no-cache\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8), completion: .contentProcessed { [weak self] _ in
            guard !headOnly, len > 0 else { try? fh.close(); c.cancel(); return }
            try? fh.seek(toOffset: UInt64(start))
            self?.pump(c, fh, left: len)
        })
    }

    private func pump(_ c: NWConnection, _ fh: FileHandle, left: Int64) {
        guard left > 0 else { try? fh.close(); c.cancel(); return }
        let d = fh.readData(ofLength: Int(min(left, 1 << 20)))
        guard !d.isEmpty else { try? fh.close(); c.cancel(); return }
        c.send(content: d, completion: .contentProcessed { [weak self] e in
            if e != nil { try? fh.close(); c.cancel(); return }
            self?.queue.async { self?.pump(c, fh, left: left - Int64(d.count)) }
        })
    }

    private func send(_ c: NWConnection, _ code: Int, _ type: String, _ body: Data, head: Bool) {
        let status = [200: "OK", 404: "Not Found", 405: "Method Not Allowed"][code] ?? "OK"
        var h = "HTTP/1.1 \(code) \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        h += "Cache-Control: no-cache\r\nConnection: close\r\n\r\n"
        var out = Data(h.utf8)
        if !head { out.append(body) }
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
