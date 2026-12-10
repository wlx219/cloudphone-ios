import Foundation
import Security
import CommonCrypto

/// Trust On First Use: 首次连接记住服务端证书公钥 SHA-256，之后校验。
/// 自签证书场景下必需；证书变更时拒绝连接并提示。
final class PinningDelegate: NSObject, URLSessionDelegate {

    private let endpointKey: String
    private let defaults = UserDefaults.standard

    init(endpoint: ServerEndpoint) {
        self.endpointKey = "pin:\(endpoint.host):\(endpoint.port)"
    }

    private var storedHash: String? { defaults.string(forKey: endpointKey) }

    private func hash(of certificate: SecCertificate) -> String? {
        guard let key = SecCertificateCopyKey(certificate),
              let data = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash) }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard let certificate = SecTrustGetCertificateAtIndex(trust, 0),
              let currentHash = hash(of: certificate) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        if let saved = storedHash {
            if saved == currentHash {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        } else {
            // 首次连接：信任并记住
            defaults.set(currentHash, forKey: endpointKey)
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }

    /// 用户主动重置信任（换证书后用）
    static func reset(endpoint: ServerEndpoint) {
        UserDefaults.standard.removeObject(forKey: "pin:\(endpoint.host):\(endpoint.port)")
    }
}
