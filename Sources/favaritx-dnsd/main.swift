import Foundation
import FavaritxCore

// MARK: - arguments

var homeArg: String?
var portOverride: UInt16?
var apiOverride: UInt16?
var devMode = false
var dumpRules = ""
var restoreDNS = false
var setArg: String?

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
    case "--set":         setArg = it.next()
    case "--help", "-h":
        print("""
        favaritx-dnsd — Favàritx, proxy DNS xifrat + filtres de privacitat per a macOS

          --home DIR      directori de configuració (per defecte /usr/local/etc/favaritx)
          --port N        port DNS (per defecte 53; cal root per sota de 1024)
          --api-port N    port de l'API local (per defecte 8471)
          --dev           mode desenvolupament: no toca pf, porta 5399 per defecte
          --restore-dns   torna els servidors DNS del sistema als originals i surt
          --set CLAU=VALOR  desa una clau de settings.json i surt (root). Claus:
                          dnsFallback, blockDoT, killSwitch, enabled, mode,
                          stealDNS, redirectDNS, upstream, customDoH, killSwitchAllow
        """)
        exit(0)
    default:
        FileHandle.standardError.write(Data("argument desconegut: \(a)\n".utf8))
        exit(2)
    }
}

if let h = homeArg { setenv("FAVARITX_HOME", h, 1) }

if restoreDNS {
    let n = DNSConfig.restore(FavaritxPaths.current)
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

// --set CLAU=VALOR: una clau de settings.json, per no haver d'editar JSON a mà.
// Ho fem servir des d'install.sh, que després reinicia el servei.
if let setArg {
    var s = Settings.load(paths)
    guard applySetting(setArg, to: &s) else {
        FileHandle.standardError.write(Data("clau o valor invalid: \(setArg)\n".utf8))
        exit(2)
    }
    do {
        try s.save(paths)
        print("desat: \(setArg)")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("no s'ha pogut desar: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

/// Aplica `clau=valor` sobre la configuració. Només les claus que tenen sentit
/// des de la línia d'ordes, i validant el valor: el que escriu aquí acaba a pf i
/// al DNS del sistema.
func applySetting(_ arg: String, to s: inout Settings) -> Bool {
    let parts = arg.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2 else { return false }
    let key = String(parts[0])
    let value = String(parts[1])
    func flag() -> Bool? {
        switch value.lowercased() {
        case "true", "1", "si", "sí", "on": return true
        case "false", "0", "no", "off": return false
        default: return nil
        }
    }
    switch key {
    case "dnsFallback":    guard let v = flag() else { return false }; s.dnsFallback = v
    case "blockDoT":       guard let v = flag() else { return false }; s.blockDoT = v
    case "killSwitch":     guard let v = flag() else { return false }; s.killSwitch = v
    case "enabled":        guard let v = flag() else { return false }; s.enabled = v
    case "mode":
        guard let m = DNSMode(rawValue: value) else { return false }
        s.mode = m
    case "stealDNS":       guard let v = flag() else { return false }; s.stealDNS = v
    case "redirectDNS":    guard let v = flag() else { return false }; s.redirectDNS = v
    case "upstream":
        guard value == "custom" || Settings.presets[value] != nil else { return false }
        s.upstream = value
    case "customDoH":
        guard Settings.validDoH(value) != nil else { return false }
        s.customDoH = value
        s.upstream = "custom"
    case "killSwitchAllow":
        let list = value.isEmpty ? [] : value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard list.allSatisfy({ PF.parseAllowTarget($0) != nil }) else { return false }
        s.killSwitchAllow = list
    default: return false
    }
    return true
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
