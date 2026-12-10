import CryptoKit
import Foundation
// Ключ подписи обновлений (Ed25519). Секретная половина — вне репозитория, публичная — в Info.plist (GWUpdatePublicKey).
//   swift tools/update_key.swift generate <файл>     — новый ключ: секретный пишется в файл (0600), публичный печатается
//   swift tools/update_key.swift sign <архив>        — подпись; секретный ключ из GARMINWIDGETS_UPDATE_KEY
//                                                      или из файла GARMINWIDGETS_UPDATE_KEY_FILE
//   swift tools/update_key.swift verify <архив> <подпись> <публичный>
let args = CommandLine.arguments
func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

switch args.count > 1 ? args[1] : "" {
case "generate" where args.count == 3:
    guard !FileManager.default.fileExists(atPath: args[2]) else { fail("файл уже есть, ключ не перезаписываю: \(args[2])") }
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: args[2], contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("не удалось записать \(args[2])") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign" where args.count == 3:
    let env = ProcessInfo.processInfo.environment
    var secret = env["GARMINWIDGETS_UPDATE_KEY"]
    if secret == nil, let file = env["GARMINWIDGETS_UPDATE_KEY_FILE"] { secret = try? String(contentsOfFile: file, encoding: .utf8) }
    guard let secret, let raw = Data(base64Encoded: secret.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        fail("ключ не задан: GARMINWIDGETS_UPDATE_KEY или GARMINWIDGETS_UPDATE_KEY_FILE")
    }
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    print(try key.signature(for: try Data(contentsOf: URL(fileURLWithPath: args[2]))).base64EncodedString())
case "verify" where args.count == 5:
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    let signature = try String(contentsOfFile: args[3], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let sig = Data(base64Encoded: signature), let pub = Data(base64Encoded: args[4]) else { fail("подпись или ключ не в base64") }
    let ok = try Curve25519.Signing.PublicKey(rawRepresentation: pub).isValidSignature(sig, for: data)
    print(ok ? "подпись верна" : "подпись НЕ верна"); exit(ok ? 0 : 1)
default:
    print("generate <файл> | sign <архив> | verify <архив> <файл подписи> <публичный ключ>")
}
