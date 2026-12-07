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
        if path.hasPrefix("/grabacion/") {
            let dir = MacBridge.voiceFolder.standardizedFileURL
            let f = dir.appendingPathComponent(String(path.dropFirst("/grabacion/".count))).standardizedFileURL
            guard f.path.hasPrefix(dir.path + "/"), let data = try? Data(contentsOf: f) else {
                send(c, 404, "text/plain", Data("No encontrado".utf8), head: parts[0] == "HEAD"); return
            }
            send(c, 200, "audio/mp4", data, head: parts[0] == "HEAD")
            return
        }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            send(c, 404, "text/plain", Data("No encontrado".utf8), head: parts[0] == "HEAD")
            return
        }
        send(c, 200, AppFiles.mime(for: file), data, head: parts[0] == "HEAD")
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
