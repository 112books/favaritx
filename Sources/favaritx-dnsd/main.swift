import Foundation
import FavaritxCore

// MARK: - arguments

var homeArg: String?
var portOverride: UInt16?
var apiOverride: UInt16?
var devMode = false
var dumpRules = ""
var restoreDNS = false

var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    switch a {
    case "--home":        homeArg = it.next()
    case "--port":        portOverride = it.next().flatMap { UInt16($0) }
    case "--api-port":    apiOverride = it.next().flatMap { UInt16($0) }
    case "--dev":         devMode = true
    case "--dump-rules":  dumpRules = "filter"
    case "--dump-rdr":    dumpRules = "rdr"
    case "--restore-dns": restoreDNS = true
    case "--help", "-h":
        print("""
        favaritx-dnsd — Favàritx, proxy DNS xifrat + filtres de privacitat per a macOS

          --home DIR      directori de configuració (per defecte /usr/local/etc/favaritx)
          --port N        port DNS (per defecte 53; cal root per sota de 1024)
          --api-port N    port de l'API local (per defecte 8471)
          --dev           mode desenvolupament: no toca pf, porta 5399 per defecte
          --restore-dns   torna els servidors DNS del sistema als originals i surt
        """)
        exit(0)
    default:
        FileHandle.standardError.write(Data("argument desconegut: \(a)\n".utf8))
        exit(2)
    }
}

if let h = homeArg { setenv("FAVARITX_HOME", h, 1) }

if restoreDNS {
    let p = FavaritxPaths.current
    var n = DNSConfig.restore(p)
    if n == 0 {
        // sense còpia: com a mínim treiem 127.0.0.1 perquè el sistema no quedi sense DNS
        for s in DNSConfig.activeServices() {
            let cur = DNSConfig.servers(for: s)
            guard cur.contains(DNSConfig.localServer) else { continue }
            if DNSConfig.setServers(cur.filter { $0 != DNSConfig.localServer }, for: s) { n += 1 }
        }
    }
    print("DNS restaurat a \(n) serveis")
    exit(0)
}

if !dumpRules.isEmpty {
    let p = FavaritxPaths.current
    let s = Settings.load(p)
    let port = UInt16(ProcessInfo.processInfo.environment["FAVARITX_PORT"] ?? "") ?? s.port
    print(dumpRules == "rdr"
          ? PF.rulesRDR(settings: s, localPort: port)
          : PF.rulesFilter(settings: s))
    exit(0)
}
if devMode {
    if portOverride == nil { portOverride = 5399 }   // 5353 és mDNS
}

let paths = FavaritxPaths.current
do {
    try paths.ensureDirs()
} catch {
    FileHandle.standardError.write(Data("no s'ha pogut crear \(paths.home.path): \(error)\n".utf8))
    exit(1)
}
Log.shared.setFile(paths.log)

let port = portOverride ?? UInt16(ProcessInfo.processInfo.environment["FAVARITX_PORT"] ?? "") ?? 53
let apiPort = apiOverride ?? UInt16(ProcessInfo.processInfo.environment["FAVARITX_API_PORT"] ?? "") ?? 8471

// token de l'API
var token = paths.tokenValue()
if token.isEmpty {
    var bytes = [UInt8](repeating: 0, count: 24)
    arc4random_buf(&bytes, bytes.count)
    token = bytes.map { String(format: "%02x", $0) }.joined()
    try? token.write(to: paths.token, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: paths.token.path)
    Log.shared.info("token de l'API creat a \(paths.token.path)")
}

// MARK: - boot

Log.shared.info("Favàritx arrencant — port DNS \(port), API \(apiPort), root=\(PF.isRoot)")

let controller = Controller(paths: paths, port: port, apiPort: apiPort, dev: devMode)

let dns = DNSServer(resolver: controller.resolver)
do {
    try dns.start(port: port)
} catch {
    Log.shared.error("no s'ha pogut obrir el port DNS \(port): \(error)")
    if port < 1024 && !PF.isRoot {
        Log.shared.error("els ports < 1024 requereixen root; prova --dev (port 5353)")
    }
    exit(1)
}

let http = HTTPServer(port: apiPort, token: token, handler: controller.makeHandler())
do {
    try http.start()
} catch {
    Log.shared.error("no s'ha pogut obrir l'API al port \(apiPort): \(error)")
    exit(1)
}

do {
    try controller.start()
} catch {
    Log.shared.error("arrencada fallida: \(error)")
    exit(1)
}

// MARK: - signals

var signalSources: [DispatchSourceSignal] = []
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)
let sigQueue = DispatchQueue(label: "favaritx.signals")
for s in [SIGTERM, SIGINT] {
    let src = DispatchSource.makeSignalSource(signal: s, queue: sigQueue)
    src.setEventHandler {
        controller.shutdown()
        exit(0)
    }
    src.resume()
    signalSources.append(src)
}

dispatchMain()
